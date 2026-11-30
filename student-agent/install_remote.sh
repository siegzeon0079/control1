#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Error: This installer must be run on macOS." >&2
    exit 1
fi

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Error: Run as root (curl ... | sudo bash -s -- --psk YOUR_PSK --host TEACHER_IP)." >&2
    exit 1
fi

REPO="siegzeon0079/control1"
TAG="latest"
PSK=""
HOST=""
PORT=""
SEAT=""
DISCONNECT_UNLOCK=""
OPEN_SETTINGS=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --psk)               PSK="${2:-}"; shift 2 ;;
        --host)              HOST="${2:-}"; shift 2 ;;
        --port)              PORT="${2:-}"; shift 2 ;;
        --seat)              SEAT="${2:-}"; shift 2 ;;
        --disconnect-unlock) DISCONNECT_UNLOCK="${2:-}"; shift 2 ;;
        --repo)              REPO="${2:-}"; shift 2 ;;
        --tag)               TAG="${2:-}"; shift 2 ;;
        --no-open-settings)  OPEN_SETTINGS=0; shift ;;
        -h|--help)
            cat <<'EOF'
Usage:
  curl -fsSL https://raw.githubusercontent.com/siegzeon0079/control1/main/student-agent/install_remote.sh | \
    sudo bash -s -- --psk "YOUR_PSK" --host "192.168.1.10"

Options:
  --psk <KEY>                 Pre-Shared Key matching Teacher Console (required on fresh install)
  --host <IP>                 Teacher Console fallback IP/hostname
  --port <PORT>               Teacher Console port (default: 8000)
  --seat <LABEL>              Seat label (defaults to Mac ComputerName)
  --disconnect-unlock <SEC>   Auto-unlock grace seconds on disconnect (default: 20)
  --repo <owner/repo>         GitHub repository (default: siegzeon0079/control1)
  --tag <TAG>                 GitHub Release tag (default: latest)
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

EXISTING_CFG="/Library/Application Support/ClassroomAgent/config.json"
if [[ -z "$PSK" && ! -f "$EXISTING_CFG" ]]; then
    echo "Error: --psk is required on a fresh install." >&2
    exit 1
fi

if [[ "$TAG" == "latest" ]]; then
    PKG_URL="https://github.com/${REPO}/releases/latest/download/ClassroomAgent-macos-intel.pkg"
else
    PKG_URL="https://github.com/${REPO}/releases/download/${TAG}/ClassroomAgent-macos-intel.pkg"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

PKG_FILE="$TMP_DIR/ClassroomAgent-macos-intel.pkg"
echo "==> Downloading ClassroomAgent-macos-intel.pkg from ${REPO} (${TAG})..."
curl -fSL --retry 3 --retry-delay 2 "$PKG_URL" -o "$PKG_FILE"
xattr -dr com.apple.quarantine "$PKG_FILE" 2>/dev/null || true

DEFAULT_SEAT="$(scutil --get ComputerName 2>/dev/null || hostname -s 2>/dev/null || echo "Mac-01")"

CFG_SRC="$EXISTING_CFG" \
CFG_DST="$TMP_DIR/config.json" \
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
let cfg = {
    psk: "CHANGE_ME_PRE_SHARED_KEY",
    seat_label: getEnv("CFG_DEFAULT_SEAT"),
    fallback_host: "127.0.0.1",
    fallback_port: 8000,
    ws_path: "/ws/student",
    prefer_static_fallback: false,
    thumbnail_max_width: 480,
    thumbnail_max_height: 270,
    thumbnail_fps: 0.33,
    thumbnail_jpeg_quality: 0.40,
    inspect_max_width: 960,
    inspect_max_height: 540,
    inspect_fps: 2.0,
    inspect_jpeg_quality: 0.60,
    heartbeat_interval_seconds: 5.0,
    disconnect_unlock_seconds: 20.0,
    frame_diff_threshold: 2.5,
    keyframe_interval_seconds: 20.0,
    emergency_unlock_code: ""
};
const raw = $.NSString.stringWithContentsOfFileEncodingError(src, $.NSUTF8StringEncoding, null);
if (raw && !raw.isNil()) {
    try { cfg = Object.assign(cfg, JSON.parse(ObjC.unwrap(raw))); } catch (e) {}
}
const psk = getEnv("CFG_PSK");
const host = getEnv("CFG_HOST");
const port = getEnv("CFG_PORT");
const seat = getEnv("CFG_SEAT");
const disc = getEnv("CFG_DISCONNECT");

if (psk) cfg.psk = psk;
if (host) cfg.fallback_host = host;
if (port) cfg.fallback_port = parseInt(port, 10);
if (seat) cfg.seat_label = seat;
if (disc) cfg.disconnect_unlock_seconds = parseFloat(disc);

const out = JSON.stringify(cfg, null, 2) + "\n";
$(out).writeToFileAtomicallyEncodingError(dst, true, $.NSUTF8StringEncoding, null);
JXA

echo "==> Installing ClassroomAgent.pkg..."
installer -pkg "$PKG_FILE" -target /

CONSOLE_USER="$(stat -f%Su /dev/console 2>/dev/null || echo "")"
if [[ "$OPEN_SETTINGS" -eq 1 && -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" && "$CONSOLE_USER" != "loginwindow" && "$CONSOLE_USER" != "_windowserver" ]]; then
    echo "==> Opening System Settings (Screen Recording & Accessibility)..."
    sudo -u "$CONSOLE_USER" open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture" 2>/dev/null || true
    sudo -u "$CONSOLE_USER" open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
fi

echo "==> ClassroomAgent installed and running (seat: $DEFAULT_SEAT)."
echo "    Grant Screen Recording & Accessibility in System Settings if not using MDM PPPC."
