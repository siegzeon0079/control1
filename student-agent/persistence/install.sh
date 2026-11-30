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

PSK=""
HOST=""
PORT=""
SEAT=""
DISCONNECT_UNLOCK=""
CONFIG_SRC=""
OPEN_SETTINGS=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --psk)               PSK="${2:-}"; shift 2 ;;
        --host)              HOST="${2:-}"; shift 2 ;;
        --port)              PORT="${2:-}"; shift 2 ;;
        --seat)              SEAT="${2:-}"; shift 2 ;;
        --disconnect-unlock) DISCONNECT_UNLOCK="${2:-}"; shift 2 ;;
        --app)               APP_SRC="${2:-}"; shift 2 ;;
        --config)            CONFIG_SRC="${2:-}"; shift 2 ;;
        --no-open-settings)  OPEN_SETTINGS=0; shift ;;
        -h|--help)
            cat <<'EOF'
Usage: sudo ./install.sh [options]
  --psk <KEY>                 Pre-Shared Key matching Teacher Console
  --host <IP>                 Teacher Console fallback IP/hostname
  --port <PORT>               Teacher Console port (default: 8000)
  --seat <LABEL>              Seat label (defaults to Mac ComputerName)
  --disconnect-unlock <SEC>   Auto-unlock grace seconds on disconnect (default: 20)
  --app <PATH>                Path to ClassroomAgent.app
  --config <PATH>             Path to pre-built config.json
  --no-open-settings          Do not open System Settings TCC panes
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

# Unload existing watchdog & agent before replacing app bundle
launchctl bootout system/com.school.classroomwatchdog 2>/dev/null || true
CONSOLE_USER="$(stat -f%Su /dev/console 2>/dev/null || echo "")"
CONSOLE_UID=""
if [[ -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" && "$CONSOLE_USER" != "loginwindow" && "$CONSOLE_USER" != "_windowserver" ]]; then
    CONSOLE_UID="$(id -u "$CONSOLE_USER" 2>/dev/null || echo "")"
    if [[ -n "$CONSOLE_UID" ]]; then
        launchctl bootout "gui/$CONSOLE_UID/com.school.classroomagent" 2>/dev/null || true
    fi
fi

if [[ -d "$APP_SRC" ]]; then
    echo "==> Installing ClassroomAgent.app to /Applications..."
    rm -rf "$APP_DST"
    ditto "$APP_SRC" "$APP_DST"
fi

if [[ ! -x "$APP_DST/Contents/MacOS/ClassroomAgent" ]]; then
    echo "Error: $APP_DST not found. Build ClassroomAgent.app first with build_app.sh or pass --app." >&2
    exit 1
fi

xattr -dr com.apple.quarantine "$APP_DST" 2>/dev/null || true

mkdir -p "$SUPPORT_DIR"

DEFAULT_SEAT="$(scutil --get ComputerName 2>/dev/null || hostname -s 2>/dev/null || echo "Mac-01")"

if [[ -n "$CONFIG_SRC" ]]; then
    if [[ ! -f "$CONFIG_SRC" ]]; then
        echo "Error: Config file not found: $CONFIG_SRC" >&2
        exit 1
    fi
    cp "$CONFIG_SRC" "$SUPPORT_DIR/config.json"
    echo "==> Installed config from $CONFIG_SRC"
elif [[ ! -f "$SUPPORT_DIR/config.json" || -n "$PSK" || -n "$HOST" || -n "$PORT" || -n "$SEAT" || -n "$DISCONNECT_UNLOCK" ]]; then
    BASE_CFG="$SUPPORT_DIR/config.json"
    if [[ ! -f "$BASE_CFG" ]]; then
        BASE_CFG="$SCRIPT_DIR/../config.example.json"
    fi
    CFG_SRC="$BASE_CFG" \
    CFG_DST="$SUPPORT_DIR/config.json" \
    CFG_PSK="$PSK" \
    CFG_HOST="$HOST" \
    CFG_PORT="$PORT" \
    CFG_SEAT="$SEAT" \
    CFG_DEFAULT_SEAT="$DEFAULT_SEAT" \
    CFG_DISCONNECT="$DISCONNECT_UNLOCK" \
    /usr/bin/osascript -l JavaScript <<'JXA'
ObjC.import("Foundation");
const env = $.NSProcessInfo.processInfo.environment;
const getEnv = (k) => {
    const v = env.objectForKey(k);
    return v ? ObjC.unwrap(v) : "";
};
const src = getEnv("CFG_SRC");
const dst = getEnv("CFG_DST");
let cfg = {};
const raw = $.NSString.stringWithContentsOfFileEncodingError(src, $.NSUTF8StringEncoding, null);
if (raw && !raw.isNil()) {
    try { cfg = JSON.parse(ObjC.unwrap(raw)); } catch (e) {}
}
const psk = getEnv("CFG_PSK");
const host = getEnv("CFG_HOST");
const port = getEnv("CFG_PORT");
const seat = getEnv("CFG_SEAT");
const defSeat = getEnv("CFG_DEFAULT_SEAT");
const disc = getEnv("CFG_DISCONNECT");

if (psk) cfg.psk = psk;
if (host) cfg.fallback_host = host;
if (port) cfg.fallback_port = parseInt(port, 10);
if (seat) {
    cfg.seat_label = seat;
} else if (!cfg.seat_label || cfg.seat_label === "Mac-01") {
    cfg.seat_label = defSeat;
}
if (disc) cfg.disconnect_unlock_seconds = parseFloat(disc);

const out = JSON.stringify(cfg, null, 2) + "\n";
$(out).writeToFileAtomicallyEncodingError(dst, true, $.NSUTF8StringEncoding, null);
JXA
    echo "==> Wrote $SUPPORT_DIR/config.json (seat_label=$(grep -o '"seat_label": *"[^"]*"' "$SUPPORT_DIR/config.json" | head -n1))"
fi

cp "$SCRIPT_DIR/watchdog.sh" "$SUPPORT_DIR/watchdog.sh"
cp "$SCRIPT_DIR/com.school.classroomagent.plist" "$AGENT_PLIST"
cp "$SCRIPT_DIR/com.school.classroomwatchdog.plist" "$DAEMON_PLIST"

chown -R root:wheel "$APP_DST" "$SUPPORT_DIR" "$AGENT_PLIST" "$DAEMON_PLIST"
chmod 755 "$SUPPORT_DIR" "$SUPPORT_DIR/watchdog.sh"
chmod 644 "$SUPPORT_DIR/config.json" "$AGENT_PLIST" "$DAEMON_PLIST"

# Load root watchdog LaunchDaemon
launchctl enable system/com.school.classroomwatchdog
launchctl bootstrap system "$DAEMON_PLIST"

# Load LaunchAgent for currently logged-in GUI user (if any)
if [[ -n "$CONSOLE_UID" ]]; then
    launchctl enable "gui/$CONSOLE_UID/com.school.classroomagent"
    launchctl bootstrap "gui/$CONSOLE_UID" "$AGENT_PLIST"
    echo "==> Bootstrapped ClassroomAgent for GUI user: $CONSOLE_USER (uid=$CONSOLE_UID)"
fi

if [[ "$OPEN_SETTINGS" -eq 1 && -n "$CONSOLE_UID" ]]; then
    echo "==> Opening System Settings (Screen Recording & Accessibility)..."
    sudo -u "$CONSOLE_USER" open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture" 2>/dev/null || true
    sudo -u "$CONSOLE_USER" open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
fi

echo "==> Installation complete."
