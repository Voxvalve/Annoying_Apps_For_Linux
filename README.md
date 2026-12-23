# Annoying Apps for Linux

<img src="assets/icon.png" width="112" align="right" alt="">

Some Windows programs don't want to run on Linux. This gets them running anyway, with [Wine](https://www.winehq.org) and simple windows instead of a terminal.

- **Cricut Design Space**: guided setup, sign-in, updates and a fix for USB cutting machines
- **Autodesk Fusion**: guided setup, sign-in and the graphics card doing the 3D work
- **Any other Windows program**: pick its `.exe`, `.msi` or `.zip` and install it

Every program gets its **own separate Windows environment** (a Wine prefix), entries in your app menu, its own settings, and an uninstall that removes all of it again.

Made for **Nobara**, **Fedora** and **CachyOS**. Other Fedora- and Arch-based distros may work.

> This is an unofficial community project, not affiliated with or endorsed by Cricut, Autodesk or Microsoft. It contains none of their software: programs are downloaded from their makers to your computer, and their terms apply.

## Install

1. Download **`Annoying-Apps-For-Linux-x86_64.AppImage`** from the [latest release](../../releases/latest).
2. Allow it to run: right-click it → **Properties** → **Permissions** → tick **Is executable** (KDE) or **Allow executing file as program** (GNOME).
3. Double-click it and choose what you want to install.

The first time, it asks for your password once to install a few system packages. Afterwards you find **Annoying Apps for Linux** in your app menu, and it keeps itself up to date.

**Coming from Cricut Linux Manager or Windows App Manager?** Close your programs and open this one. It moves them over, sign-ins and settings included. Nothing is downloaded or installed again.

## The programs

| Program | Guide |
|---|---|
| Cricut Design Space | [docs/cricut.md](docs/cricut.md): graphics, connecting the cutter, when the download fails |
| Autodesk Fusion | [docs/fusion.md](docs/fusion.md): sign-in problems, graphics, what the setup does |

### Any other Windows program

Choose **Install a Windows program…** and pick the file. You can also right-click an installer in the file manager and open it with Annoying Apps for Linux. Follow the installer's own steps; the program then appears in your app menu. Portable programs (no installer) work too.

Open **Annoying Apps for Linux** again and choose a program for its page:

| Choice | What it does |
|---|---|
| Graphics… | Direct3D through Vulkan (DXVK) or Wine's own; which graphics card (laptops with NVIDIA) |
| Menu entries… | Choose which of its programs are in your app menu |
| Install something else into it… | An update, plug-in or add-on, in the same Windows environment |
| Add Windows parts… | Visual C++, .NET, fonts and other Microsoft files a program may ask for |
| Force it to stop | Ends everything in its environment |
| Save a help report | A text file on the Desktop with system details and logs (sign-in codes removed) |
| Uninstall | Removes the program and its whole environment. Files in your own Documents, Downloads and other folders stay |

### What won't work

