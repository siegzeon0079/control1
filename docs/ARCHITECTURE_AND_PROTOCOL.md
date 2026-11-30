# Architecture & Wire Protocol Specification

## 1. System Overview

The system is a self-hosted, LAN-only client-server architecture with zero internet or cloud dependencies:

- **Teacher Console** (`teacher-console/server.py` + `index.html`): Python 3 FastAPI + WebSocket server with `zeroconf` mDNS broadcasting. Runs natively on Windows 10/11 (or PyInstaller `.exe`) and macOS.
- **Student Agent** (`student-agent/Sources/ClassroomAgent/main.swift`): Native Swift `.app` bundle (`LSUIElement = true`) on macOS 13 Ventura. Uses `NWBrowser` for Bonjour discovery, `ScreenCaptureKit` (with `CGDisplayCreateImage` fallback) for low-bandwidth JPEG frames, `NSWorkspace` for active app & username telemetry, and `CGShieldingWindowLevel()` + `NSApplication.PresentationOptions` for kiosk screen locking.

```mermaid
flowchart LR
    subgraph StudentMac["Student Mac (macOS 13)"]
        WD["Root LaunchDaemon\n(watchdog.sh, 5s)"] -->|bootstraps if unloaded| LA["System LaunchAgent\n(KeepAlive, 2s)"]
        LA --> SA["ClassroomAgent.app\n(LSUIElement=true)"]
        SA -->|ScreenCaptureKit / CGDisplay| JPEG["JPEG Encoder\n480p @ 0.5-1 FPS"]
        SA -->|CGShieldingWindowLevel| LOCK["Kiosk Lock Overlay"]
    end

    subgraph LAN["Local Area Network (LAN)"]
        MDNS["mDNS / Bonjour\nUDP 5353 (_classroom._tcp.local.)"]
        WS["WebSocket\nTCP 8000 (/ws/student)"]
    end

    subgraph Teacher["Teacher Console (Windows 10/11 or macOS)"]
        ZC["zeroconf Broadcaster"] --> MDNS
        API["FastAPI + WebSocket Hub\n(server.py)"] <--> WS
        UI["Teacher Dashboard\nhttp://localhost:8000"] <-->|/ws/teacher| API
    end

    MDNS -->|NWBrowser + IPv4 resolve| SA
    JPEG --> WS
```

---

## 2. Cross-Platform mDNS Discovery (`zeroconf` <-> `NWBrowser`)

1. **Teacher Advertisement (`zeroconf`)**:
   - On startup, `server.py` determines the primary non-loopback LAN IPv4 address (overridable via `--advertise-ip`).
   - It registers a Bonjour/mDNS service via `Zeroconf(ip_version=IPVersion.V4Only)`:
     - **Service Type**: `_classroom._tcp.local.`
     - **Instance Name**: `<RoomName>._classroom._tcp.local.`
     - **Port**: `8000` (default)
     - **TXT Record**:
       - `version=1`
       - `ws_path=/ws/student`
       - `room=<RoomName>`
2. **Student Discovery (`NWBrowser`)**:
   - The Swift agent starts `NWBrowser(for: .bonjourWithTXTRecord(type: "_classroom._tcp", domain: "local."), using: params)` on `com.apple.network` queue.
   - When a `.added` or `.changed` result arrives, the agent extracts `ws_path` from the `NWTXTRecord` dictionary.
   - Because `URLSessionWebSocketTask` requires a host/port URL, the agent resolves `NWEndpoint.service` using a short-lived `NWConnection` configured with `NWProtocolIP.Options.version = .v4`. Once `.ready`, it reads `connection.currentPath?.remoteEndpoint` to obtain the resolved IPv4 address and TCP port, cancels the probe connection, and connects via `ws://<ipv4>:<port><ws_path>`.
3. **Static Fallback**:
   - If mDNS is blocked across VLANs or does not resolve within 5 seconds (or `prefer_static_fallback` is `true` in `/Library/Application Support/ClassroomAgent/config.json`), the agent connects directly to `fallback_host:fallback_port`.

