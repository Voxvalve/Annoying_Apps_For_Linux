# Cricut Design Space

[← Back to the main page](../README.md)

Unofficial, not affiliated with or endorsed by Cricut, Inc. Design Space is downloaded directly from Cricut's own servers on your computer. Using it means agreeing to Cricut's Terms of Use.

**What has been tested:** setup, opening Design Space and signing in work on Nobara/Fedora with KDE Plasma (Wayland) and an NVIDIA laptop. Connecting a Cricut Maker 4 over USB is still being tested.

## Set it up

Open **Annoying Apps for Linux** and choose **Install Cricut Design Space (guided setup)**. It takes 5 to 10 minutes.

| Step | What you see |
|---|---|
| Welcome | A short explanation, a password field and a **Start** button. The password is needed once, for the system parts Wine needs and a USB setting for Cricut machines. |
| One progress window | It stays open until everything is done, ticks off each step, and shows the time spent and the latest activity. **Show details** shows the live log in the same window. |
| Done | Design Space opens by itself and appears in your app menu and on your desktop. |

The steps in the progress window: installing the parts Cricut needs, downloading Wine (the Windows compatibility layer, about 100 MB), preparing it, downloading Design Space straight from Cricut, checking the download, installing it silently and adding it to your app menu.

No restart is needed: the USB setting works right away.

## Everyday use