Not every Windows program runs in Wine. Common ones that don't: programs with kernel drivers (some anti-cheat, VPN, antivirus and dongle software), Microsoft Store packages (`.msix`, `.appx`), and some copy protection. [WineHQ's AppDB](https://appdb.winehq.org) lists experiences with many programs.

A separate Windows environment is **not a security sandbox**. Like on Windows, a program can open your files. Only install programs you trust.

## Something isn't working

**More… → Save a help report to the Desktop** writes a text file with system details and logs. Sign-in codes, tokens and e-mail addresses are removed, but your user name and hardware details can be in it, so look through it before you post it publicly, for example in an [issue](../../issues).

## Where things live

| Path | What |
|---|---|
| `~/.local/share/annoying-apps-for-linux/apps/NAME/` | One program: `prefix/` (its C: drive), settings, icons, log |
| `~/.local/share/annoying-apps-for-linux/cricut/` | Cricut Design Space, with its own Wine |
| `~/.local/share/annoying-apps-for-linux/wine/` | Wine for all other programs |
| `~/.local/share/applications/` | Menu entries: `annoying-apps-for-linux`, `cricut-design-space`, `wam-*` |
| `/etc/udev/rules.d/70-cricut-linux-manager.rules` | USB access for Cricut machines (only with Design Space) |

**More… → Remove Annoying Apps for Linux** removes everything in your home folder, including the programs installed with it. System packages and the USB rule stay.

---

## For maintainers

```
annoying-apps.sh        start here: settings, the main menu, commands
lib/core.sh             shared: dialogs, progress window, downloads, password, self-update
lib/windows.sh          any Windows program: install, own prefix, menu entries, settings, uninstall
lib/fusion.sh           the guided setup for Autodesk Fusion
lib/cricut.sh           Cricut Design Space (runs as its own process, on its own Wine version)
lib/move-in.sh          takes over from Cricut Linux Manager and Windows App Manager
winfiles.py             reads Windows files: names, icons, shortcuts, registry, processes
patches/, tools/        changes to Wine, and a small OpenGL check
build-wine-parts.sh     builds the patched Wine files for Fusion and other programs
build-wine-dlls.sh      builds the patched Wine files for Design Space's helper programs
build-appimage.sh       builds dist/Annoying-Apps-For-Linux-x86_64.AppImage + .sha256
tests/                  cricut/suite.sh (stand-ins only), windows/suite.sh (real Wine, small test installers)
```

Run it straight from a checkout with `./annoying-apps.sh`. Fusion and Design Space's USB fix need the patched Wine files: build them once with the two `build-wine-*.sh` scripts.

**Two Wine versions.** Design Space runs on Wine Staging 11.21 and everything else on Wine 12.0-rc2, because each was tested with its own. That's why `lib/cricut.sh` is a separate process: it has its own versions of some functions in `lib/windows.sh`.

**Pinned downloads.** Wine ([Kron4ek/Wine-Builds](https://github.com/Kron4ek/Wine-Builds)), Wine Mono, DXVK and winetricks are pinned with SHA-256 checksums. Design Space is checked against the SHA-512 in Cricut's update feed. Fusion and WebView2 change with every release, so they're only fetched over HTTPS from Autodesk and Microsoft and checked to be Windows programs. A program keeps the Wine version it was installed with.

**Releasing.** Raise `TOOL_VERSION` in `annoying-apps.sh` and push to `main`. GitHub Actions tests, builds and publishes the release; installed copies pick it up within a day. They only accept a file that matches the published SHA-256, and never an older version. Self-update needs this repository to be public.

**Building locally**

```bash
sudo dnf install squashfs-tools mingw32-gcc mingw64-gcc flex bison gcc make git
#   (Arch: squashfs-tools mingw-w64-gcc flex bison base-devel git)
#   build-wine-parts.sh also needs X11, FreeType, OpenGL and Vulkan development files:
#   see .github/workflows/release.yml
./build-wine-dlls.sh && ./build-wine-parts.sh && ./build-appimage.sh
```

**Privileges.** Only two things run as root: installing packages, and writing the USB rule (with the serial-port group as a fallback). The password is checked with `sudo`, passed on stdin, and never written to disk or a log. Without `sudo` rights, the system's own prompt (`pkexec`) is used.

**Windows that stay visible.** Each job uses one progress window from start to finish. On KDE Plasma (Wayland), windows opened by a background program aren't allowed to take focus, so the tool asks KWin through its scripting interface to bring its windows forward.

## Credits

- **Fusion:** the setup and the window driver patch come from [F360-linux](https://github.com/gennro/F360-linux) (MIT; the patch is LGPL-2.1-or-later). Further findings are from [fusion-on-wine](https://github.com/nvalis/fusion-on-wine), [fusion360-linux-tutorial](https://github.com/elisaul77/fusion360-linux-tutorial), [fusion360-linux-fix](https://github.com/JLTelectronics/fusion360-linux-fix), and the [designgears](https://github.com/designgears/Autodesk-Fusion-360-for-Linux) and [cryinkfly](https://codeberg.org/cryinkfly/Autodesk-Fusion-360-on-Linux) installers. Hiding Wine was found by [Fusion360_on_linux](https://github.com/BrentCarroll/Fusion360_on_linux); the patch is from [Wine Staging](https://gitlab.winehq.org/wine/wine-staging).
- **Cricut:** the gaps in Wine that stop Design Space's machine helper, the registry entries it looks for, and the need for raw serial mode were found by [Cricut-Design-Space-Linux-Fix](https://github.com/Visner-org/Cricut-Design-Space-Linux-Fix), which first got USB cutting working under Wine.
- [Wine](https://www.winehq.org) (LGPL-2.1-or-later), [Kron4ek/Wine-Builds](https://github.com/Kron4ek/Wine-Builds), [DXVK](https://github.com/doitsujin/dxvk), [Winetricks](https://github.com/Winetricks/winetricks), [AppImage](https://appimage.org). The patched Wine files in the AppImage are built from Wine's source with the patches in `patches/`; the `README.txt` files next to them say how.