---

## 3. WebSocket Endpoints & Message Schema

### Endpoints
- **`/ws/student`**: Student Agents connect here. Requires `AUTH` within 5 seconds.
- **`/ws/teacher`**: Browser dashboard connects here. Restricted to loopback clients (`127.0.0.1`, `::1`) by default unless `--allow-remote-teacher` is set. Requires `AUTH` (or `?token=`) matching the server PSK.

### 3.1 Student <-> Server JSON Messages

| Direction | `type` | Payload Fields | Purpose |
| --- | --- | --- | --- |
| Student -> Server | `AUTH` | `token` (string), `student_id` (UUID string), `hostname`, `seat_label`, `username`, `os_version`, `agent_version` | Authenticate handshake with PSK (`hmac.compare_digest`) and register machine identity. |
| Server -> Student | `AUTH_OK` | `room`, `server_time_ms`, `locked` (bool), `stream_mode` (object) | Confirms authentication, syncs authoritative lock state, and sets initial Wi-Fi stream mode (`paused`, `thumbnail`, or `inspect`). Followed by `LOCK` if `locked` is `true`. |
| Server -> Student | `AUTH_ERROR` | `reason` | Sent before closing socket with code `4001`. |
| Student -> Server | `HEARTBEAT` | `student_id`, `username`, `active_app`, `bundle_id`, `locked` (bool), `screen_recording_granted` (bool), `accessibility_granted` (bool), `ts` (int ms) | Sent every 5 seconds (configurable) and immediately on `NSWorkspace.didActivateApplicationNotification`. Server broadcasts to dashboard only on state delta. |
| Student -> Server | `SHUTDOWN` | `student_id`, `reason`, `ts` | Sent on `NSWorkspace.willPowerOffNotification` so legitimate shutdowns do not trigger tamper alerts. |
| Server -> Student | `LOCK` | `mode` (`"kiosk"` \| `"login_window"`), `message` (string) | Presents full-screen `CGShieldingWindowLevel()` overlay + `NSApplication.PresentationOptions`, or invokes `SACLockScreenImmediate()`. |
| Server -> Student | `UNLOCK` | *(none)* | Dismisses kiosk lock overlay and restores `NSApp.presentationOptions = []`. Also sent automatically to connected students on graceful server shutdown. |
| Server -> Student | `STREAM_MODE` | `mode` (`"paused"` \| `"thumbnail"` \| `"inspect"`), `max_width`, `max_height`, `fps`, `jpeg_quality` | Dynamically pauses/resumes or switches preview preset (`eco` 480×270 @ 0.33 FPS, `standard` 640×360 @ 0.5 FPS, `app_only` paused). |
| Server -> Student | `INSPECT` | `enabled` (bool), `max_width` (int), `fps` (float), `jpeg_quality` (float) | Switches student capture between thumbnail stream and 540p @ 2 FPS inspect stream (while pausing other students on Wi-Fi). |

### 3.2 Binary `FRAME` Wire Format

Binary WebSocket frames avoid ~33% base64 overhead across 20–30 concurrent student streams:

- **Student -> Server (14-byte big-endian header + raw JPEG):**
  ```
  Offset  Size  Type     Field
  0       1     uint8    Magic = 0x46 ('F')
  1       1     uint8    Flags (0x00 = thumbnail, 0x01 = inspect)
  2       2     uint16   Width (pixels, big-endian)
  4       2     uint16   Height (pixels, big-endian)
  6       8     uint64   Timestamp (epoch ms, big-endian)
  14      N     bytes    Raw JPEG payload
  ```
  *(Server also accepts a JSON `FRAME` fallback with base64 `data` for compatibility.)*

