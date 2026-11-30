from __future__ import annotations

from pathlib import Path
import struct
import sys

from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from server import FRAME_MAGIC, ServerConfig, create_app  # noqa: E402


def make_test_app(tmp_path: Path):
    cfg = ServerConfig(
        host="127.0.0.1",
        port=8000,
        room="TestLab",
        psk="test-secret-psk",
        enable_mdns=False,
        config_path=tmp_path / "teacher_config.json",
    )
    return create_app(cfg)


def test_http_routes(tmp_path: Path) -> None:
    app = make_test_app(tmp_path)
    with TestClient(app) as client:
        res = client.get("/")
        assert res.status_code == 200
        assert "Classroom Teacher Console" in res.text

        health = client.get("/api/health")
        assert health.status_code == 200
        body = health.json()
        assert body["room"] == "TestLab"
        assert "psk" not in body


def test_student_rejects_bad_psk(tmp_path: Path) -> None:
    app = make_test_app(tmp_path)
    with TestClient(app) as client:
        with client.websocket_connect("/ws/student") as ws:
            ws.send_json({"type": "AUTH", "token": "wrong", "student_id": "mac-1"})
            err = ws.receive_json()
            assert err["type"] == "AUTH_ERROR"
            try:
                ws.receive_text()
                assert False, "Expected WebSocketDisconnect"
            except WebSocketDisconnect as exc:
                assert exc.code == 4001


def test_heartbeat_binary_frame_lock_and_tamper(tmp_path: Path) -> None:
    app = make_test_app(tmp_path)
    with TestClient(app) as client:
        with client.websocket_connect("/ws/teacher?token=test-secret-psk") as teacher_ws:
            assert teacher_ws.receive_json()["type"] == "AUTH_OK"
            snap = teacher_ws.receive_json()
            assert snap["type"] == "SNAPSHOT"

            with client.websocket_connect("/ws/student") as student_ws:
                student_ws.send_json(
                    {
                        "type": "AUTH",
                        "token": "test-secret-psk",
                        "student_id": "mac-01",
                        "hostname": "imac-01.local",
                        "seat_label": "Mac-01",
                        "username": "alice",
                    }
                )
                assert student_ws.receive_json()["type"] == "AUTH_OK"
                upd = teacher_ws.receive_json()
                assert upd["type"] == "STUDENT_UPDATE"
                assert upd["student"]["seat_label"] == "Mac-01"

                # Heartbeat updates active app
                student_ws.send_json(
                    {
                        "type": "HEARTBEAT",
                        "student_id": "mac-01",
                        "username": "alice",
                        "active_app": "Xcode",
                        "locked": False,
                    }
                )
                hb_upd = teacher_ws.receive_json()
                assert hb_upd["student"]["active_app"] == "Xcode"

                # Binary frame forwarding
                fake_jpeg = b"\xff\xd8\xff\xe0TESTJPEG\xff\xd9"
                packet = struct.pack("!BBHHQ", FRAME_MAGIC, 0, 854, 480, 123456) + fake_jpeg
                student_ws.send_bytes(packet)
                forwarded = teacher_ws.receive_bytes()
                assert forwarded[0] == FRAME_MAGIC
                id_len = forwarded[2]
                assert forwarded[3 : 3 + id_len] == b"mac-01"
                assert forwarded[15 + id_len :] == fake_jpeg

                # Teacher Lock & Unlock & Inspect
                teacher_ws.send_json({"type": "LOCK_ONE", "student_id": "mac-01", "mode": "kiosk", "message": "Eyes Front"})
                lock_cmd = student_ws.receive_json()
                assert lock_cmd == {"type": "LOCK", "mode": "kiosk", "message": "Eyes Front"}
                _ = teacher_ws.receive_json()

                teacher_ws.send_json({"type": "INSPECT_START", "student_id": "mac-01"})
                inspect_cmd = student_ws.receive_json()
                assert inspect_cmd["type"] == "INSPECT" and inspect_cmd["enabled"] is True
                _ = teacher_ws.receive_json()

                teacher_ws.send_json({"type": "UNLOCK_ALL"})
                unlock_cmd = student_ws.receive_json()
                assert unlock_cmd["type"] == "UNLOCK"

            # Unexpected disconnect triggers STUDENT_TAMPER
            tamper_found = False
            for _ in range(5):
                msg = teacher_ws.receive_json()
                if msg.get("type") == "STUDENT_TAMPER":
                    assert msg["student"]["status"] == "tamper"
                    tamper_found = True
                    break
            assert tamper_found


