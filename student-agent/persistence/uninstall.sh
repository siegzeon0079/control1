#!/usr/bin/env bash
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Error: Run as root (sudo ./uninstall.sh)." >&2
    exit 1
fi

AGENT_PLIST="/Library/LaunchAgents/com.school.classroomagent.plist"
DAEMON_PLIST="/Library/LaunchDaemons/com.school.classroomwatchdog.plist"

launchctl bootout system/com.school.classroomwatchdog 2>/dev/null || true

CONSOLE_USER="$(stat -f%Su /dev/console 2>/dev/null || echo "")"
if [[ -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" && "$CONSOLE_USER" != "loginwindow" ]]; then
    CONSOLE_UID="$(id -u "$CONSOLE_USER")"
    launchctl bootout "gui/$CONSOLE_UID/com.school.classroomagent" 2>/dev/null || true
fi

rm -f "$AGENT_PLIST" "$DAEMON_PLIST" "/Library/Application Support/ClassroomAgent/watchdog.sh"
echo "==> Unloaded and removed LaunchAgent and root Watchdog."
