# Self-Hosted LAN Classroom Management System

A decoupled, zero-cloud Classroom Management System for **macOS 13 (Ventura)** student Macs and a **Windows 10/11 or macOS** teacher console, operating entirely over a Local Area Network (LAN).

## Repository Structure

| Component | Path | Description |
| --- | --- | --- |
| Project Checklist | [TODO.md](file:///c:/Users/David/control1/TODO.md) | Implementation status and on-device lab rollout checklist |
| Architecture & Protocol | [ARCHITECTURE_AND_PROTOCOL.md](file:///c:/Users/David/control1/docs/ARCHITECTURE_AND_PROTOCOL.md) | mDNS discovery, WebSocket JSON/binary wire schema, security & firewall spec |
| Windows Deployment | [DEPLOYMENT_WINDOWS.md](file:///c:/Users/David/control1/docs/DEPLOYMENT_WINDOWS.md) | Python setup, `netsh` firewall rules, and PyInstaller `.exe` packaging |
| macOS Deployment | [DEPLOYMENT_MACOS.md](file:///c:/Users/David/control1/docs/DEPLOYMENT_MACOS.md) | Compiling, signing, TCC/PPPC permissions, LaunchAgent & root Watchdog setup |
| Teacher Console | [server.py](file:///c:/Users/David/control1/teacher-console/server.py) / [index.html](file:///c:/Users/David/control1/teacher-console/index.html) | FastAPI + WebSockets + `zeroconf` server and dark-mode classroom grid UI |
| Student Agent | [main.swift](file:///c:/Users/David/control1/student-agent/Sources/ClassroomAgent/main.swift) | Native Swift daemon with `NWBrowser`, `ScreenCaptureKit`, `NSWorkspace`, and Kiosk lock |
| Persistence & Watchdog | [persistence/](file:///c:/Users/David/control1/student-agent/persistence/install.sh) | `LaunchAgent`, root `LaunchDaemon`, 5s `watchdog.sh`, and `install.sh` |
| MDM PPPC Profile | [ClassroomAgent-PPPC.mobileconfig](file:///c:/Users/David/control1/student-agent/pppc/ClassroomAgent-PPPC.mobileconfig) | Privacy Preferences Policy Control profile for Accessibility & Screen Recording |

## Quick Start

1. **Teacher Console (Windows/macOS):**
   ```powershell
   cd teacher-console
   python -m venv .venv
   .venv\Scripts\Activate.ps1
   pip install -r requirements.txt
   # Run as Administrator once on Windows:
   .\configure_firewall.ps1
   python server.py --room "Lab-101"
   ```
   Open `http://localhost:8000` in your browser and enter the Pre-Shared Key (PSK) printed in the console (or saved in `teacher_config.json`).

2. **Student Agent (macOS 13 Ventura):**
   See [DEPLOYMENT_MACOS.md](file:///c:/Users/David/control1/docs/DEPLOYMENT_MACOS.md) to build `ClassroomAgent.app`, configure `/Library/Application Support/ClassroomAgent/config.json`, grant Screen Recording & Accessibility permissions, and run `sudo student-agent/persistence/install.sh`.