- **Server -> Teacher UI (15-byte+ big-endian header + raw JPEG):**
  ```
  Offset  Size  Type     Field
  0       1     uint8    Magic = 0x46 ('F')
  1       1     uint8    Flags (0x00 = thumbnail, 0x01 = inspect)
  2       1     uint8    id_len (UTF-8 byte length of student_id)
  3       id_len bytes   student_id (UTF-8)
  3+id_len 2    uint16   Width (big-endian)
  5+id_len 2    uint16   Height (big-endian)
  7+id_len 8    uint64   Timestamp (epoch ms, big-endian)
  15+id_len N   bytes    Raw JPEG payload
  ```

### 3.3 Teacher <-> Server JSON Messages

- **Server -> Teacher:** `SNAPSHOT`, `STUDENT_UPDATE`, `STUDENT_TAMPER`, `STUDENT_OFFLINE_CLEAN`, `GLOBAL_LOCK_STATE`, `PREVIEW_MODE`, `EVENT_LOG`.
- **Teacher -> Server:** `LOCK_ONE`, `UNLOCK_ONE`, `LOCK_ALL`, `UNLOCK_ALL`, `INSPECT_START`, `INSPECT_STOP`, `SET_PREVIEW_MODE`, `CLEAR_TAMPER`, `DISMISS_STUDENT`.

---

## 4. Security, Resilience, Wi-Fi Optimization & Windows Firewall

- **PSK Authentication:** All `/ws/student` and `/ws/teacher` handshakes validate the Pre-Shared Key using constant-time `hmac.compare_digest`.
- **Tamper Detection:** Any `/ws/student` disconnect without a preceding `SHUTDOWN` message (including Wi-Fi toggling, process kill, or heartbeat timeout > 20s) transitions the student tile to `status = "tamper"` (`"Offline / Disconnected"`) with a bright red card highlight and disconnect timestamp.
- **Anti-Stranded-Lock Failsafes:**
  - **Disconnect Auto-Unlock (`disconnect_unlock_seconds`, default `20s`):** If a student Mac loses connection while kiosk-locked, the overlay displays a countdown warning and automatically unlocks if reconnection does not succeed within the grace window.
  - **Ping/Send Failure Detection:** WebSocket ping timeouts (2 consecutive missed pongs) and frame-send errors immediately trigger `handleDisconnect` so silent Wi-Fi drops are caught promptly.
  - **Authoritative Reconnect Sync & Shutdown Unlock:** `AUTH_OK` carries `locked` so a student reconnecting after an offline unlock or server restart clears any stale local lock. Graceful Teacher Console shutdown sends `UNLOCK` to all connected students before closing.
  - **Local Teacher Override (`Cmd+Option+Control+Shift+U`):** Opens an inline override prompt on the kiosk lock screen verified against `emergency_unlock_code` (or the classroom `psk`).
- **Wi-Fi Bandwidth & Supervision Optimizations:**
  - **Presets:** `eco` (default: 480×270 @ 0.33 FPS, JPEG 0.40), `app_only` (paused video, active app/lock telemetry only), `standard` (640×360 @ 0.5 FPS, JPEG 0.50), and `inspect` (960×540 @ 2.0 FPS, JPEG 0.60).
  - **Auto-Pause & Focus:** Student video capture automatically pauses when no Teacher Dashboard browser is connected, and other students pause while one student is being inspected.
  - **Static-Screen Deduplication & Backpressure:** A 32×18 grayscale fingerprint skips JPEG encoding/transmission when screen content is unchanged (`frame_diff_threshold: 2.5`, keyframe every `20s`, or `30s` while locked), and in-flight frame backpressure drops stale frames on congested Wi-Fi.
  - **Delta Heartbeats & Staggered Jitter:** Server broadcasts `STUDENT_UPDATE` only when heartbeat fields change; agent applies `0.2–2.5s` start stagger and `±25%` reconnect jitter.
- **Windows Firewall Ports:**
  - **TCP `8000` (Inbound, Private & Domain profiles):** WebSocket & HTTP server (`server.py`).
  - **UDP `5353` (Inbound & Outbound, Private & Domain profiles):** mDNS/Bonjour (`_classroom._tcp.local.`).
