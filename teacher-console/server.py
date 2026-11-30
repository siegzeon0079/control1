#!/usr/bin/env python3
"""
Classroom Management System — Teacher Console Backend
Cross-platform (Windows 10/11 & macOS) FastAPI + WebSockets + Zeroconf server.
Operates strictly on the local network with zero external cloud dependencies.
"""

from __future__ import annotations

import argparse
import asyncio
import base64
from collections import deque
from contextlib import asynccontextmanager
from dataclasses import asdict, dataclass, field
import hmac
import ipaddress
import json
import logging
import os
from pathlib import Path
import secrets
import socket
import struct
import sys
import time
from typing import Any

from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, JSONResponse
import uvicorn

try:
    from zeroconf import IPVersion, ServiceInfo, Zeroconf

    ZEROCONF_AVAILABLE = True
except ImportError:  # pragma: no cover - graceful fallback when zeroconf is absent
    IPVersion = None  # type: ignore[assignment]
    ServiceInfo = None  # type: ignore[assignment]
    Zeroconf = None  # type: ignore[assignment]
    ZEROCONF_AVAILABLE = False


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger("classroom.server")

FRAME_MAGIC = 0x46
FRAME_FLAG_INSPECT = 0x01
HEARTBEAT_TIMEOUT_SECONDS = 20.0
WATCHDOG_INTERVAL_SECONDS = 3.0
AUTH_TIMEOUT_SECONDS = 5.0
LOOPBACK_HOSTS = {"127.0.0.1", "::1", "localhost", "testclient"}

PREVIEW_PRESETS: dict[str, dict[str, Any]] = {
    "eco": {"mode": "thumbnail", "max_width": 480, "max_height": 270, "fps": 0.33, "jpeg_quality": 0.40},
    "app_only": {"mode": "paused"},
    "standard": {"mode": "thumbnail", "max_width": 640, "max_height": 360, "fps": 0.5, "jpeg_quality": 0.50},
}
INSPECT_PROFILE: dict[str, Any] = {
    "max_width": 960,
    "max_height": 540,
    "fps": 2.0,
    "jpeg_quality": 0.60,
}


def now_ms() -> int:
    return int(time.time() * 1000)


def resource_base_dir() -> Path:
    """Resolve asset directory for both source execution and PyInstaller bundles."""
    meipass = getattr(sys, "_MEIPASS", None)
    if meipass:
        return Path(meipass)
    return Path(__file__).resolve().parent


def runtime_data_dir() -> Path:
    """Resolve persistent config directory next to the executable or script."""
    if getattr(sys, "frozen", False):
        return Path(sys.executable).resolve().parent
    return Path(__file__).resolve().parent


def detect_lan_ipv4(explicit_ip: str | None = None) -> str:
    """Determine the primary non-loopback LAN IPv4 address for mDNS advertisement."""
    if explicit_ip:
        return explicit_ip

    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("10.255.255.255", 1))
            candidate = sock.getsockname()[0]
            ip_obj = ipaddress.IPv4Address(candidate)
            if not ip_obj.is_loopback and not ip_obj.is_link_local:
                return candidate
    except OSError:
        pass

    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            candidate = info[4][0]
            ip_obj = ipaddress.IPv4Address(candidate)
            if not ip_obj.is_loopback and not ip_obj.is_link_local:
                return candidate
    except OSError:
        pass

    return "127.0.0.1"


@dataclass
class ServerConfig:
    host: str = "0.0.0.0"
    port: int = 8000
    room: str = "Classroom-101"
    psk: str = ""
    advertise_ip: str | None = None
    allow_remote_teacher: bool = False
    enable_mdns: bool = True
    config_path: Path = field(default_factory=lambda: runtime_data_dir() / "teacher_config.json")


