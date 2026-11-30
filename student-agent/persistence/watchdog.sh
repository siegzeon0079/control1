#!/usr/bin/env bash
# Root-owned LaunchDaemon watchdog (/Library/Application Support/ClassroomAgent/watchdog.sh)
# Checks every 5 seconds that ClassroomAgent is loaded and running in the active GUI session.

set -u

AGENT_LABEL="com.school.classroomagent"
AGENT_PLIST="/Library/LaunchAgents/com.school.classroomagent.plist"
AGENT_BIN="/Applications/ClassroomAgent.app/Contents/MacOS/ClassroomAgent"
LOG_FILE="/var/log/classroom-watchdog.log"

log_msg() {
    local msg="$1"
    printf "%s [watchdog] %s\n" "$(date '+%Y-%m-%d %H:%M:%S')" "$msg" >> "$LOG_FILE"
    /usr/bin/logger -t classroom-watchdog "$msg"
}

while true; do
    if [[ ! -x "$AGENT_BIN" ]] || [[ ! -f "$AGENT_PLIST" ]]; then
        sleep 5
        continue
    fi

    # Enforce root:wheel 644 on the LaunchAgent plist
    /usr/sbin/chown root:wheel "$AGENT_PLIST" 2>/dev/null || true
    /bin/chmod 644 "$AGENT_PLIST" 2>/dev/null || true

    CONSOLE_USER="$(/usr/bin/stat -f%Su /dev/console 2>/dev/null || echo "")"
    if [[ -z "$CONSOLE_USER" || "$CONSOLE_USER" == "root" || "$CONSOLE_USER" == "loginwindow" || "$CONSOLE_USER" == "_windowserver" ]]; then
        sleep 5
        continue
    fi

    CONSOLE_UID="$(/usr/bin/id -u "$CONSOLE_USER" 2>/dev/null || echo "")"
    if [[ -z "$CONSOLE_UID" ]]; then
        sleep 5
        continue
    fi

    DOMAIN_TARGET="gui/${CONSOLE_UID}"
    SERVICE_TARGET="${DOMAIN_TARGET}/${AGENT_LABEL}"

    if ! /bin/launchctl print "$SERVICE_TARGET" >/dev/null 2>&1; then
        log_msg "Agent unloaded for $CONSOLE_USER (uid=$CONSOLE_UID); re-bootstrapping..."
        /bin/launchctl enable "$SERVICE_TARGET" 2>/dev/null || true
        /bin/launchctl bootstrap "$DOMAIN_TARGET" "$AGENT_PLIST" 2>/dev/null || true
        /bin/launchctl kickstart -k "$SERVICE_TARGET" 2>/dev/null || true
    elif ! /usr/bin/pgrep -u "$CONSOLE_UID" -x "ClassroomAgent" >/dev/null 2>&1; then
        log_msg "Agent process missing for $CONSOLE_USER (uid=$CONSOLE_UID); kickstarting..."
        /bin/launchctl kickstart -k "$SERVICE_TARGET" 2>/dev/null || true
    fi

    sleep 5
done
