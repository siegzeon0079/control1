# macOS 13 (Ventura) Student Agent Deployment Guide

## 1. Build & Sign `ClassroomAgent.app`

On a macOS 13+ machine with Xcode Command Line Tools (`xcode-select --install`):

```bash
cd student-agent
chmod +x build_app.sh
./build_app.sh
```

This compiles `Sources/ClassroomAgent/main.swift` and outputs `build/ClassroomAgent.app` with `Info.plist` (`LSUIElement = true`).

### Code Signing (Recommended for TCC & MDM)
Sign with your Developer ID Application or institutional code-signing certificate:

```bash
SIGNING_IDENTITY="Developer ID Application: Your School (TEAMID)" ./build_app.sh
codesign -dvv build/ClassroomAgent.app
codesign -dr - build/ClassroomAgent.app
```

Note the designated requirement printed by `codesign -dr -` for the MDM PPPC profile below.

## 2. Configure the Student Agent

Create `/Library/Application Support/ClassroomAgent/config.json` (or copy `student-agent/config.example.json`):

```json
{
  "psk": "PASTE_TEACHER_PSK_HERE",
  "seat_label": "Mac-01",
  "fallback_host": "192.168.1.10",
  "fallback_port": 8000,
  "ws_path": "/ws/student",
  "prefer_static_fallback": false
}
```

## 3. Grant Screen Recording & Accessibility Permissions

### Option A: MDM PPPC Profile (Recommended for 20–30 Macs)
1. Edit [ClassroomAgent-PPPC.mobileconfig](file:///c:/Users/David/control1/student-agent/pppc/ClassroomAgent-PPPC.mobileconfig) and replace `REPLACE_WITH_DESIGNATED_CODE_REQUIREMENT` with the output of `codesign -dr - /Applications/ClassroomAgent.app` (everything after `designated => `).
2. Replace the placeholder UUIDs with fresh `uuidgen` values.
3. Deploy the `.mobileconfig` via your MDM (Jamf, Kandji, Mosyle, etc.).
   - **Accessibility** (`SystemPolicyAllFiles` / `Accessibility`): Silently pre-approved (`Allowed = true`).
   - **Screen Recording** (`ScreenCapture`): Set to `AllowStandardUserToSetSystemService` (macOS 11+ prohibits silent `Allow` for Screen Recording; standard users can toggle it on without admin credentials).

### Option B: Manual Setup (Per Mac)
1. Open **System Settings -> Privacy & Security -> Screen Recording**, click `+`, and add `/Applications/ClassroomAgent.app`.
2. Open **System Settings -> Privacy & Security -> Accessibility**, click `+`, and add `/Applications/ClassroomAgent.app`.

## 4. Install LaunchAgent & Root Watchdog

Copy `build/ClassroomAgent.app` to `/Applications/ClassroomAgent.app`, then run the installer as `root`:

```bash
sudo chmod +x student-agent/persistence/install.sh student-agent/persistence/uninstall.sh student-agent/persistence/watchdog.sh
sudo ./student-agent/persistence/install.sh
```

The installer sets exact ownership and permissions:
- `/Library/LaunchAgents/com.school.classroomagent.plist` (`root:wheel`, `644`)
- `/Library/LaunchDaemons/com.school.classroomwatchdog.plist` (`root:wheel`, `644`)
- `/Library/Application Support/ClassroomAgent/watchdog.sh` (`root:wheel`, `755`)
- `/Library/Application Support/ClassroomAgent/config.json` (`root:wheel`, `644`)

## 5. Verify Anti-Tamper & Watchdog Behavior

1. **Hidden UI:** Confirm `ClassroomAgent` does not appear in the Dock, `Cmd+Tab`, or `Cmd+Option+Esc`.
2. **Activity Monitor Kill:** Force-quit `ClassroomAgent` in Activity Monitor; `launchd` respawns it within ~2 seconds (`ThrottleInterval = 2`).
3. **Terminal Unload Test:** If someone runs `launchctl bootout gui/$(id -u)/com.school.classroomagent`, the root watchdog detects it within 5 seconds and re-bootstraps the agent.
4. **Tamper Alert:** Toggle Wi-Fi off on the Mac; the Teacher Console immediately turns that student's tile bright red with `"Offline / Disconnected"` and a timestamp.