def load_or_create_config(
    config_path: Path | None = None,
    host: str | None = None,
    port: int | None = None,
    room: str | None = None,
    psk: str | None = None,
    advertise_ip: str | None = None,
    allow_remote_teacher: bool | None = None,
    enable_mdns: bool | None = None,
) -> ServerConfig:
    """Load config from JSON, environment variables, and explicit overrides."""
    path = config_path or Path(os.environ.get("CLASSROOM_CONFIG", runtime_data_dir() / "teacher_config.json"))
    file_data: dict[str, Any] = {}
    if path.exists():
        try:
            file_data = json.loads(path.read_text(encoding="utf-8"))
        except Exception as exc:
            logger.warning("Failed to parse %s (%s); regenerating defaults.", path, exc)

    resolved_psk = (
        psk
        or os.environ.get("CLASSROOM_PSK")
        or str(file_data.get("psk", "")).strip()
    )
    generated_new_psk = False
    if not resolved_psk:
        resolved_psk = secrets.token_urlsafe(24)
        generated_new_psk = True

    resolved_room = room or os.environ.get("CLASSROOM_ROOM") or str(file_data.get("room", "Classroom-101"))
    resolved_port = int(port or os.environ.get("CLASSROOM_PORT") or file_data.get("port", 8000))
    resolved_host = host or os.environ.get("CLASSROOM_HOST") or str(file_data.get("host", "0.0.0.0"))
    resolved_adv_ip = (
        advertise_ip
        or os.environ.get("CLASSROOM_ADVERTISE_IP")
        or file_data.get("advertise_ip")
    )
    if allow_remote_teacher is None:
        env_remote = os.environ.get("CLASSROOM_ALLOW_REMOTE_TEACHER")
        if env_remote is not None:
            resolved_remote = env_remote.strip().lower() in {"1", "true", "yes"}
        else:
            resolved_remote = bool(file_data.get("allow_remote_teacher", False))
    else:
        resolved_remote = allow_remote_teacher

    if enable_mdns is None:
        resolved_mdns = bool(file_data.get("enable_mdns", True))
    else:
        resolved_mdns = enable_mdns

    if generated_new_psk or not path.exists():
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(
                json.dumps(
                    {
                        "psk": resolved_psk,
                        "room": resolved_room,
                        "port": resolved_port,
                        "host": resolved_host,
                        "advertise_ip": resolved_adv_ip,
                        "allow_remote_teacher": resolved_remote,
                        "enable_mdns": resolved_mdns,
                    },
                    indent=2,
                ),
                encoding="utf-8",
            )
            logger.info("Saved teacher configuration to %s", path)
        except OSError as exc:
            logger.warning("Could not persist %s: %s", path, exc)

    return ServerConfig(
        host=resolved_host,
        port=resolved_port,
        room=resolved_room,
        psk=resolved_psk,
        advertise_ip=resolved_adv_ip,
        allow_remote_teacher=resolved_remote,
        enable_mdns=resolved_mdns,
        config_path=path,
    )


@dataclass
class StudentState:
    student_id: str
    hostname: str
    seat_label: str
    username: str
    os_version: str = "macOS 13"
    agent_version: str = "1.0.0"
    ip_address: str = ""
    status: str = "online"  # online | tamper | offline_clean
    active_app: str = "Finder"
    bundle_id: str = ""
    locked: bool = False
    lock_mode: str = "kiosk"
    lock_message: str = ""
    inspecting: bool = False
    screen_recording_granted: bool = True
    accessibility_granted: bool = True
    tamper_acknowledged: bool = False
    connected_at: int = field(default_factory=now_ms)
    last_seen_at: int = field(default_factory=now_ms)
    disconnected_at: int | None = None
    frame_width: int = 0
    frame_height: int = 0
    latest_jpeg: bytes | None = field(default=None, repr=False)

    def to_public_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data.pop("latest_jpeg", None)
        data["has_frame"] = self.latest_jpeg is not None
        return data


class MDNSBroadcaster:
    """Publishes _classroom._tcp.local. via python-zeroconf for macOS NWBrowser discovery."""

    def __init__(self, room: str, port: int, advertise_ip: str | None = None) -> None:
        self.room = room
        self.port = port
        self.advertise_ip = detect_lan_ipv4(advertise_ip)
        self._zeroconf: Any = None
        self._service_info: Any = None
        self.active = False
        self.error: str | None = None

    def start_sync(self) -> None:
        if not ZEROCONF_AVAILABLE:
            self.error = "zeroconf library not installed"
            logger.warning("mDNS disabled: %s", self.error)
            return

        safe_room = "".join(ch if ch.isalnum() or ch in "-_ " else "-" for ch in self.room).strip() or "Classroom"
        service_type = "_classroom._tcp.local."
        service_name = f"{safe_room}.{service_type}"
        properties = {
            "version": "1",
            "ws_path": "/ws/student",
            "room": self.room,
        }

        try:
            self._zeroconf = Zeroconf(ip_version=IPVersion.V4Only)
            self._service_info = ServiceInfo(
                type_=service_type,
                name=service_name,
                addresses=[socket.inet_aton(self.advertise_ip)],
                port=self.port,
                properties=properties,
            )
            self._zeroconf.register_service(self._service_info)
            self.active = True
            logger.info(
                "mDNS advertising %s at %s:%d",
                service_name,
                self.advertise_ip,
                self.port,
            )
        except Exception as exc:
            self.error = str(exc)
            self.active = False
            logger.warning("Failed to start mDNS broadcaster: %s", exc)

    def stop_sync(self) -> None:
        if self._zeroconf is not None:
            try:
                if self._service_info is not None:
                    self._zeroconf.unregister_service(self._service_info)
                self._zeroconf.close()
            except Exception as exc:
                logger.debug("mDNS shutdown error: %s", exc)
            finally:
                self._zeroconf = None
                self._service_info = None
                self.active = False


