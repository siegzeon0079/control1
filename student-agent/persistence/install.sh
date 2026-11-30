#!/usr/bin/env bash
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Error: Run this installer as root (sudo ./install.sh)." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_SRC="$SCRIPT_DIR/../build/ClassroomAgent.app"
APP_DST="/Applications/ClassroomAgent.app"
SUPPORT_DIR="/Library/Application Support/ClassroomAgent"
AGENT_PLIST="/Library/LaunchAgents/com.school.classroomagent.plist"
DAEMON_PLIST="/Library/LaunchDaemons/com.school.classroomwatchdog.plist"

if [[ -d "$APP_SRC" && ! -d "$APP_DST" ]]; then
    echo "==> Copying ClassroomAgent.app to /Applications..."
    cp -R "$APP_SRC" "$APP_DST"
fi

if [[ ! -x "$APP_DST/Contents/MacOS/ClassroomAgent" ]]; then
    echo "Error: $APP_DST not found. Build ClassroomAgent.app first with build_app.sh." >&2
    exit 1
fi

mkdir -p "$SUPPORT_DIR"

if [[ ! -f "$SUPPORT_DIR/config.json" ]]; then
    cp "$SCRIPT_DIR/../config.example.json" "$SUPPORT_DIR/config.json"
    echo "==> Created $SUPPORT_DIR/config.json (edit PSK and seat_label before class!)"
fi

cp "$SCRIPT_DIR/watchdog.sh" "$SUPPORT_DIR/watchdog.sh"
cp "$SCRIPT_DIR/com.school.classroomagent.plist" "$AGENT_PLIST"
cp "$SCRIPT_DIR/com.school.classroomwatchdog.plist" "$DAEMON_PLIST"

chown -R root:wheel "$APP_DST" "$SUPPORT_DIR" "$AGENT_PLIST" "$DAEMON_PLIST"
chmod 755 "$SUPPORT_DIR" "$SUPPORT_DIR/watchdog.sh"
chmod 644 "$SUPPORT_DIR/config.json" "$AGENT_PLIST" "$DAEMON_PLIST"

# Load root watchdog LaunchDaemon
launchctl bootout system/com.school.classroomwatchdog 2>/dev/null || true
launchctl enable system/com.school.classroomwatchdog
launchctl bootstrap system "$DAEMON_PLIST"

# Load LaunchAgent for currently logged-in GUI user (if any)
CONSOLE_USER="$(stat -f%Su /dev/console 2>/dev/null || echo "")"
if [[ -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" && "$CONSOLE_USER" != "loginwindow" ]]; then
    CONSOLE_UID="$(id -u "$CONSOLE_USER")"
    launchctl bootout "gui/$CONSOLE_UID/com.school.classroomagent" 2>/dev/null || true
    launchctl enable "gui/$CONSOLE_UID/com.school.classroomagent"
    launchctl bootstrap "gui/$CONSOLE_UID" "$AGENT_PLIST"
    echo "==> Bootstrapped ClassroomAgent for GUI user: $CONSOLE_USER (uid=$CONSOLE_UID)"
fi

echo "==> Installation complete."
