#!/usr/bin/env bash
set -euo pipefail

src=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
repo="$tmp/release copy"
mkdir -p "$repo/payload"/{config/vesper/hypr,config/quickshell/vesper,bin,sddm/vesper} "$tmp/mock"
cp -- "$src/install.sh" "$repo/"
cp -r -- "$src/packaging" "$repo/"
printf '%s\n' '-- mock compositor config' > "$repo/payload/config/vesper/hypr/hyprland.lua"
printf '%s\n' '// mock shell' > "$repo/payload/config/quickshell/vesper/shell.qml"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$repo/payload/bin/vesper-start"
printf '%s\n' 'mock theme' > "$repo/payload/sddm/vesper/Main.qml"

export TEST_LOG="$tmp/actions" SCRIPT="$repo/install.sh" TEST_ROOT="$tmp/system" TEST_OS="$tmp/os-release"
export HOME="$tmp/home with spaces"
export PATH="$tmp/mock:$PATH"
mkdir -p -- "$HOME"
unset XDG_CONFIG_HOME XDG_STATE_HOME
printf '%s\n' 'ID=arch' > "$TEST_OS"

cat > "$tmp/mock/pacman" <<'MOCK'
#!/bin/bash
case $1 in
    -Q)
        if [[ ${MISSING:-} == "$2" ]]; then exit 1; fi
        case $2 in hyprland) printf 'hyprland %s\n' "${HYPR_VERSION:-0.57.2-5}";;
                   quickshell) printf '%s\n' 'quickshell 0.3.2-1';;
                   *) printf '%s 1.0\n' "$2";; esac ;;
    -Syu)
        [[ $2 == --needed ]] || exit 99
        printf '%s\n' 'full upgrade' >> "$TEST_LOG" ;;
    *) exit 98 ;;