def test_offline_unlock_sync_and_preview_modes(tmp_path: Path) -> None:
    app = make_test_app(tmp_path)
    with TestClient(app) as client:
        with client.websocket_connect("/ws/teacher?token=test-secret-psk") as teacher_ws:
            assert teacher_ws.receive_json()["type"] == "AUTH_OK"
            snap = teacher_ws.receive_json()
            assert snap["preview_mode"] == "eco"

            # Connect two students, lock one, then disconnect and unlock while offline.
            with client.websocket_connect("/ws/student") as s1:
                s1.send_json({"type": "AUTH", "token": "test-secret-psk", "student_id": "mac-10", "seat_label": "Mac-10"})
                ack1 = s1.receive_json()
                assert ack1["type"] == "AUTH_OK"
                assert ack1["locked"] is False
                assert ack1["stream_mode"]["mode"] == "thumbnail"
                _ = teacher_ws.receive_json()

                # Duplicate heartbeat should not emit a second STUDENT_UPDATE
                s1.send_json({"type": "HEARTBEAT", "student_id": "mac-10", "username": "student", "active_app": "Finder", "locked": False})
                s1.send_json({"type": "HEARTBEAT", "student_id": "mac-10", "username": "student", "active_app": "Safari", "locked": False})
                hb = teacher_ws.receive_json()
                assert hb["student"]["active_app"] == "Safari"

                teacher_ws.send_json({"type": "LOCK_ONE", "student_id": "mac-10", "mode": "kiosk", "message": "Eyes Front"})
                assert s1.receive_json()["type"] == "LOCK"
                _ = teacher_ws.receive_json()

            # Drain tamper message
            _ = teacher_ws.receive_json()
            teacher_ws.send_json({"type": "UNLOCK_ONE", "student_id": "mac-10"})
            _ = teacher_ws.receive_json()

            # Reconnect mac-10: AUTH_OK must report locked=False
            with client.websocket_connect("/ws/student") as s1_re:
                s1_re.send_json({"type": "AUTH", "token": "test-secret-psk", "student_id": "mac-10", "seat_label": "Mac-10"})
                ack_re = s1_re.receive_json()
                assert ack_re["type"] == "AUTH_OK"
                assert ack_re["locked"] is False

                teacher_ws.send_json({"type": "SET_PREVIEW_MODE", "mode": "app_only"})
                mode_msg = s1_re.receive_json()
                assert mode_msg == {"type": "STREAM_MODE", "mode": "paused"}


def test_shutdown_unlocks_connected_students(tmp_path: Path) -> None:
    app = make_test_app(tmp_path)
    with TestClient(app) as client:
        with client.websocket_connect("/ws/teacher?token=test-secret-psk") as teacher_ws:
            assert teacher_ws.receive_json()["type"] == "AUTH_OK"
            assert teacher_ws.receive_json()["type"] == "SNAPSHOT"
            with client.websocket_connect("/ws/student") as student_ws:
                student_ws.send_json({"type": "AUTH", "token": "test-secret-psk", "student_id": "mac-99", "seat_label": "Mac-99"})
                assert student_ws.receive_json()["type"] == "AUTH_OK"
                _ = teacher_ws.receive_json()
                teacher_ws.send_json({"type": "LOCK_ONE", "student_id": "mac-99", "mode": "kiosk", "message": "Hold"})
                assert student_ws.receive_json()["type"] == "LOCK"
                # Exiting TestClient triggers lifespan shutdown -> unlock_all_on_shutdown
                unlock_msg = None
                import asyncio
                asyncio.run(app.state.manager.unlock_all_on_shutdown())
                unlock_msg = student_ws.receive_json()
                assert unlock_msg == {"type": "UNLOCK"}


def test_clean_shutdown_and_global_lock_on_reconnect(tmp_path: Path) -> None:
    app = make_test_app(tmp_path)
    with TestClient(app) as client:
        with client.websocket_connect("/ws/teacher?token=test-secret-psk") as teacher_ws:
            assert teacher_ws.receive_json()["type"] == "AUTH_OK"
            assert teacher_ws.receive_json()["type"] == "SNAPSHOT"

            teacher_ws.send_json({"type": "LOCK_ALL", "mode": "kiosk", "message": "Stay Locked"})
            assert teacher_ws.receive_json()["type"] == "GLOBAL_LOCK_STATE"

            with client.websocket_connect("/ws/student") as student_ws:
                student_ws.send_json(
                    {
                        "type": "AUTH",
                        "token": "test-secret-psk",
                        "student_id": "mac-02",
                        "hostname": "imac-02.local",
                        "seat_label": "Mac-02",
                        "username": "bob",
                    }
                )
                assert student_ws.receive_json()["type"] == "AUTH_OK"
                # Immediately receives global LOCK
                lock_cmd = student_ws.receive_json()
                assert lock_cmd["type"] == "LOCK"
                assert lock_cmd["message"] == "Stay Locked"

                student_ws.send_json({"type": "SHUTDOWN", "student_id": "mac-02", "reason": "poweroff"})

            offline_clean = False
            for _ in range(5):
                msg = teacher_ws.receive_json()
                if msg.get("type") == "STUDENT_OFFLINE_CLEAN":
                    assert msg["student"]["status"] == "offline_clean"
                    offline_clean = True
                    break
            assert offline_clean