class ClassroomManager:
    """Central state hub coordinating student WebSockets and teacher dashboard clients."""

    def __init__(self, config: ServerConfig) -> None:
        self.config = config
        self.students: dict[str, StudentState] = {}
        self.student_sockets: dict[str, WebSocket] = {}
        self.teacher_sockets: set[WebSocket] = set()
        self.clean_shutdown_sockets: set[WebSocket] = set()
        self.global_lock: dict[str, Any] = {
            "active": False,
            "mode": "kiosk",
            "message": "Attention Please — Look at the front",
        }
        self.event_log: deque[dict[str, Any]] = deque(maxlen=150)
        self.mdns_active = False
        self.lan_ip = detect_lan_ipv4(config.advertise_ip)
        self.preview_mode: str = "eco"

    def add_event(self, level: str, message: str, student_id: str | None = None) -> dict[str, Any]:
        entry = {
            "id": secrets.token_hex(4),
            "ts": now_ms(),
            "level": level,  # info | warn | tamper
            "student_id": student_id,
            "message": message,
        }
        self.event_log.appendleft(entry)
        return entry

    async def broadcast_teacher_json(self, payload: dict[str, Any]) -> None:
        if not self.teacher_sockets:
            return
        text = json.dumps(payload)
        dead: list[WebSocket] = []
        for ws in list(self.teacher_sockets):
            try:
                await ws.send_text(text)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.teacher_sockets.discard(ws)

    async def broadcast_teacher_bytes(self, payload: bytes) -> None:
        if not self.teacher_sockets:
            return
        dead: list[WebSocket] = []
        for ws in list(self.teacher_sockets):
            try:
                await ws.send_bytes(payload)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.teacher_sockets.discard(ws)

    @staticmethod
    def pack_teacher_frame(
        student_id: str,
        flags: int,
        width: int,
        height: int,
        timestamp_ms: int,
        jpeg_bytes: bytes,
    ) -> bytes:
        id_bytes = student_id.encode("utf-8")[:255]
        header = struct.pack(
            "!BBB",
            FRAME_MAGIC,
            flags & 0xFF,
            len(id_bytes),
        ) + id_bytes + struct.pack("!HHQ", width, height, timestamp_ms)
        return header + jpeg_bytes

    async def send_to_student(self, student_id: str, payload: dict[str, Any]) -> bool:
        ws = self.student_sockets.get(student_id)
        if ws is None:
            return False
        try:
            await ws.send_text(json.dumps(payload))
            return True
        except Exception:
            return False

    async def send_teacher_snapshot(self, ws: WebSocket) -> None:
        snapshot = {
            "type": "SNAPSHOT",
            "server": {
                "room": self.config.room,
                "lan_ip": self.lan_ip,
                "port": self.config.port,
                "mdns_active": self.mdns_active,
            },
            "preview_mode": self.preview_mode,
            "global_lock": self.global_lock,
            "students": [s.to_public_dict() for s in self.students.values()],
            "events": list(self.event_log),
        }
        await ws.send_text(json.dumps(snapshot))
        for student in list(self.students.values()):
            if student.latest_jpeg:
                frame = self.pack_teacher_frame(
                    student_id=student.student_id,
                    flags=FRAME_FLAG_INSPECT if student.inspecting else 0,
                    width=student.frame_width,
                    height=student.frame_height,
                    timestamp_ms=student.last_seen_at,
                    jpeg_bytes=student.latest_jpeg,
                )
                await ws.send_bytes(frame)

    async def handle_student_frame_bytes(self, student_id: str, data: bytes) -> None:
        if len(data) <= 14 or data[0] != FRAME_MAGIC:
            return
        _, flags, width, height, ts_ms = struct.unpack("!BBHHQ", data[:14])
        jpeg_bytes = data[14:]
        student = self.students.get(student_id)
        if not student:
            return
        student.last_seen_at = now_ms()
        student.frame_width = width
        student.frame_height = height
        student.latest_jpeg = jpeg_bytes
        out_packet = self.pack_teacher_frame(student_id, flags, width, height, ts_ms, jpeg_bytes)
        await self.broadcast_teacher_bytes(out_packet)

    async def handle_student_text(self, student_id: str, ws: WebSocket, raw_text: str) -> bool:
        """Process a JSON message from a student. Returns False if connection should close."""
        try:
            msg = json.loads(raw_text)
        except json.JSONDecodeError:
            return True

        mtype = msg.get("type")
        student = self.students.get(student_id)
        if not student:
            return False

        student.last_seen_at = now_ms()

        if mtype == "HEARTBEAT":
            prev_state = (
                student.username,
                student.active_app,
                student.bundle_id,
                student.locked,
                student.screen_recording_granted,
                student.accessibility_granted,
            )
            student.username = str(msg.get("username") or student.username)
            student.active_app = str(msg.get("active_app") or student.active_app)
            student.bundle_id = str(msg.get("bundle_id") or "")
            student.locked = bool(msg.get("locked", student.locked))
            if "screen_recording_granted" in msg:
                student.screen_recording_granted = bool(msg["screen_recording_granted"])
            if "accessibility_granted" in msg:
                student.accessibility_granted = bool(msg["accessibility_granted"])
            new_state = (
                student.username,
                student.active_app,
                student.bundle_id,
                student.locked,
                student.screen_recording_granted,
                student.accessibility_granted,
            )
            if new_state != prev_state:
                await self.broadcast_teacher_json(
                    {"type": "STUDENT_UPDATE", "student": student.to_public_dict()}
                )

        elif mtype == "FRAME":
            b64 = msg.get("data", "")
            if isinstance(b64, str) and b64:
                try:
                    jpeg_bytes = base64.b64decode(b64)
                    width = int(msg.get("width", 854))
                    height = int(msg.get("height", 480))
                    flags = FRAME_FLAG_INSPECT if msg.get("inspect") else 0
                    ts_ms = int(msg.get("ts") or now_ms())
                    student.frame_width = width
                    student.frame_height = height
                    student.latest_jpeg = jpeg_bytes
                    await self.broadcast_teacher_bytes(
                        self.pack_teacher_frame(student_id, flags, width, height, ts_ms, jpeg_bytes)
                    )
                except Exception:
                    pass

        elif mtype == "SHUTDOWN":
            self.clean_shutdown_sockets.add(ws)
            event = self.add_event(
                "info",
                f"{student.seat_label} ({student.hostname}) reported clean shutdown.",
                student_id=student_id,
            )
            await self.broadcast_teacher_json({"type": "EVENT_LOG", "event": event})
            return False

        return True

    async def mark_student_disconnected(self, student_id: str, ws: WebSocket) -> None:
        current_ws = self.student_sockets.get(student_id)
        if current_ws is not ws:
            # Replaced by a newer socket from the same student; ignore stale disconnect.
            self.clean_shutdown_sockets.discard(ws)
            return

        self.student_sockets.pop(student_id, None)
        student = self.students.get(student_id)
        if not student:
            self.clean_shutdown_sockets.discard(ws)
            return

        student.inspecting = False
        student.disconnected_at = now_ms()

        if ws in self.clean_shutdown_sockets:
            self.clean_shutdown_sockets.discard(ws)
            student.status = "offline_clean"
            await self.broadcast_teacher_json(
                {"type": "STUDENT_OFFLINE_CLEAN", "student": student.to_public_dict()}
            )
        else:
            student.status = "tamper"
            student.tamper_acknowledged = False
            event = self.add_event(
                "tamper",
                f"TAMPER ALERT: {student.seat_label} ({student.hostname}) disconnected unexpectedly!",
                student_id=student_id,
            )
            await self.broadcast_teacher_json(
                {
                    "type": "STUDENT_TAMPER",
                    "student": student.to_public_dict(),
                    "event": event,
                }
            )

    async def apply_lock_one(self, student_id: str, message: str, mode: str = "kiosk") -> None:
        student = self.students.get(student_id)
        if not student:
            return
        student.locked = True
        student.lock_mode = mode
        student.lock_message = message
        await self.send_to_student(
            student_id,
            {"type": "LOCK", "mode": mode, "message": message},
        )
        event = self.add_event("info", f"Locked {student.seat_label} ({mode}).", student_id=student_id)
        await self.broadcast_teacher_json(
            {"type": "STUDENT_UPDATE", "student": student.to_public_dict(), "event": event}
        )

    async def apply_unlock_one(self, student_id: str) -> None:
        student = self.students.get(student_id)
        if not student:
            return
        student.locked = False
        student.lock_message = ""
        await self.send_to_student(student_id, {"type": "UNLOCK"})
        event = self.add_event("info", f"Unlocked {student.seat_label}.", student_id=student_id)
        await self.broadcast_teacher_json(
            {"type": "STUDENT_UPDATE", "student": student.to_public_dict(), "event": event}
        )

    async def apply_lock_all(self, message: str, mode: str = "kiosk") -> None:
        if mode == "kiosk":
            self.global_lock = {"active": True, "mode": mode, "message": message}
        for sid, student in list(self.students.items()):
            if student.status == "online":
                student.locked = True
                student.lock_mode = mode
                student.lock_message = message
                await self.send_to_student(sid, {"type": "LOCK", "mode": mode, "message": message})
                await self.broadcast_teacher_json(
                    {"type": "STUDENT_UPDATE", "student": student.to_public_dict()}
                )
        event = self.add_event("warn", f"Bulk LOCK ({mode}) sent to all online students.")
        await self.broadcast_teacher_json(
            {"type": "GLOBAL_LOCK_STATE", "global_lock": self.global_lock, "event": event}
        )

    async def apply_unlock_all(self) -> None:
        self.global_lock = {
            "active": False,
            "mode": "kiosk",
            "message": self.global_lock.get("message", "Attention Please — Look at the front"),
        }
        for sid, student in list(self.students.items()):
            if student.status == "online" or student.locked:
                student.locked = False
                student.lock_message = ""
                await self.send_to_student(sid, {"type": "UNLOCK"})
                await self.broadcast_teacher_json(
                    {"type": "STUDENT_UPDATE", "student": student.to_public_dict()}
                )
        event = self.add_event("info", "Bulk UNLOCK sent to all students.")
        await self.broadcast_teacher_json(
            {"type": "GLOBAL_LOCK_STATE", "global_lock": self.global_lock, "event": event}
        )

    def stream_mode_payload_for(self, student_id: str) -> dict[str, Any]:
        if not self.teacher_sockets:
            return {"type": "STREAM_MODE", "mode": "paused"}
        any_inspecting = any(s.inspecting for s in self.students.values() if s.status == "online")
        student = self.students.get(student_id)
        if student and student.inspecting:
            return {"type": "STREAM_MODE", "mode": "inspect", **INSPECT_PROFILE}
        if any_inspecting or self.preview_mode == "app_only":
            return {"type": "STREAM_MODE", "mode": "paused"}
        preset = PREVIEW_PRESETS.get(self.preview_mode, PREVIEW_PRESETS["eco"])
        return {"type": "STREAM_MODE", **preset}

    async def sync_all_student_streams(self, exclude_student_id: str | None = None) -> None:
        for sid, student in list(self.students.items()):
            if sid == exclude_student_id or student.status != "online":
                continue
            await self.send_to_student(sid, self.stream_mode_payload_for(sid))

    async def set_preview_mode(self, mode: str) -> None:
        if mode not in PREVIEW_PRESETS:
            return
        self.preview_mode = mode
        await self.sync_all_student_streams()
        event = self.add_event("info", f"Preview stream mode set to '{mode}'.")
        await self.broadcast_teacher_json(
            {"type": "PREVIEW_MODE", "preview_mode": self.preview_mode, "event": event}
        )

    async def set_inspect(self, student_id: str, enabled: bool) -> None:
        # Stop inspect on any other student first to keep LAN bandwidth bounded.
        if enabled:
            for sid, other in list(self.students.items()):
                if sid != student_id and other.inspecting:
                    other.inspecting = False
                    await self.send_to_student(sid, {"type": "INSPECT", "enabled": False})
                    await self.broadcast_teacher_json(
                        {"type": "STUDENT_UPDATE", "student": other.to_public_dict()}
                    )

        student = self.students.get(student_id)
        if not student:
            return
        student.inspecting = enabled
        payload = (
            {
                "type": "INSPECT",
                "enabled": True,
                **INSPECT_PROFILE,
            }
            if enabled
            else {"type": "INSPECT", "enabled": False}
        )
        await self.send_to_student(student_id, payload)
        if enabled:
            # Pause other online students while inspecting to dedicate Wi-Fi airtime.
            for sid, other in list(self.students.items()):
                if sid != student_id and other.status == "online":
                    await self.send_to_student(sid, {"type": "STREAM_MODE", "mode": "paused"})
        else:
            if self.preview_mode == "app_only" or not self.teacher_sockets:
                await self.send_to_student(student_id, {"type": "STREAM_MODE", "mode": "paused"})
            await self.sync_all_student_streams(exclude_student_id=student_id)
        await self.broadcast_teacher_json(
            {"type": "STUDENT_UPDATE", "student": student.to_public_dict()}
        )

    async def stop_all_inspects(self) -> None:
        for sid, student in list(self.students.items()):
            if student.inspecting:
                student.inspecting = False
                await self.send_to_student(sid, {"type": "INSPECT", "enabled": False})

    async def unlock_all_on_shutdown(self) -> None:
        """Send UNLOCK to all connected student sockets before server shutdown."""
        async def _unlock_and_close(sid: str, ws: WebSocket) -> None:
            student = self.students.get(sid)
            if student:
                student.locked = False
            try:
                await asyncio.wait_for(ws.send_text(json.dumps({"type": "UNLOCK"})), timeout=1.0)
                await asyncio.wait_for(ws.close(code=1001, reason="Server shutting down"), timeout=0.5)
            except Exception:
                pass

        tasks = [
            _unlock_and_close(sid, ws)
            for sid, ws in list(self.student_sockets.items())
        ]
        if tasks:
            await asyncio.wait_for(asyncio.gather(*tasks, return_exceptions=True), timeout=2.0)

    async def handle_teacher_command(self, msg: dict[str, Any]) -> None:
        mtype = msg.get("type")
        sid = str(msg.get("student_id") or "")

        if mtype == "LOCK_ONE" and sid:
            await self.apply_lock_one(
                sid,
                str(msg.get("message") or self.global_lock["message"]),
                str(msg.get("mode") or "kiosk"),
            )
        elif mtype == "UNLOCK_ONE" and sid:
            await self.apply_unlock_one(sid)
        elif mtype == "LOCK_ALL":
            await self.apply_lock_all(
                str(msg.get("message") or self.global_lock["message"]),
                str(msg.get("mode") or "kiosk"),
            )
        elif mtype == "UNLOCK_ALL":
            await self.apply_unlock_all()
        elif mtype == "INSPECT_START" and sid:
            await self.set_inspect(sid, True)
        elif mtype == "INSPECT_STOP" and sid:
            await self.set_inspect(sid, False)
        elif mtype == "SET_PREVIEW_MODE":
            await self.set_preview_mode(str(msg.get("mode") or "eco"))
        elif mtype == "CLEAR_TAMPER" and sid:
            student = self.students.get(sid)
            if student:
                student.tamper_acknowledged = True
                await self.broadcast_teacher_json(
                    {"type": "STUDENT_UPDATE", "student": student.to_public_dict()}
                )
        elif mtype == "DISMISS_STUDENT" and sid:
            student = self.students.get(sid)
            if student and student.status != "online":
                self.students.pop(sid, None)
                await self.broadcast_teacher_json({"type": "STUDENT_REMOVED", "student_id": sid})

    async def stale_student_watchdog(self) -> None:
        """Close stale student sockets if heartbeats stop arriving for >15 seconds."""
        while True:
            await asyncio.sleep(WATCHDOG_INTERVAL_SECONDS)
            cutoff = now_ms() - int(HEARTBEAT_TIMEOUT_SECONDS * 1000)
            for sid, student in list(self.students.items()):
                if student.status == "online" and student.last_seen_at < cutoff:
                    ws = self.student_sockets.get(sid)
                    if ws is not None:
                        logger.warning("Heartbeat timeout for %s (%s); closing socket.", student.seat_label, sid)
                        try:
                            await ws.close(code=4002, reason="Heartbeat timeout")
                        except Exception:
                            await self.mark_student_disconnected(sid, ws)


