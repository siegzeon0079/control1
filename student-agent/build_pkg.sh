#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
APP_DIR="$BUILD_DIR/ClassroomAgent.app"
PKG_VERSION="1.1.0"
BAKED_CONFIG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --config)  BAKED_CONFIG="${2:-}"; shift 2 ;;
        --version) PKG_VERSION="${2:-1.1.0}"; shift 2 ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [[ ! -x "$APP_DIR/Contents/MacOS/ClassroomAgent" ]]; then
    echo "==> ClassroomAgent.app not found; building first..."
    "$SCRIPT_DIR/build_app.sh"
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

PKGROOT="$WORK_DIR/pkgroot"
SCRIPTS="$WORK_DIR/scripts"
mkdir -p \
    "$PKGROOT/Applications" \
    "$PKGROOT/Library/Application Support/ClassroomAgent" \
    "$PKGROOT/Library/LaunchAgents" \
    "$PKGROOT/Library/LaunchDaemons" \
    "$SCRIPTS"

ditto "$APP_DIR" "$PKGROOT/Applications/ClassroomAgent.app"
cp "$SCRIPT_DIR/persistence/watchdog.sh" "$PKGROOT/Library/Application Support/ClassroomAgent/watchdog.sh"
cp "$SCRIPT_DIR/config.example.json" "$PKGROOT/Library/Application Support/ClassroomAgent/config.example.json"
cp "$SCRIPT_DIR/persistence/com.school.classroomagent.plist" "$PKGROOT/Library/LaunchAgents/com.school.classroomagent.plist"
cp "$SCRIPT_DIR/persistence/com.school.classroomwatchdog.plist" "$PKGROOT/Library/LaunchDaemons/com.school.classroomwatchdog.plist"

if [[ -n "$BAKED_CONFIG" ]]; then
    if [[ ! -f "$BAKED_CONFIG" ]]; then
        echo "Error: Config file not found: $BAKED_CONFIG" >&2
        exit 1
    fi
    cp "$BAKED_CONFIG" "$PKGROOT/Library/Application Support/ClassroomAgent/config.json"
    chmod 644 "$PKGROOT/Library/Application Support/ClassroomAgent/config.json"
fi

chmod 755 "$PKGROOT/Library/Application Support/ClassroomAgent"
chmod 755 "$PKGROOT/Library/Application Support/ClassroomAgent/watchdog.sh"
chmod 644 \
    "$PKGROOT/Library/Application Support/ClassroomAgent/config.example.json" \
    "$PKGROOT/Library/LaunchAgents/com.school.classroomagent.plist" \
    "$PKGROOT/Library/LaunchDaemons/com.school.classroomwatchdog.plist"

