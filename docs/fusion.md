# Autodesk Fusion

[← Back to the main page](../README.md)

Unofficial, not affiliated with or endorsed by Autodesk. You need your own account and license.

**What has been tested:** installing, signing in and working with a model on the graphics card work on CachyOS with KDE Plasma (Wayland) and an AMD Radeon RX 9070 XT.

Choose **Install Autodesk Fusion (guided setup)**. You don't need to download anything first: it gets Fusion from Autodesk and the parts it needs from Microsoft. It takes 20 to 60 minutes and about 20 GB of free space. If it's interrupted, start it again and it continues.

**Signing in:** Fusion opens a page in your browser. Sign in there and, when the browser asks to open an `adskidmgr` link, allow it.

| Problem | Try |
|---|---|
| *Sign in Failure*, although the browser part worked | *Sign-in problems…* on Fusion's page: first a full restart, then forgetting the saved sign-in |
| *Unsupported OS* at every start | Hidden. If Fusion misbehaves: Graphics → *Don't hide Wine from Fusion* |
| Is my graphics card used? | Graphics → *Check that the graphics card is used*, while Fusion is open. It measures it with the kernel's own counters |
| Slow 3D view | Graphics → *3D view: try Direct3D 11*. If bodies stay invisible, switch back |
| Fusion hangs after signing in | Graphics → *Web pages: don't use the graphics card* |
| Doesn't start again after closing | *Force it to stop*, then open it |
| A panel became its own window | Close Fusion and delete `NULastDisplayedLayout.xml` in the *Neutron Platform/Options* folder (**Open its files**) |

What the setup does, and why:

| Piece | Why |
|---|---|
| Wine 12 | Older Wine crashes Fusion with DXVK soon after sign-in ([Wine bug 60893](https://bugs.winehq.org/show_bug.cgi?id=60893)) |
| DXVK | Fusion's data panel and home page stay blank without it |
| OpenGL 3D view | The most widely working setting for the 3D view |
| WebView2, Visual C++ 2022, .NET 4.5.2, MSXML, fonts, GDI+ and others | Sign-in window and features that use Microsoft's parts |
| A patched `ntdll.dll` (from Wine Staging) with Wine's version function hidden | Fusion recognizes Wine and shows *Unsupported OS*. Autodesk still doesn't support Fusion on Linux |
| A patched X11 window driver | Fusion's panels stay with Fusion instead of floating above every window |
| Chromium's sandbox off in Fusion's built-in web pages | It can't work in Wine |
| A new Windows "boot number" for each start | Fusion's sign-in keeps leftovers from earlier runs, which can cause "Unable to sign in" |

Autodesk doesn't support Fusion on Linux, and a Fusion update can break it.