def create_app(config: ServerConfig | None = None) -> FastAPI:
    cfg = config or load_or_create_config()
    manager = ClassroomManager(cfg)
    broadcaster = MDNSBroadcaster(cfg.room, cfg.port, cfg.advertise_ip) if cfg.enable_mdns else None

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        if broadcaster is not None:
            await asyncio.to_thread(broadcaster.start_sync)
            manager.mdns_active = broadcaster.active
            manager.lan_ip = broadcaster.advertise_ip
        watchdog_task = asyncio.create_task(manager.stale_student_watchdog())
        try:
            yield
        finally:
            await manager.unlock_all_on_shutdown()
            watchdog_task.cancel()
            try:
                await watchdog_task
            except asyncio.CancelledError:
                pass
            if broadcaster is not None:
                await asyncio.to_thread(broadcaster.stop_sync)

    app = FastAPI(title="Classroom Management Teacher Console", lifespan=lifespan)
    app.state.config = cfg
    app.state.manager = manager

    @app.get("/")
    async def serve_dashboard() -> FileResponse:
        index_path = resource_base_dir() / "index.html"
        return FileResponse(index_path, media_type="text/html")

    @app.get("/api/health")
    async def health() -> JSONResponse:
        return JSONResponse(
            {
                "status": "ok",
                "room": cfg.room,
                "lan_ip": manager.lan_ip,
                "port": cfg.port,
                "mdns_active": manager.mdns_active,
                "students_online": sum(1 for s in manager.students.values() if s.status == "online"),
                "students_tamper": sum(1 for s in manager.students.values() if s.status == "tamper"),
                "global_lock": manager.global_lock["active"],
                "preview_mode": manager.preview_mode,
            }
        )

    @app.websocket("/ws/student")
    async def student_ws(ws: WebSocket) -> None:
        await ws.accept()
        try:
            raw_auth = await asyncio.wait_for(ws.receive_text(), timeout=AUTH_TIMEOUT_SECONDS)
            auth_msg = json.loads(raw_auth)
        except Exception:
            await ws.close(code=4001, reason="Authentication timeout or malformed payload")
            return

        token = str(auth_msg.get("token") or "")
        if auth_msg.get("type") != "AUTH" or not hmac.compare_digest(token, cfg.psk):
            await ws.send_text(json.dumps({"type": "AUTH_ERROR", "reason": "Invalid Pre-Shared Key"}))
            await ws.close(code=4001, reason="Invalid PSK")
            return

        student_id = str(auth_msg.get("student_id") or "").strip()
        if not student_id:
            await ws.send_text(json.dumps({"type": "AUTH_ERROR", "reason": "Missing student_id"}))
            await ws.close(code=4001, reason="Missing student_id")
            return

        client_ip = ws.client.host if ws.client else ""
        prev_ws = manager.student_sockets.get(student_id)
        manager.student_sockets[student_id] = ws
        if prev_ws is not None and prev_ws is not ws:
            manager.clean_shutdown_sockets.add(prev_ws)
            try:
                await prev_ws.close(code=1000, reason="Replaced by newer session")
            except Exception:
                pass

        existing = manager.students.get(student_id)
        desired_locked = bool(manager.global_lock["active"] or (existing.locked if existing else False))
        if manager.global_lock["active"]:
            desired_mode = manager.global_lock["mode"]
            desired_message = manager.global_lock["message"]
        elif existing and existing.locked:
            desired_mode = existing.lock_mode
            desired_message = existing.lock_message
        else:
            desired_mode = "kiosk"
            desired_message = ""

        state = StudentState(
            student_id=student_id,
            hostname=str(auth_msg.get("hostname") or student_id),
            seat_label=str(auth_msg.get("seat_label") or auth_msg.get("hostname") or student_id),
            username=str(auth_msg.get("username") or "student"),
            os_version=str(auth_msg.get("os_version") or "macOS 13"),
            agent_version=str(auth_msg.get("agent_version") or "1.0.0"),
            ip_address=client_ip,
            status="online",
            locked=desired_locked,
            lock_mode=desired_mode,
            lock_message=desired_message,
            latest_jpeg=existing.latest_jpeg if existing else None,
            frame_width=existing.frame_width if existing else 0,
            frame_height=existing.frame_height if existing else 0,
        )
        manager.students[student_id] = state

        await ws.send_text(
            json.dumps(
                {
                    "type": "AUTH_OK",
                    "room": cfg.room,
                    "server_time_ms": now_ms(),
                    "locked": state.locked,
                    "stream_mode": manager.stream_mode_payload_for(student_id),
                }
            )
        )
        if state.locked:
            await ws.send_text(
                json.dumps(
                    {
                        "type": "LOCK",
                        "mode": state.lock_mode,
                        "message": state.lock_message,
                    }
                )
            )

        event = manager.add_event(
            "info",
            f"{state.seat_label} ({state.username}@{state.hostname}) connected from {client_ip or 'LAN'}.",
            student_id=student_id,
        )
        await manager.broadcast_teacher_json(
            {"type": "STUDENT_UPDATE", "student": state.to_public_dict(), "event": event}
        )

        try:
            while True:
                packet = await ws.receive()
                if packet.get("type") == "websocket.disconnect":
                    break
                if packet.get("bytes") is not None:
                    await manager.handle_student_frame_bytes(student_id, packet["bytes"])
                elif packet.get("text") is not None:
                    keep_going = await manager.handle_student_text(student_id, ws, packet["text"])
                    if not keep_going:
                        await ws.close(code=1000, reason="Clean shutdown")
                        break
        except WebSocketDisconnect:
            pass
        except Exception as exc:
            logger.debug("Student %s socket error: %s", student_id, exc)
        finally:
            await manager.mark_student_disconnected(student_id, ws)

    @app.websocket("/ws/teacher")
    async def teacher_ws(ws: WebSocket) -> None:
        client_host = ws.client.host if ws.client else ""
        if not cfg.allow_remote_teacher and client_host not in LOOPBACK_HOSTS:
            await ws.close(code=4003, reason="Teacher UI is restricted to localhost")
            return

        await ws.accept()
        query_token = ws.query_params.get("token", "")
        authenticated = bool(query_token and hmac.compare_digest(query_token, cfg.psk))

        if not authenticated:
            try:
                raw_auth = await asyncio.wait_for(ws.receive_text(), timeout=AUTH_TIMEOUT_SECONDS)
                auth_msg = json.loads(raw_auth)
                token = str(auth_msg.get("token") or "")
                authenticated = auth_msg.get("type") == "AUTH" and hmac.compare_digest(token, cfg.psk)
            except Exception:
                authenticated = False

        if not authenticated:
            await ws.send_text(json.dumps({"type": "AUTH_ERROR", "reason": "Invalid Pre-Shared Key"}))
            await ws.close(code=4001, reason="Invalid PSK")
            return

        await ws.send_text(json.dumps({"type": "AUTH_OK"}))
        manager.teacher_sockets.add(ws)
        if len(manager.teacher_sockets) == 1:
            await manager.sync_all_student_streams()
        await manager.send_teacher_snapshot(ws)

        try:
            while True:
                raw_text = await ws.receive_text()
                try:
                    msg = json.loads(raw_text)
                except json.JSONDecodeError:
                    continue
                await manager.handle_teacher_command(msg)
        except WebSocketDisconnect:
            pass
        finally:
            manager.teacher_sockets.discard(ws)
            if not manager.teacher_sockets:
                await manager.stop_all_inspects()
                await manager.sync_all_student_streams()

    return app


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Classroom Management Teacher Console")
    parser.add_argument("--host", default=None, help="Bind host (default: 0.0.0.0)")
    parser.add_argument("--port", type=int, default=None, help="Listen port (default: 8000)")
    parser.add_argument("--room", default=None, help="Classroom name advertised via mDNS")
    parser.add_argument("--psk", default=None, help="Pre-Shared Key for student & teacher auth")
    parser.add_argument("--advertise-ip", default=None, help="Override LAN IPv4 advertised over mDNS")
    parser.add_argument("--config", type=Path, default=None, help="Path to teacher_config.json")
    parser.add_argument("--allow-remote-teacher", action="store_true", default=None, help="Allow non-localhost browsers")
    parser.add_argument("--no-mdns", action="store_true", help="Disable zeroconf mDNS broadcasting")
    return parser.parse_args(argv)


