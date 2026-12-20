#!/usr/bin/env bash
# Manual base-system installer. Run as the owner of the Arch Linux desktop.
set -euo pipefail
umask 077

OS_RELEASE=/etc/os-release
SYSTEM_ROOT=
BASE_PACKAGES=(
    hyprland hyprlock quickshell qt6-base qt6-declarative qt6-svg qt6-wayland
    xdg-desktop-portal-hyprland xdg-desktop-portal-gtk xdg-utils xdg-user-dirs
    networkmanager bluez bluez-utils libnm python-gobject
    pipewire pipewire-pulse wireplumber upower
    kitty dolphin adwaita-icon-theme ttf-ibm-plex ttf-jetbrains-mono noto-fonts-emoji
    polkit-kde-agent brightnessctl wl-clipboard grim libnotify playerctl ffmpeg librsvg
)

die() { printf 'Vesper: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }
usage() {
    cat <<'HELP'
Usage: ./install.sh [--dry-run] [--system-upgrade] [--sddm]
       ./install.sh --uninstall [--dry-run]

This installer targets a clean, current Arch Linux system, not an existing
desktop configuration. Run as your normal desktop user.
For installation adapted to an existing system, see docs/install-with-dot.md.

Default: require all packages to be installed already. No system upgrade.
Make sure Arch is fully up to date before using the default mode.
--system-upgrade  Allow sudo pacman -Syu --needed for the listed packages.
                  This is a full Arch system update, not a partial upgrade.
--sddm            Add a separate Vesper session and install its theme if bundled.
                  Does not activate the theme, enable SDDM or change your boot.
--dry-run         Print the plan and conflicts; never write files or run sudo.
--uninstall       Remove only unchanged files installed by this script.
                  It does not remove packages, user settings or empty directories.
HELP
}
valid_relative() {
    [[ $1 =~ ^[a-zA-Z0-9._+/@-]+$ && $1 != /* && /$1/ != */../* && /$1/ != */./* && $1 != *//* ]]
}
valid_local_root() {
    [[ $1 == "$HOME/"* && $1 != */../* && $1 != */.. && $1 != */./* && $1 != */. && $1 != *//* &&
       $1 != *$'\n'* && $1 != *$'\r'* && $1 != */ ]]
}
assert_parents() {
    local d=${1%/*}
    while [[ -n $d ]]; do
        [[ ! -L $d && ( ! -e $d || -d $d ) ]] || die "Unsafe parent directory: $d"
        d=${d%/*}
    done
}
arch_only() {
    [[ -r $OS_RELEASE ]] || die "Cannot determine OS from $OS_RELEASE."
    local id
    id=$(awk -F= '$1 == "ID" {gsub(/^["\047]|["\047]$/, "", $2); print $2; exit}' "$OS_RELEASE")
    [[ $id == arch ]] || die "Manual installation only supports Arch Linux (ID=arch)."
}
add() {
    local kind=$1 rel=$2 src=$3 mode=$4 dest
    valid_relative "$rel" || die "Invalid payload path: $rel"
    [[ -f $src && ! -L $src ]] || die "Not a regular source file: $src"
    dest=$(destination "$kind" "$rel") || die "Unsupported destination: $kind/$rel"
    assert_parents "$dest"
    local prior
    for prior in "${targets[@]}"; do
        [[ $dest != "$prior" && $dest != "$prior/"* && $prior != "$dest/"* ]] ||
            die "Duplicate or overlapping destination: $dest"
    done
    [[ $dest != "$state" && $dest != "$state/"* && $state != "$dest/"* ]] ||
        die "Destination overlaps installer state: $dest"
    [[ ! -e $dest && ! -L $dest ]] || die "Destination already exists: $dest"
    sources+=("$src"); targets+=("$dest"); kinds+=("$kind"); modes+=("$mode"); relatives+=("$rel")
}
destination() {
    case $1 in
        config) printf '%s\n' "$config/$2" ;;
        bin) printf '%s\n' "$bin/$2" ;;
        system)
            case $2 in
                usr/local/bin/vesper-sddm-session|usr/share/wayland-sessions/vesper.desktop|usr/share/sddm/themes/vesper/*)
                    printf '%s\n' "$SYSTEM_ROOT/$2" ;;
                *) return 1 ;;
            esac ;;
        *) return 1 ;;
    esac
}
add_tree() {
    local kind=$1 dir=$2 prefix=${3:-} f mode
    [[ -d $dir && ! -L $dir ]] || die "Invalid payload directory: $dir"
    [[ -z $(find "$dir" ! -type d ! -type f -print -quit) ]] ||
        die "Symlinks and special files are not allowed in $dir."
    while IFS= read -r -d '' f; do
        mode=644
        if [[ $kind == bin || -x $f ]]; then mode=755; fi
        add "$kind" "$prefix${f#"$dir"/}" "$f" "$mode"
    done < <(find "$dir" -type f -print0 | sort -z)
    : # A directory can be empty.
}
check_versions() {
    local pkg required info current rule
    for rule in 'hyprland 0.57.0' 'quickshell 0.3.2'; do
        read -r pkg required <<< "$rule"
        info=$(pacman -Q "$pkg") || die "Missing $pkg."
        current=${info#* }
        [[ $(vercmp "$current" "$required") != -1 ]] ||
            die "$pkg $current is too old; need at least $required."
    done
    command -v start-hyprland >/dev/null || die "Missing start-hyprland."
    command -v quickshell >/dev/null || die "Missing quickshell."
}
ensure_system_directory() {
    local dir=$1 parent
    [[ $dir == /* && ! -L $dir ]] || die "Unsafe system directory: $dir"
    if [[ -d $dir ]]; then
        [[ -x $dir ]] || die "System directory is not traversable: $dir"
        return
    fi
    [[ ! -e $dir ]] || die "Unsafe system directory: $dir"
    parent=${dir%/*}
    ensure_system_directory "${parent:-/}"
    # A restrictive installer umask must not make new greeter directories private.
    # mkdir without -p never changes the permissions of an existing directory.
    sudo /usr/bin/mkdir -m 0755 -- "$dir"
}
install_files() {
    local i dest pending
    for i in "${!sources[@]}"; do
        dest=${targets[i]}
        assert_parents "$dest"
        [[ ! -e $dest && ! -L $dest ]] || die "Destination appeared during installation: $dest"
        if [[ ${kinds[i]} == system ]]; then
            ensure_system_directory "${dest%/*}"
            pending=$(sudo /usr/bin/mktemp -- "${dest%/*}/.vesper-install.XXXXXXXX")
            # Publish atomically and leave an existing destination intact.
            if ! sudo /usr/bin/install -m "${modes[i]}" -- "$state/files/${kinds[i]}/${relatives[i]}" "$pending" ||
               ! sudo /usr/bin/ln -T -- "$pending" "$dest"; then
                sudo /usr/bin/rm -f -- "$pending"
                die "Could not install: $dest"
            fi
            sudo /usr/bin/rm -- "$pending"
        else
            mkdir -p -- "${dest%/*}"
            pending=$(mktemp --tmpdir="${dest%/*}" .vesper-install.XXXXXXXX)
            # Publish atomically without overwriting an existing file.
            if ! install -m "${modes[i]}" -- "$state/files/${kinds[i]}/${relatives[i]}" "$pending" ||
               ! ln -T -- "$pending" "$dest"; then
                rm -f -- "$pending"
                die "Could not install: $dest"
            fi
            rm -- "$pending"
        fi
    done
}
snapshot() {
    local i out
    mkdir -p -- "${state%/*}"
    mkdir -- "$state" || die "An install record already exists: $state"
    printf '%s\n' "$config" > "$state/config-root"
    : > "$state/pending"
    for i in "${!sources[@]}"; do
        out=$state/files/${kinds[i]}/${relatives[i]}
        mkdir -p -- "${out%/*}"
        install -m "${modes[i]}" -- "${sources[i]}" "$out"
    done
    mv -- "$state/pending" "$state/ready"
}
uninstall_files() {
    [[ -d $state && ! -L $state && -f $state/config-root && ! -L $state/config-root ]] ||
        die "No managed Vesper installation at $state."
    [[ $(< "$state/config-root") == "$config" ]] ||
        die "Use the same XDG_CONFIG_HOME as when Vesper was installed."
    local kind dir f rel dest retained=0
    if [[ -f $state/ready && ! -L $state/ready ]]; then
        for kind in system bin config; do
            dir="$state/files/$kind"
            [[ -d $dir ]] || continue
            assert_parents "$dir/foo"
            [[ -z $(find "$dir" ! -type d ! -type f -print -quit) ]] ||
                die "Unsafe install record: $dir"
            while IFS= read -r -d '' f; do
                rel=${f#"$dir"/}
                valid_relative "$rel" || die "Invalid install record: $rel"
                dest=$(destination "$kind" "$rel") || die "Invalid install record: $rel"
                assert_parents "$dest"
                if [[ ! -e $dest && ! -L $dest ]]; then continue; fi
                if [[ ! -f $dest || -L $dest ]] || ! cmp -s -- "$f" "$dest" ||
                   [[ $(stat -c %a -- "$dest") != "$(stat -c %a -- "$f")" ]]; then
                    say "Keeping changed path: $dest"
                    retained=1
                elif ((dry)); then
                    say "Would remove: $dest"
                elif [[ $kind == system ]]; then
                    sudo /usr/bin/rm -- "$dest" || return 1
                else
                    rm -- "$dest" || return 1
                fi
            done < <(find "$dir" -type f -print0 | sort -z)
        done
    fi
    if ((retained)); then
        say "Install record retained. Back up or move changed files aside and repeat --uninstall."
        return 2
    fi
    if ((!dry)); then rm -rf -- "$state"; fi
    say "$( ((dry)) && printf 'Dry run complete.' || printf 'Managed Vesper files removed. Packages and user settings left untouched.' )"
}
on_exit() {
    local rc=$?
    if ((rc != 0)); then
        printf 'Vesper: installation interrupted; attempting managed rollback.\n' >&2
        if ! (uninstall_files); then
            printf 'Vesper: rollback incomplete; retry ./install.sh --uninstall.\n' >&2
        fi
    fi
}
main() {
    local dry=0 sddm=0 upgrade=0 uninstall=0 source_dir
    local config="${XDG_CONFIG_HOME:-$HOME/.config}" bin="$HOME/.local/bin"
    local state="${XDG_STATE_HOME:-$HOME/.local/state}/vesper-installer"
    local -a packages=("${BASE_PACKAGES[@]}") sources=() targets=() kinds=() modes=() relatives=()
    while (($#)); do
        case $1 in
            --dry-run) dry=1 ;;
            --sddm) sddm=1 ;;
            --system-upgrade) upgrade=1 ;;
            --uninstall) uninstall=1 ;;
            -h|--help) usage; return ;;
            *) die "Unknown option: $1 (see --help)." ;;
        esac
        shift
    done
    ((EUID != 0)) || die "Run as your normal desktop user, not as root."
    arch_only
    [[ $HOME == /* && $HOME != / ]] || die "HOME must be an absolute user directory."
    valid_local_root "$config" && valid_local_root "$state" ||
        die "Use absolute XDG_CONFIG_HOME and XDG_STATE_HOME paths beneath HOME."
    assert_parents "$state/foo"
    if ((uninstall)); then
        ((!sddm && !upgrade)) || die "--uninstall does not accept --sddm or --system-upgrade."
        uninstall_files
        return
    fi
    [[ ! -e $state && ! -L $state ]] || die "A Vesper install record exists; see --uninstall."
    source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
    [[ -f $source_dir/payload/config/vesper/hypr/hyprland.lua &&
       -f $source_dir/payload/config/quickshell/vesper/shell.qml &&
       -f $source_dir/payload/bin/vesper-start ]] || die "Incomplete Vesper release payload."
    add_tree config "$source_dir/payload/config"
    add_tree bin "$source_dir/payload/bin"
    add bin vesper-session "$source_dir/packaging/vesper-session" 755
    if ((sddm)); then
        # Supported for the default home config path; custom XDG environment is
        # often not available to the greeter before the session starts.
        [[ $config == "$HOME/.config" ]] || die "--sddm requires the default ~/.config location."
        packages+=(sddm qt6-multimedia)
        add system usr/local/bin/vesper-sddm-session "$source_dir/packaging/vesper-sddm-session" 755
        add system usr/share/wayland-sessions/vesper.desktop "$source_dir/packaging/vesper.desktop" 644
        if [[ -d $source_dir/payload/sddm/vesper ]]; then
            add_tree system "$source_dir/payload/sddm/vesper" usr/share/sddm/themes/vesper/
        fi
    fi
    local -a missing=()
    local pkg
    for pkg in "${packages[@]}"; do pacman -Q "$pkg" >/dev/null 2>&1 || missing+=("$pkg"); done
    if ((upgrade)) || ((${#missing[@]})); then
        printf 'Full update and package installation command: sudo pacman -Syu --needed'
        printf ' %q' "${packages[@]}"; printf '\n'
    fi
    if ((dry)); then
        if ((${#missing[@]})); then say "Missing packages: ${missing[*]}"; fi
        printf 'Would install: %s\n' "${targets[@]}"
        say "No files changed."
        return
    fi
    if ((upgrade)); then
        sudo pacman -Syu --needed "${packages[@]}"
    elif ((${#missing[@]})); then
        die "Missing dependencies: ${missing[*]}. Install them as part of a full Arch upgrade above, or rerun with --system-upgrade."
    fi
    check_versions
    snapshot
    trap on_exit EXIT
    install_files
    trap - EXIT
    say "Vesper installed. At a TTY, run: ~/.local/bin/vesper-session"
    if ((sddm)); then say "If SDDM is already active, choose Vesper at login. The theme is not activated automatically."; fi
    say "Enable NetworkManager/Bluetooth yourself if desired; the installer does not change services."
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