- Open **Cricut Design Space** from the app menu or the desktop.
- **Signing in:** the first time, your web browser opens so you can sign in. If the browser asks to open the link with **Cricut Design Space** (or "xdg-open"), allow it, and tick "always" if offered.
- **Updates:** once a day, opening Design Space checks for a new version and offers to install it. Annoying Apps for Linux also updates itself quietly from this repository's releases.
- **Annoying Apps for Linux → Cricut Design Space** has:
  - Check for updates
  - Sign-in not working? Paste the link
  - Window not showing? Restart Design Space
  - Cricut not connecting over USB? ([more](#connecting-the-cutter))
  - Graphics ([more](#graphics))
  - Repair (reinstall)
  - Save a help report to the Desktop
  - Uninstall

## Graphics

Design Space is built on Chromium (Electron). On Windows it draws with the graphics card through Direct3D 11 and DirectComposition. Wine doesn't fully support DirectComposition yet, so with the standard settings Design Space can run with no visible window.

That's why it starts in **Safe mode**: no graphics card, always works. The other modes use the graphics card while avoiding DirectComposition:

| Mode | What it does |
|---|---|
| Safe mode (default) | Software drawing (`--disable-gpu`, with SwiftShader for WebGL) |
| Graphics card through Vulkan | ANGLE's Vulkan backend (`--use-angle=vulkan`) |
| Graphics card for drawing only | Graphics card for drawing, simple window output (`--disable-gpu-compositing`) |
| Graphics card through OpenGL | Native OpenGL (`--use-gl=desktop`) |
| Graphics card through Direct3D | Direct3D 11 without DirectComposition (`--disable-direct-composition`) |
| Built-in graphics through Direct3D | Same, on the built-in GPU of laptops that also have NVIDIA (only shown there, and only with the system's Wine, see below) |
| Standard Windows settings | No changes |

**Annoying Apps for Linux → Cricut Design Space → Graphics → Test the graphics card options for me** opens Design Space in each mode and asks whether it looks right. If the window looks fine but the log shows that Chromium gave up on the graphics card, the test says so and moves on. The first mode that really works is kept. Nothing working is fine too: Safe mode stays.

Direct3D goes through Wine's own wined3d here, not DXVK.

## If the automatic download fails

The tool normally downloads Design Space by itself. If that ever fails, it opens this page and Cricut's website so you can download the installer by hand, then asks you to pick the file.

Cricut's website shows Linux users the Mac download, so the browser has to pretend to be Windows:

**Brave / Chrome / Chromium / Edge**
1. Open <https://design.cricut.com/>.
2. Press **F12** to open Developer Tools.
3. Click the **⋮** menu in Developer Tools → **More tools** → **Network conditions**.
4. Under **User agent**, untick **Use browser default** and choose **Microsoft Edge (Chromium) — Windows**.
5. Keep Developer Tools open and reload the page (**F5**).
6. Search for your machine (e.g. *Cricut Maker 4*), tick **I agree to Cricut Terms of Use and Privacy Policy** and click **Download** under *Download Design Space for Windows*.
7. Back in the tool's window, click OK and choose the downloaded `.exe` file (usually in *Downloads*).

**Firefox**
Install a user-agent switcher add-on, set it to a Windows browser, reload <https://design.cricut.com/>, then follow steps 6–7.

## Connecting the cutter

Use the **USB cable**. Bluetooth doesn't work under Wine yet.

1. Switch on the Cricut and plug it in, then open Design Space. (If Design Space is already open when you plug it in, the tool offers to restart it: Design Space only looks for machines when it starts. Save your project first.)
2. The first time, the tool asks for your password once for a USB setting (see below). No restart is needed.
3. In Design Space, connect the machine as usual (**Connect using USB**). If it says *USB Connection Failed*, click **Retry**.

If Design Space still can't find the machine:

- Open **Annoying Apps for Linux → Cricut Design Space → Cricut not connecting over USB?** It checks that the Cricut is found on the cable, sets up the USB permission if needed, and restarts (or opens) Design Space.
- Try the cable that came with the Cricut (some cables only charge) and another USB port.
- If it hangs on *Connecting*, switch the Cricut off and on, then connect again.
- Still stuck: **Save a help report to the Desktop** and send it to whoever helps you. Its *Cricut ports*, *Wine registry: ports* and *Design Space's helpers* sections show where it stops.

What the tool does to make this work:

| Piece | Why |
|---|---|
| A udev rule, `/etc/udev/rules.d/70-cricut-linux-manager.rules` (the one-time password) | Gives whoever is logged in access to the Cricut's serial port (`/dev/ttyACM0`) without a group or restart, keeps ModemManager from probing it, and puts the port in raw mode whenever the machine appears: Linux opens serial ports in terminal mode, which garbles Design Space's binary protocol. It only matches Cricut's USB vendor ID (`20d3`). |
| Registry entries in the Wine prefix | Design Space doesn't scan COM ports: it asks Windows for a USB device with Cricut's vendor ID and reads its `PortName`. The tool maps COM3 to the Cricut (Wine's `HKLM\Software\Wine\Ports`) and adds the entries Windows has for it (`Enum\USB\VID_20D3&PID_…\<serial>`, the USB-device and COM-port interfaces), and keeps them current while Design Space runs. |
| Three fixed Wine parts | Design Space hands the connection to a helper program (`CricutDevice.exe`), which sets up Bluetooth discovery first. Under stock Wine that fails (two gaps in `propsys` and `windows.devices.enumeration`), the helper quits and USB never connects. See [Wine](#wine). |

## Wine

Design Space runs on its **own copy of Wine**: [Wine Staging](https://wine-staging.com) 11.21, a portable build from [Kron4ek/Wine-Builds](https://github.com/Kron4ek/Wine-Builds), downloaded once (about 100 MB; 800 MB unpacked) and checked against a pinned SHA-256. Every computer runs the same, known version, and a Wine update from your distribution can't break Design Space. The Wine package from your distribution stays installed: it brings the libraries this copy uses.

Next to it go three **fixed Wine parts**, built from the same Wine version with [`patches/cricut/wine-design-space-helpers.patch`](../patches/cricut/wine-design-space-helpers.patch) and shipped inside the AppImage:

- `propsys`: knows five more device property names that Design Space's helper asks for.
- `windows.devices.enumeration`: keeps the handlers for a device watcher's *Updated* and *Removed* events (they returned "not implemented").
- `gdiplus`: Print Then Cut pages no longer print black around the design.

They're placed in the Wine prefix and used only by Design Space's helper programs (`resources/plugins/*/*.exe`, through Wine's per-program DLL overrides); everything else uses Wine's own versions. The tool puts them back after Design Space updates itself.

To run Design Space on the system's Wine instead (for testing): `AAL_SYSTEM_WINE=1 ~/.local/share/annoying-apps-for-linux/Annoying-Apps-For-Linux.AppImage cricut launch`. USB then only works if that Wine has the same fixes.

## Known issues

- **Full-screen makes the window disappear.** Maximise the window instead.
- **Design Space doesn't appear:** click its icon again; if it's running invisibly you get **Restart it** and **Graphics settings** options.
- Extra Design Space flags for testing: `CRICUT_EXTRA_ARGS="--flag" ~/.local/share/annoying-apps-for-linux/Annoying-Apps-For-Linux.AppImage cricut launch`
- USB connection and cutting under Wine have been shown to work on an Explore Air 2 and a Maker 3 (see Credits); the Maker 4 is being tested. Reports from other machines are very welcome.
- **Print Then Cut** works from a **Blank Canvas** project. Other project types (cards, iron-on, …) can say *operation not supported*: Cricut decides per project type, on Windows too.

## How it works

- **Design Space updates:** reads Cricut's Windows update feed at `https://software.cricut.com/prod/win32-x64/latest.json` (`latestVersion`, `latestInstallFile`), downloads the installer from the same folder, checks it against `latestUpdateFileHash` (SHA-512) and installs it with the NSIS silent switch `/S`. The installed version is read from the Wine registry.
- **Menu entries:** Wine's own menu builder runs only during the first install (that's how the app's icon is extracted); its entries are replaced by ours. It's switched off for updates and when Design Space runs, so it can't overwrite our desktop shortcut or `cricut://` handler.
- **Sign-in:** a `.desktop` file registers the `x-scheme-handler/cricut` MIME type, so the browser hands the `cricut://?code=…` link to the running app. The code is never written to the log.
- **Wine changes:** when the Wine used for the prefix changes (a new pinned version), the tool updates the prefix itself first (`wineboot -u` with Mono and Gecko switched off, so Wine doesn't ask to install them), then puts the fixed Wine parts back. A sign-in link that arrives while Design Space still runs on the previous Wine is handed over with that Wine.

## Uninstall

**Annoying Apps for Linux → Cricut Design Space → Uninstall** removes everything in your home folder. The USB rule stays; remove it with `sudo rm /etc/udev/rules.d/70-cricut-linux-manager.rules` if you like. (Its name comes from this tool's predecessor. It hasn't changed since, so nobody has to type their password again.)