class GracefulClassroomServer(uvicorn.Server):
    """Uvicorn server that unlocks connected students before closing active sockets."""

    def __init__(self, config: uvicorn.Config, manager: ClassroomManager) -> None:
        super().__init__(config)
        self._classroom_manager = manager

    async def shutdown(self, sockets: list[socket.socket] | None = None) -> None:
        try:
            await self._classroom_manager.unlock_all_on_shutdown()
        except Exception:
            pass
        await super().shutdown(sockets=sockets)


def main() -> None:
    args = parse_args()
    cfg = load_or_create_config(
        config_path=args.config,
        host=args.host,
        port=args.port,
        room=args.room,
        psk=args.psk,
        advertise_ip=args.advertise_ip,
        allow_remote_teacher=args.allow_remote_teacher,
        enable_mdns=False if args.no_mdns else None,
    )
    lan_ip = detect_lan_ipv4(cfg.advertise_ip)
    print("=" * 68)
    print(f"  Classroom Teacher Console | Room: {cfg.room}")
    print(f"  Dashboard URL : http://localhost:{cfg.port}")
    print(f"  Student WS    : ws://{lan_ip}:{cfg.port}/ws/student")
    print(f"  mDNS Service  : {'_classroom._tcp.local.' if cfg.enable_mdns else 'DISABLED'}")
    print(f"  Pre-Shared Key: {cfg.psk}")
    print("=" * 68)

    app = create_app(cfg)
    uv_cfg = uvicorn.Config(app, host=cfg.host, port=cfg.port, log_level="info")
    server = GracefulClassroomServer(uv_cfg, app.state.manager)
    server.run()


if __name__ == "__main__":
    main()
