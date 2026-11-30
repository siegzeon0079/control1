# Classroom Management System — Project TODO

## Phase 1: Architecture & Protocol Specification
- [x] Define cross-platform LAN mDNS discovery (`zeroconf` `_classroom._tcp.local.` <-> Apple `NWBrowser`) and static IP fallback
- [x] Document WebSocket JSON & binary `FRAME` protocol (`AUTH`, `HEARTBEAT`, `FRAME`, `LOCK`, `UNLOCK`, `INSPECT`, `STREAM_MODE`, `SHUTDOWN`, tamper events)
- [x] Document Windows Defender Firewall rules (TCP `8000`, UDP `5353`) and security model (PSK + loopback teacher UI)

## Phase 2: Teacher Console (Windows 10/11 & macOS)
- [x] Implement FastAPI + WebSocket + `zeroconf` backend ([server.py](file:///c:/Users/David/control1/teacher-console/server.py))
- [x] Implement responsive dark-mode classroom grid dashboard ([index.html](file:///c:/Users/David/control1/teacher-console/index.html)) with Click-to-Inspect modal, bulk/single lock, Wi-Fi preview mode selector (`Eco` / `App-Only` / `Standard`), live bandwidth pill, and red tamper-alert tiles
- [x] Add graceful shutdown `UNLOCK`, authoritative lock sync on reconnect, and delta-only heartbeat updates in [server.py](file:///c:/Users/David/control1/teacher-console/server.py)
- [x] Add Windows Firewall PowerShell helper ([configure_firewall.ps1](file:///c:/Users/David/control1/teacher-console/configure_firewall.ps1)) and PyInstaller build script ([build_windows_exe.ps1](file:///c:/Users/David/control1/teacher-console/build_windows_exe.ps1))
- [x] Add virtual student simulator ([simulate_students.py](file:///c:/Users/David/control1/teacher-console/simulate_students.py)) and automated test suite ([test_server.py](file:///c:/Users/David/control1/teacher-console/tests/test_server.py))

## Phase 3: Student Agent (macOS 13 Ventura)
- [x] Implement native Swift client daemon ([main.swift](file:///c:/Users/David/control1/student-agent/Sources/ClassroomAgent/main.swift)) with `NWBrowser`, `ScreenCaptureKit` + `CGDisplayCreateImage` fallback, `NSWorkspace` active app tracking, and `CGShieldingWindowLevel` kiosk lock overlay
- [x] Add anti-stranded-lock safeguards (20s disconnect auto-unlock countdown, WebSocket ping/send failure detection, reconnect lock sync, and `Cmd+Option+Control+Shift+U` local teacher override) and Wi-Fi optimizations (static-screen deduplication, auto-pause when no teacher is viewing, staggered capture, and send backpressure) in [main.swift](file:///c:/Users/David/control1/student-agent/Sources/ClassroomAgent/main.swift)
- [x] Configure [Info.plist](file:///c:/Users/David/control1/student-agent/Info.plist) with `LSUIElement = true` and `NSAllowsLocalNetworking = true`
- [x] Add SwiftPM manifest ([Package.swift](file:///c:/Users/David/control1/student-agent/Package.swift)), [config.example.json](file:///c:/Users/David/control1/student-agent/config.example.json), and [build_app.sh](file:///c:/Users/David/control1/student-agent/build_app.sh)

## Phase 4: Anti-Tamper Persistence, Watchdog & MDM PPPC
- [x] Create system-wide LaunchAgent ([com.school.classroomagent.plist](file:///c:/Users/David/control1/student-agent/persistence/com.school.classroomagent.plist))
- [x] Create root LaunchDaemon ([com.school.classroomwatchdog.plist](file:///c:/Users/David/control1/student-agent/persistence/com.school.classroomwatchdog.plist)) and 5-second watchdog ([watchdog.sh](file:///c:/Users/David/control1/student-agent/persistence/watchdog.sh))
- [x] Create root [install.sh](file:///c:/Users/David/control1/student-agent/persistence/install.sh) (with CLI flags, upgrade overwrite, quarantine removal, and auto-config), [uninstall.sh](file:///c:/Users/David/control1/student-agent/persistence/uninstall.sh), [build_pkg.sh](file:///c:/Users/David/control1/student-agent/build_pkg.sh), and [install_remote.sh](file:///c:/Users/David/control1/student-agent/install_remote.sh)
- [x] Configure GitHub Actions ([build.yml](file:///c:/Users/David/control1/.github/workflows/build.yml)) to compile macOS Intel (`x86_64`) `ClassroomAgent.app` + `.pkg` and publish to `latest` GitHub Release
- [x] Create MDM PPPC profile template ([ClassroomAgent-PPPC.mobileconfig](file:///c:/Users/David/control1/student-agent/pppc/ClassroomAgent-PPPC.mobileconfig))

## Code & Test Follow-Ups
- [ ] Add `pytest` and `httpx` to `teacher-console/requirements-dev.txt` (or `requirements.txt`) so the 6-test suite in [test_server.py](file:///c:/Users/David/control1/teacher-console/tests/test_server.py) is reproducible without manual installs
- [ ] Replace or supplement the direct `unlock_all_on_shutdown()` call in `test_shutdown_unlocks_connected_students` with a live `GracefulClassroomServer` shutdown integration test inside [test_server.py](file:///c:/Users/David/control1/teacher-console/tests/test_server.py)
- [ ] Remove the redundant second `UNLOCK` shutdown call so `unlock_all_on_shutdown()` runs once cleanly (deduplicating `GracefulClassroomServer.shutdown()` vs. FastAPI `lifespan` cleanup in [server.py](file:///c:/Users/David/control1/teacher-console/server.py))

## Phase 5: On-Device Rollout & Lab Verification (Admin Action Items)
- [ ] **Teacher Machine (Windows 10/11):** Install Python dependencies (`pip install -r teacher-console/requirements.txt`), run `configure_firewall.ps1` as Administrator, and optionally build standalone `ClassroomConsole.exe` via `build_windows_exe.ps1`
- [x] **Student Macs (macOS 13 Ventura):** Compile `ClassroomAgent.app` (Intel `x86_64`) via GitHub Actions ([build.yml](file:///c:/Users/David/control1/.github/workflows/build.yml)) — verified clean compilation with zero Swift warnings
- [ ] **TCC Permissions:** Deploy `ClassroomAgent-PPPC.mobileconfig` via MDM (with your `codesign -dr -` CodeRequirement) or manually grant **Screen Recording** and **Accessibility** in System Settings
- [ ] **Install Persistence:** On each Intel Mac, run the one-command remote installer (`curl -fsSL https://raw.githubusercontent.com/siegzeon0079/control1/main/student-agent/install_remote.sh | sudo bash -s -- --psk "<PSK>" --host "<TEACHER_IP>"`) or deploy `ClassroomAgent-macos-intel.pkg`
- [ ] **Lab Drill 1 (mDNS & Previews):** Start Teacher Console, verify student Macs auto-appear in `http://localhost:8000` with live `Eco Wi-Fi (480×270)` thumbnails and active app names
- [ ] **Lab Drill 2 (Kiosk Lock & Inspect):** Test single/bulk Lock ("Eyes Front"), verify `Cmd+Tab` / Mission Control / Force Quit are blocked, test Unlock, and test Click-to-Inspect high-res stream
- [ ] **Lab Drill 3 (Anti-Tamper & Watchdog):** Force-quit `ClassroomAgent` in Activity Monitor (verify ~2s LaunchAgent respawn), run `launchctl bootout` as test (verify ~5s root watchdog respawn), and toggle Wi-Fi off (verify bright red `"Offline / Disconnected"` tamper alert on Teacher Console)
- [ ] **Lab Drill 4 (Disconnect Auto-Unlock & Wi-Fi Light Mode):** Lock a student Mac, turn off Wi-Fi or stop the Teacher Console, verify the countdown warning appears and the Mac auto-unlocks after `disconnect_unlock_seconds` (20s); test `Cmd+Option+Control+Shift+U` emergency override; switch between `Eco Wi-Fi` and `App-Only` preview modes and verify bandwidth drops on the header pill
