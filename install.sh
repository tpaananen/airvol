#!/usr/bin/env bash
# Builds, tests and installs airvol as a per-user LaunchAgent. Safe to re-run.
set -euo pipefail

readonly LABEL="com.airvol.agent"
readonly DOMAIN="com.airvol"
readonly ROOT="$(cd "$(dirname "$0")" && pwd)"
readonly NATIVE="$ROOT/native"
readonly INSTALL_DIR="$HOME/Library/Application Support/airvol"
readonly BINARY="$INSTALL_DIR/airvol"
readonly PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
readonly GUI="gui/$(id -u)"
readonly CLT_DEV="/Library/Developer/CommandLineTools/Library/Developer"

usage() {
    cat <<EOF
Usage: ./install.sh [options]

  (no options)     build, run tests, install and start airvol
  --volume N       set the target volume (0-100) before installing
  --skip-tests     do not run the test suite
  --status         show agent state and the current output device
  --uninstall      stop and remove airvol (settings are kept)
  --purge          with --uninstall: also delete settings
  -h, --help       show this help
EOF
}

die() { echo "error: $*" >&2; exit 1; }
info() { echo "==> $*"; }

require_tools() {
    [[ "$(uname -s)" == "Darwin" ]] || die "airvol runs on macOS only"
    command -v swift >/dev/null || die "Swift not found. Install the Command Line Tools: xcode-select --install"
}

BUILD_SYSTEM_FLAGS=""

# The default build system fails to start on some Command Line Tools-only setups;
# probe it once with a small build and fall back to the legacy one.
choose_build_system() {
    if ! (cd "$NATIVE" && swift build --target AirvolCore >/dev/null 2>&1); then
        BUILD_SYSTEM_FLAGS="--build-system native"
    fi
}

# Runs `swift <command>` in the package with the chosen build system.
swift_pkg() {
    # shellcheck disable=SC2086 # empty or two words, split on purpose
    (cd "$NATIVE" && swift "$@" $BUILD_SYSTEM_FLAGS)
}

# Swift Testing ships outside the default search paths when only Command Line Tools are installed.
test_flags() {
    if [[ "$(xcode-select -p 2>/dev/null)" == "/Library/Developer/CommandLineTools" ]]; then
        echo "-Xswiftc -F -Xswiftc $CLT_DEV/Frameworks -Xlinker -F -Xlinker $CLT_DEV/Frameworks" \
             "-Xlinker -rpath -Xlinker $CLT_DEV/Frameworks -Xlinker -rpath -Xlinker $CLT_DEV/usr/lib"
    fi
}

run_tests() {
    info "Running tests"
    # shellcheck disable=SC2046 # flags are intentionally split into words
    swift_pkg test $(test_flags)
}

build() {
    info "Building release binary"
    swift_pkg build -c release
}

built_binary() {
    echo "$NATIVE/.build/release/airvol"
}

set_volume() {
    local volume="$1"
    [[ "$volume" =~ ^[0-9]+$ ]] && ((volume <= 100)) || die "--volume must be an integer 0-100"
    info "Setting target volume to $volume"
    defaults write "$DOMAIN" targetVolume -int "$volume"
}

warn_hammerspoon() {
    if pgrep -xq Hammerspoon && grep -qs '\[airpods\]' "$HOME/.hammerspoon/init.lua"; then
        echo "warning: Hammerspoon is running the airvol Lua script. Remove it from ~/.hammerspoon/init.lua" >&2
        echo "         and reload Hammerspoon, otherwise both will adjust the volume at the same time." >&2
    fi
}

install_files() {
    info "Installing to $INSTALL_DIR"
    mkdir -p "$INSTALL_DIR" "$(dirname "$PLIST")"
    cp "$(built_binary)" "$BINARY"
    codesign --force --sign - "$BINARY" 2>/dev/null # ad-hoc signature keeps the binary identity stable
    sed "s|__BINARY__|$BINARY|" "$NATIVE/com.airvol.agent.plist.template" > "$PLIST"
}

stop_agent() {
    launchctl bootout "$GUI/$LABEL" 2>/dev/null || true
}

# bootstrap can fail briefly right after bootout while launchd cleans up, so retry.
start_agent() {
    info "Starting $LABEL"
    for _ in 1 2 3 4 5; do
        launchctl bootstrap "$GUI" "$PLIST" 2>/dev/null && return 0
        sleep 1
    done
    die "could not start the agent; try: launchctl bootstrap $GUI \"$PLIST\""
}

show_status() {
    if launchctl print "$GUI/$LABEL" >/dev/null 2>&1; then
        launchctl print "$GUI/$LABEL" | grep -E '^\s*(state|pid|last exit code) ='
    else
        echo "Agent $LABEL is not loaded"
    fi
    if [[ -x "$BINARY" ]]; then "$BINARY" --status; fi
}

uninstall() {
    local purge="$1"
    info "Removing airvol"
    stop_agent
    rm -f "$PLIST" "$BINARY"
    rmdir "$INSTALL_DIR" 2>/dev/null || true
    if [[ "$purge" == "yes" ]]; then
        defaults delete "$DOMAIN" 2>/dev/null || true
        info "Settings deleted"
    fi
    info "Done"
}

install() {
    local skip_tests="$1"
    require_tools
    warn_hammerspoon
    choose_build_system
    if [[ "$skip_tests" != "yes" ]]; then run_tests; fi
    build
    stop_agent
    install_files
    start_agent
    info "Installed. Follow the log with:"
    echo "  /usr/bin/log stream --style compact --predicate 'subsystem == \"$DOMAIN\"'"
}

main() {
    local action="install" skip_tests="no" purge="no" volume=""
    while (($#)); do
        case "$1" in
            --volume) [[ $# -ge 2 ]] || die "--volume needs a value"; volume="$2"; shift ;;
            --skip-tests) skip_tests="yes" ;;
            --status) action="status" ;;
            --uninstall) action="uninstall" ;;
            --purge) purge="yes" ;;
            -h | --help) usage; exit 0 ;;
            *) usage >&2; exit 64 ;;
        esac
        shift
    done

    case "$action" in
        status) show_status ;;
        uninstall) uninstall "$purge" ;;
        install)
            if [[ -n "$volume" ]]; then set_volume "$volume"; fi
            install "$skip_tests"
            ;;
    esac
}

main "$@"
