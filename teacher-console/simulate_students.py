#!/usr/bin/env python3
"""Virtual student simulator for testing the Teacher Console without physical Macs."""

from __future__ import annotations

import argparse
import asyncio
import json
import random
import struct
import time
from io import BytesIO

import websockets

APPS = ["Safari", "Xcode", "Preview", "Terminal", "Pages", "Keynote", "Finder"]


def make_minimal_jpeg(width: int = 320, height: int = 180) -> bytes:
    """Create a valid minimal JPEG payload (using Pillow if present, else a valid 1x1 JPEG)."""
    try:
        from PIL import Image, ImageDraw  # type: ignore

        img = Image.new("RGB", (width, height), (24, 34, 52))
        draw = ImageDraw.Draw(img)
        draw.rectangle([10, 10, width - 10, height - 10], outline=(59, 130, 246), width=3)
        draw.text((24, 24), f"Simulated Student @ {time.strftime('%H:%M:%S')}", fill=(226, 232, 240))
        buf = BytesIO()
        img.save(buf, format="JPEG", quality=60)
        return buf.getvalue()
    except ImportError:
        # Minimal valid 1x1 dark-blue JPEG
        return bytes.fromhex(
            "ffd8ffe000104a46494600010101004800480000ffdb004300080606070605080707070909"
            "080a0c140d0c0b0b0c1912130f141d1a1f1e1d1a1c1c20242e2720222c231c1c2837292c30"
            "313434341f27393d38323c2e333432ffc0000b080001000101011100ffc4001f0000010501"
            "010101010100000000000000000102030405060708090a0bffda0008010100003f00d2cf20"
            "ffd9"
        )


def pack_frame(jpeg_bytes: bytes, inspect: bool = False, width: int = 854, height: int = 480) -> bytes:
    flags = 0x01 if inspect else 0x00
    header = struct.pack("!BBHHQ", 0x46, flags, width, height, int(time.time() * 1000))
    return header + jpeg_bytes


async def run_student(index: int, url: str, psk: str, simulate_tamper_after: float | None) -> None:
    student_id = f"sim-mac-{index:02d}"
    seat_label = f"Mac-{index:02d}"
    hostname = f"imac-lab-{index:02d}.local"
    username = f"student{index:02d}"
    locked = False
    inspecting = False
    stream_mode = "thumbnail"  # thumbnail | inspect | paused
    frame_interval = 3.0
    frame_width = 480
    frame_height = 270
    start_time = time.monotonic()

    def apply_stream_mode(data: dict) -> None:
        nonlocal stream_mode, inspecting, frame_interval, frame_width, frame_height
        mode = data.get("mode", "thumbnail")
        stream_mode = mode
        if mode == "paused":
            inspecting = False
        elif mode == "inspect":
            inspecting = True
            fps = float(data.get("fps") or 2.0)
            frame_interval = max(0.25, 1.0 / max(0.1, fps))
            frame_width = int(data.get("max_width") or 960)
            frame_height = int(data.get("max_height") or 540)
        else:
            inspecting = False
            fps = float(data.get("fps") or 0.33)
            frame_interval = max(0.5, 1.0 / max(0.1, fps))
            frame_width = int(data.get("max_width") or 480)
            frame_height = int(data.get("max_height") or 270)

    async with websockets.connect(url) as ws:
        await ws.send(
            json.dumps(
                {
                    "type": "AUTH",
                    "token": psk,
                    "student_id": student_id,
                    "hostname": hostname,
                    "seat_label": seat_label,
                    "username": username,
                    "os_version": "macOS 13.6.7 (Simulated)",
                    "agent_version": "1.1.0-sim",
                }
            )
        )
        ack = json.loads(await ws.recv())
        if ack.get("type") != "AUTH_OK":
            raise RuntimeError(f"[{seat_label}] Auth failed: {ack}")
        locked = bool(ack.get("locked", False))
        if isinstance(ack.get("stream_mode"), dict):
            apply_stream_mode(ack["stream_mode"])
        print(f"[{seat_label}] Connected & authenticated (mode={stream_mode}, locked={locked})")

        async def rx_loop() -> None:
            nonlocal locked, inspecting
            async for msg in ws:
                if isinstance(msg, str):
                    data = json.loads(msg)
                    mtype = data.get("type")
                    if mtype == "LOCK":
                        locked = True
                        print(f"[{seat_label}] LOCK ({data.get('mode')}): {data.get('message')}")
                    elif mtype == "UNLOCK":
                        locked = False
                        print(f"[{seat_label}] UNLOCK")
                    elif mtype == "STREAM_MODE":
                        apply_stream_mode(data)
                        print(f"[{seat_label}] STREAM_MODE -> {stream_mode}")
                    elif mtype == "INSPECT":
                        enabled = bool(data.get("enabled"))
                        if enabled:
                            apply_stream_mode({"mode": "inspect", **data})
                        else:
                            apply_stream_mode({"mode": "thumbnail"})
                        print(f"[{seat_label}] INSPECT -> {inspecting}")

        async def tx_loop() -> None:
            app = random.choice(APPS)
            last_hb = 0.0
            last_frame = 0.0
            while True:
                now = time.monotonic()
                if simulate_tamper_after and (now - start_time) >= simulate_tamper_after:
                    print(f"[{seat_label}] Simulating unexpected disconnect (tamper)!")
                    return
                if now - last_hb >= 5.0:
                    if random.random() < 0.15:
                        app = random.choice(APPS)
                    await ws.send(
                        json.dumps(
                            {
                                "type": "HEARTBEAT",
                                "student_id": student_id,
                                "username": username,
                                "active_app": app,
                                "bundle_id": f"com.apple.{app.lower()}",
                                "locked": locked,
                                "screen_recording_granted": True,
                                "accessibility_granted": True,
                                "ts": int(time.time() * 1000),
                            }
                        )
                    )
                    last_hb = now
                if stream_mode != "paused" and (now - last_frame) >= frame_interval:
                    await ws.send(
                        pack_frame(
                            make_minimal_jpeg(frame_width, frame_height),
                            inspect=inspecting,
                            width=frame_width,
                            height=frame_height,
                        )
                    )
                    last_frame = now
                await asyncio.sleep(0.25)

        rx_task = asyncio.create_task(rx_loop())
        tx_task = asyncio.create_task(tx_loop())
        done, pending = await asyncio.wait([rx_task, tx_task], return_when=asyncio.FIRST_COMPLETED)
        for task in pending:
            task.cancel()
        for task in done:
            if not task.cancelled() and task.exception():
                raise task.exception()


async def main() -> None:
    parser = argparse.ArgumentParser(description="Simulate macOS student agents")
    parser.add_argument("--url", default="ws://127.0.0.1:8000/ws/student")
    parser.add_argument("--psk", required=True)
    parser.add_argument("--count", type=int, default=4)
    parser.add_argument("--tamper-last-after", type=float, default=None)
    args = parser.parse_args()

    tasks = []
    for i in range(1, args.count + 1):
        tamper = args.tamper_last_after if (args.tamper_last_after and i == args.count) else None
        tasks.append(run_student(i, args.url, args.psk, tamper))
    await asyncio.gather(*tasks)


if __name__ == "__main__":
    asyncio.run(main())
