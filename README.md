# Vesper

**English** · [Русский](README.ru.md)

Vesper is a desktop session built on Hyprland and Quickshell. It includes a top bar, a dock, search for apps, files and open windows, window previews in Alt+Tab, a Control Center, and desktop settings. Vesper starts with a plain background. No wallpapers are bundled; you can choose your own in Settings.

## Choose an installation method

| Your setup | Use |
| --- | --- |
| A fresh Arch Linux x86-64 install without an existing Vesper setup | The manual installer below |
| A machine with an existing desktop or custom configuration | The personalized Dot setup below |

### 1. Manual installation on Arch Linux

Start with an up-to-date Arch Linux x86-64 system that already boots, a regular user account, and `sudo` access if you need to install packages. The script does not format disks, reconfigure the bootloader, or overwrite existing files. Run it as your regular user.

Download the source from GitHub or clone it:

```bash
git clone https://github.com/Accuracy6722/Vesper-DE.git
cd Vesper-DE
```

Preview the changes first. If the required packages are already installed and there are no conflicts, run the installer:

```bash
./install.sh --dry-run
./install.sh
```

If packages are missing, review the command printed by the dry run. To install them as part of a **full Arch system upgrade**, run:

```bash
./install.sh --system-upgrade
```

The installer does not enable services. Wi-Fi controls require a working NetworkManager setup, and Bluetooth controls require BlueZ. Do not start a second network manager if one is already in use.

To start Vesper, log in to a text console (TTY) and run:

```bash
~/.local/bin/vesper-session
```

**Optional: SDDM.** Add `--sddm` at install time: `./install.sh --sddm`, or `./install.sh --system-upgrade --sddm` if you also need packages. On a system already using SDDM, select **Vesper** on the login screen. The installer adds a separate session and installs an optional theme. It does not enable SDDM, switch the current theme, or change the default session.

**Uninstall:**

```bash
./install.sh --uninstall --dry-run
./install.sh --uninstall
```

Uninstallation removes only unchanged files managed by the installer. Your settings, files you modified, and system packages are left in place.

### 2. Personalized setup with Dot

This method does **not** run `install.sh`. Connect the target computer to your Dot and send this request:

> Set up [Vesper](https://github.com/Accuracy6722/Vesper-DE) on my connected computer, not in the cloud. Follow `docs/install-with-dot.md` and do not run the manual installer. Start with a read-only check of the system, Hyprland, Quickshell, Qt and the current login setup. Preserve my desktop and default login session. Show me the installation and rollback plan before changing anything, then test Vesper in a separate session.

See the [detailed Dot guide in Russian](docs/install-with-dot.md). Debian, Fedora and other distributions are not automatically supported. Check package availability and version compatibility for each machine.

## Shortcuts and settings

- **Vesper icon, upper left** → Vesper Settings.
- **Alt + Tab / Alt + Shift + Tab**: switch windows, including windows on other workspaces.
- **SUPER + Space**: search. **SUPER + Enter**: terminal. **SUPER + Q**: close the current window.
- **SUPER + /**: shortcut help. **SUPER + L**: lock the session.

You can change supported shortcuts in Vesper Settings.

## Tested configuration and compatibility

The manual installer was tested on a clean Arch Linux x86-64 QEMU virtual machine using official Arch packages. The test covered installation, reboot, a TTY launch, password login through SDDM, app search, Settings, the terminal, the clipboard, and uninstallation. It did not validate physical Wi-Fi, Bluetooth, or GPU behavior.

**Quickshell and Qt:** On December 20, 2026, Arch's Quickshell 0.3.2-1 was built against Qt 6.12.0, while Arch shipped Qt 6.12.1. No crashes were observed in the scenarios above, but [Quickshell upstream warns that a Qt version mismatch can cause crashes](https://github.com/quickshell-mirror/quickshell/blob/master/BUILD.md). For daily use, use a Quickshell build that matches your installed Qt version. Do not downgrade Qt alone. The installer does not replace the official Quickshell package with a local build.

See [Dependencies](DEPENDENCIES.md) for the package list.

## License

Vesper's original code is licensed under [GPL-3.0-or-later](LICENSE). See [Third-party notices](THIRD_PARTY_NOTICES.md) for the terms of included third-party material.
