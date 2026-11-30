# macOS 13 (Ventura) Intel Student Agent Deployment Guide

## Option 1: One-Command Remote Install (Fastest, No MDM Required)

On each student Intel Mac, open Terminal (or run via SSH / Apple Remote Desktop) and run:

```bash
curl -fsSL https://raw.githubusercontent.com/siegzeon0079/control1/main/student-agent/install_remote.sh | \
  sudo bash -s -- --psk "PASTE_TEACHER_PSK_HERE" --host "192.168.1.10"
```

What this automates:
- Downloads the latest `ClassroomAgent-macos-intel.pkg` from GitHub Releases and strips `com.apple.quarantine`.
- Installs `/Applications/ClassroomAgent.app`, `watchdog.sh`, the LaunchAgent, and root LaunchDaemon with `root:wheel` permissions.
- Writes `/Library/Application Support/ClassroomAgent/config.json` with your PSK, fallback IP, and auto-detected `ComputerName` as `seat_label` (override with `--seat "Mac-01"`).
- Opens **System Settings -> Screen Recording** and **Accessibility** so you can toggle them on (use `--no-open-settings` when deploying via SSH/MDM).

---

## Option 2: `.pkg` Installer (USB Stick, ARD, or MDM)

1. Download `ClassroomAgent-macos-intel.pkg` from the [GitHub Releases](https://github.com/siegzeon0079/control1/releases/latest) page (or build it locally with `./student-agent/build_pkg.sh`).
2. **Optional USB zero-config trick:** Place your pre-configured `config.json` in the **same folder** as `ClassroomAgent-macos-intel.pkg`. The `.pkg` `postinstall` script automatically copies any adjacent `config.json` to `/Library/Application Support/ClassroomAgent/config.json`.
3. Double-click the `.pkg` on the Mac, or install silently over SSH/MDM:
   ```bash
   sudo installer -pkg ClassroomAgent-macos-intel.pkg -target /
   ```

---

## Option 3: Build & Install from Source

On a macOS 13+ machine with Xcode Command Line Tools (`xcode-select --install`):

```bash
cd student-agent
chmod +x build_app.sh build_pkg.sh persistence/install.sh persistence/uninstall.sh persistence/watchdog.sh
./build_app.sh
# Optional: build a distributable .pkg (pass --config path/to/config.json to bake config inside)
./build_pkg.sh
```

### Code Signing (Recommended for TCC & MDM)
Sign with your Developer ID Application / Installer certificates:

```bash
SIGNING_IDENTITY="Developer ID Application: Your School (TEAMID)" ./build_app.sh
INSTALLER_SIGNING_IDENTITY="Developer ID Installer: Your School (TEAMID)" ./build_pkg.sh
codesign -dvv build/ClassroomAgent.app
codesign -dr - build/ClassroomAgent.app
```

### Manual Local Install (`install.sh`)
```bash
sudo ./persistence/install.sh --psk "PASTE_TEACHER_PSK_HERE" --host "192.168.1.10"
```

---

## Grant Screen Recording & Accessibility Permissions

### Option A: MDM PPPC Profile (Recommended for 20–30 Macs)
1. Edit [ClassroomAgent-PPPC.mobileconfig](file:///c:/Users/David/control1/student-agent/pppc/ClassroomAgent-PPPC.mobileconfig) and replace `REPLACE_WITH_DESIGNATED_CODE_REQUIREMENT` with the output of `codesign -dr - /Applications/ClassroomAgent.app` (everything after `designated => `).
2. Replace the placeholder UUIDs with fresh `uuidgen` values.
3. Deploy the `.mobileconfig` via your MDM (Jamf, Kandji, Mosyle, etc.).
   - **Accessibility** (`Accessibility`): Silently pre-approved (`Allowed = true`).
   - **Screen Recording** (`ScreenCapture`): Set to `AllowStandardUserToSetSystemService` (macOS 11+ prohibits silent `Allow` for Screen Recording; standard users can toggle it on without admin credentials).

### Option B: Manual Setup (Per Mac)
1. Open **System Settings -> Privacy & Security -> Screen Recording**, click `+`, and add `/Applications/ClassroomAgent.app`.
2. Open **System Settings -> Privacy & Security -> Accessibility**, click `+`, and add `/Applications/ClassroomAgent.app`.

---

## Verify Anti-Tamper & Watchdog Behavior

1. **Hidden UI:** Confirm `ClassroomAgent` does not appear in the Dock, `Cmd+Tab`, or `Cmd+Option+Esc`.
2. **Activity Monitor Kill:** Force-quit `ClassroomAgent` in Activity Monitor; `launchd` respawns it within ~2 seconds (`ThrottleInterval = 2`).
3. **Terminal Unload Test:** If someone runs `launchctl bootout gui/$(id -u)/com.school.classroomagent`, the root watchdog detects it within 5 seconds and re-bootstraps the agent.
4. **Tamper Alert:** Toggle Wi-Fi off on the Mac; the Teacher Console immediately turns that student's tile bright red with `"Offline / Disconnected"` and a timestamp.