cat > "$SCRIPTS/preinstall" <<'EOF'
#!/usr/bin/env bash
set -u
/bin/launchctl bootout system/com.school.classroomwatchdog 2>/dev/null || true
CONSOLE_USER="$(/usr/bin/stat -f%Su /dev/console 2>/dev/null || echo "")"
if [[ -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" && "$CONSOLE_USER" != "loginwindow" && "$CONSOLE_USER" != "_windowserver" ]]; then
    CONSOLE_UID="$(/usr/bin/id -u "$CONSOLE_USER" 2>/dev/null || echo "")"
    if [[ -n "$CONSOLE_UID" ]]; then
        /bin/launchctl bootout "gui/${CONSOLE_UID}/com.school.classroomagent" 2>/dev/null || true
    fi
fi
exit 0
EOF

cat > "$SCRIPTS/postinstall" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

PKG_PATH="${1:-}"
PKG_DIR=""
if [[ -n "$PKG_PATH" ]]; then
    PKG_DIR="$(dirname "$PKG_PATH")"
fi

APP_DST="/Applications/ClassroomAgent.app"
SUPPORT_DIR="/Library/Application Support/ClassroomAgent"
AGENT_PLIST="/Library/LaunchAgents/com.school.classroomagent.plist"
DAEMON_PLIST="/Library/LaunchDaemons/com.school.classroomwatchdog.plist"

/usr/bin/xattr -dr com.apple.quarantine "$APP_DST" 2>/dev/null || true

if [[ -n "$PKG_DIR" && -f "$PKG_DIR/config.json" ]]; then
    /bin/cp "$PKG_DIR/config.json" "$SUPPORT_DIR/config.json"
elif [[ ! -f "$SUPPORT_DIR/config.json" ]]; then
    DEFAULT_SEAT="$(/usr/sbin/scutil --get ComputerName 2>/dev/null || /bin/hostname -s 2>/dev/null || echo "Mac-01")"
    CFG_SRC="$SUPPORT_DIR/config.example.json" \
    CFG_DST="$SUPPORT_DIR/config.json" \
    CFG_DEFAULT_SEAT="$DEFAULT_SEAT" \
    /usr/bin/osascript -l JavaScript <<'JXA'
ObjC.import("Foundation");
const env = $.NSProcessInfo.processInfo.environment;
const getEnv = (k) => {
    const v = env.objectForKey(k);
    return v ? ObjC.unwrap(v) : "";
};
const src = getEnv("CFG_SRC");
const dst = getEnv("CFG_DST");
const defSeat = getEnv("CFG_DEFAULT_SEAT");
let cfg = {};
const raw = $.NSString.stringWithContentsOfFileEncodingError(src, $.NSUTF8StringEncoding, null);
if (raw && !raw.isNil()) {
    try { cfg = JSON.parse(ObjC.unwrap(raw)); } catch (e) {}
}
if (!cfg.seat_label || cfg.seat_label === "Mac-01") {
    cfg.seat_label = defSeat;
}
const out = JSON.stringify(cfg, null, 2) + "\n";
$(out).writeToFileAtomicallyEncodingError(dst, true, $.NSUTF8StringEncoding, null);
JXA
fi

/usr/sbin/chown -R root:wheel "$APP_DST" "$SUPPORT_DIR" "$AGENT_PLIST" "$DAEMON_PLIST"
/bin/chmod 755 "$SUPPORT_DIR" "$SUPPORT_DIR/watchdog.sh"
/bin/chmod 644 "$SUPPORT_DIR/config.json" "$AGENT_PLIST" "$DAEMON_PLIST"

/bin/launchctl enable system/com.school.classroomwatchdog
/bin/launchctl bootstrap system "$DAEMON_PLIST"

CONSOLE_USER="$(/usr/bin/stat -f%Su /dev/console 2>/dev/null || echo "")"
if [[ -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" && "$CONSOLE_USER" != "loginwindow" && "$CONSOLE_USER" != "_windowserver" ]]; then
    CONSOLE_UID="$(/usr/bin/id -u "$CONSOLE_USER" 2>/dev/null || echo "")"
    if [[ -n "$CONSOLE_UID" ]]; then
        /bin/launchctl enable "gui/${CONSOLE_UID}/com.school.classroomagent"
        /bin/launchctl bootstrap "gui/${CONSOLE_UID}" "$AGENT_PLIST"
        if [[ -z "${COMMAND_LINE_INSTALL:-}" ]]; then
            /usr/bin/sudo -u "$CONSOLE_USER" /usr/bin/open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture" 2>/dev/null || true
            /usr/bin/sudo -u "$CONSOLE_USER" /usr/bin/open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
        fi
    fi
fi

exit 0
EOF

chmod 755 "$SCRIPTS/preinstall" "$SCRIPTS/postinstall"

OUT_PKG="$BUILD_DIR/ClassroomAgent-macos-intel.pkg"
rm -f "$OUT_PKG"

PKG_ARGS=(
    --identifier "com.school.classroomagent.pkg"
    --version "$PKG_VERSION"
    --install-location "/"
    --root "$PKGROOT"
    --scripts "$SCRIPTS"
)

if [[ -n "${INSTALLER_SIGNING_IDENTITY:-}" ]]; then
    echo "==> Signing installer package with: $INSTALLER_SIGNING_IDENTITY"
    PKG_ARGS+=(--sign "$INSTALLER_SIGNING_IDENTITY")
fi

pkgbuild "${PKG_ARGS[@]}" "$OUT_PKG"
echo "==> Built installer package: $OUT_PKG"