esac
MOCK
cat > "$tmp/mock/vercmp" <<'MOCK'
#!/bin/bash
if [[ $1 == "$2" ]]; then echo 0;
elif [[ $(printf '%s\n' "$1" "$2" | sort -V | head -1) == "$1" ]]; then echo -1;
else echo 1; fi
MOCK
cat > "$tmp/mock/sudo" <<'MOCK'
#!/bin/bash
printf 'sudo %s\n' "$*" >> "$TEST_LOG"
case $1 in
    pacman) exec "$@" ;;
    /usr/bin/mkdir|/usr/bin/mktemp|/usr/bin/install|/usr/bin/ln|/usr/bin/rm)
        [[ ${!#} == "$TEST_ROOT/"* ]] || exit 97
        exec "$@" ;;
    *) exit 96 ;;
esac
MOCK
cat > "$tmp/mock/start-hyprland" <<'MOCK'
#!/bin/bash
printf '[%s]\n' "$@" >> "$TEST_LOG"
MOCK
cat > "$tmp/mock/quickshell" <<'MOCK'
#!/bin/bash
exit 0
MOCK
cat > "$tmp/mock/ln" <<'MOCK'
#!/bin/bash
if [[ ${FAIL_LINK:-} == yes && ${!#} == */.local/bin/vesper-start ]]; then exit 1; fi
exec /usr/bin/ln "$@"
MOCK
chmod +x -- "$tmp/mock/"*

run() {
    bash -c 'source "$SCRIPT"; OS_RELEASE=$TEST_OS; SYSTEM_ROOT=$TEST_ROOT; main "$@"' installer "$@"
}
must_fail() {
    if run "$@" > "$tmp/result" 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi
}
pass() { printf 'ok - %s\n' "$1"; }

run --dry-run --system-upgrade --sddm > "$tmp/result"
grep -q 'Would install:' "$tmp/result"
[[ ! -e $TEST_LOG && ! -e $HOME/.config && ! -e $TEST_ROOT ]]
pass 'dry-run has no side effects even with root-required options'

printf '%s\n' 'ID=fedora' > "$TEST_OS"
must_fail --dry-run
grep -q 'only supports Arch' "$tmp/result"
printf '%s\n' 'ID="arch"' > "$TEST_OS"
pass 'rejects non-Arch systems'

mkdir -p "$HOME/.local/bin"
printf 'mine\n' > "$HOME/.local/bin/vesper-session"
must_fail
grep -q 'Destination already exists' "$tmp/result"
[[ $(< "$HOME/.local/bin/vesper-session") == mine ]]
rm -- "$HOME/.local/bin/vesper-session"
mkdir -p "$tmp/unsafe"
ln -s -- "$tmp/unsafe" "$HOME/.config"
must_fail
grep -q 'Unsafe parent directory' "$tmp/result"
rm -- "$HOME/.config"
ln -s -- "$tmp/unsafe" "$repo/payload/config/untrusted"
must_fail
grep -q 'Symlinks and special files' "$tmp/result"
rm -- "$repo/payload/config/untrusted"
pass 'rejects existing files, unsafe directories and payload symlinks'

MISSING=hyprland must_fail
grep -q 'Missing dependencies' "$tmp/result"
HYPR_VERSION=0.56.0 must_fail
grep -q 'is too old' "$tmp/result"
[[ ! -e $TEST_LOG && ! -e $HOME/.config ]]
pass 'no automatic system changes when dependencies are absent or old'

FAIL_LINK=yes must_fail
grep -q 'attempting managed rollback' "$tmp/result"
[[ ! -e $HOME/.config/vesper/hypr/hyprland.lua && ! -e $HOME/.local/state/vesper-installer ]]
pass 'mid-install failure reverses only managed files'

mkdir -m 0755 -- "$TEST_ROOT"
mkdir -p -- "$TEST_ROOT/usr/local"
chmod 0711 -- "$TEST_ROOT/usr/local"
run --system-upgrade --sddm
[[ -x $HOME/.local/bin/vesper-session && -f $HOME/.config/quickshell/vesper/shell.qml ]]
[[ -f $TEST_ROOT/usr/share/wayland-sessions/vesper.desktop &&
   -x $TEST_ROOT/usr/local/bin/vesper-sddm-session &&
   -f $TEST_ROOT/usr/share/sddm/themes/vesper/Main.qml ]]
[[ $(stat -c %a -- "$TEST_ROOT/usr/share/sddm/themes/vesper") == 755 &&
   $(stat -c %a -- "$TEST_ROOT/usr/local") == 711 ]]
grep -q '^full upgrade$' "$TEST_LOG"
grep -q '^sudo pacman -Syu --needed ' "$TEST_LOG"
env -u DISPLAY -u WAYLAND_DISPLAY "$HOME/.local/bin/vesper-session"
grep -Fxq -- "[$HOME/.config/vesper/hypr/hyprland.lua]" "$TEST_LOG"
pass 'installs a separate mock SDDM session and passes config containing spaces intact'

run --uninstall --dry-run > "$tmp/result"
grep -q 'Would remove:' "$tmp/result"
[[ -x $HOME/.local/bin/vesper-session ]]
printf 'custom\n' >> "$HOME/.config/vesper/hypr/hyprland.lua"
must_fail --uninstall
grep -q 'Keeping changed path:' "$tmp/result"
[[ -f $HOME/.config/vesper/hypr/hyprland.lua && ! -e $HOME/.local/bin/vesper-session &&
   ! -e $TEST_ROOT/usr/share/wayland-sessions/vesper.desktop ]]
mv -- "$HOME/.config/vesper/hypr/hyprland.lua" "$tmp/recovered"
run --uninstall
[[ ! -e $HOME/.local/state/vesper-installer ]]
pass 'uninstall removes unchanged files and preserves modified data for recovery'

export XDG_CONFIG_HOME="$HOME/custom config" XDG_STATE_HOME="$HOME/custom state"
run
[[ -f $XDG_CONFIG_HOME/quickshell/vesper/shell.qml && ! -e $TEST_ROOT/usr/share/wayland-sessions/vesper.desktop ]]
env -u DISPLAY -u WAYLAND_DISPLAY "$HOME/.local/bin/vesper-session"
grep -Fxq -- "[$XDG_CONFIG_HOME/vesper/hypr/hyprland.lua]" "$TEST_LOG"
run --uninstall
pass 'custom user XDG roots work without SDDM'
