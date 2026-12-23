#!/usr/bin/env python3
"""Reads Windows files for Annoying Apps for Linux. Standard library only; runs nothing.

  winfiles.py info FILE                      what is this file? (key=value lines)
  winfiles.py programs PREFIX [SINCE]        installed programs, one per line, tab separated:
                                             name, exe (unix path), arguments, folder, icon source
  winfiles.py icon SOURCE OUT.png [INDEX]    best icon of an .exe/.dll/.ico as PNG
  winfiles.py schemes PREFIX                 link types (x://) its programs registered
  winfiles.py scheme-cmd PREFIX SCHEME URL   the command for a link, NUL separated
  winfiles.py split ARGUMENTS                splits a Windows argument string, NUL separated
  winfiles.py procs PREFIX [all]             programs running in a prefix: pid, name
  winfiles.py gpu PREFIX SECONDS             graphics card use of its programs, measured for some seconds:
                                             name, driver, card, busy %, video memory MB, processor %
  winfiles.py unzip FILE FOLDER              unpacks a .zip
  winfiles.py fusion-logs PREFIX             the telling lines of Fusion's own logs
  winfiles.py fusion-options PREFIX USER DRIVER   sets Autodesk Fusion's 3D view driver
"""
import mmap
import os
import re
import struct
import sys
import time
import zipfile
import zlib
from pathlib import Path


# --------------------------------------------------------------------- PE files
class PE:
    """Just enough of the Windows program format for resources and version info."""

    def __init__(self, data):
        self.d = data
        if data[:2] != b"MZ":
            raise ValueError("not a Windows program")
        pe = struct.unpack_from("<I", data, 60)[0]
        if data[pe:pe + 4] != b"PE\0\0":
            raise ValueError("not a Windows program")
        self.machine, nsec = struct.unpack_from("<HH", data, pe + 4)
        optsize = struct.unpack_from("<H", data, pe + 20)[0]
        opt = pe + 24
        magic = struct.unpack_from("<H", data, opt)[0]
        self.subsystem = struct.unpack_from("<H", data, opt + 68)[0]
        dirs = opt + (112 if magic == 0x20B else 96)
        self.resdir = struct.unpack_from("<I", data, dirs + 2 * 8)[0]
        self.clr = struct.unpack_from("<I", data, dirs + 14 * 8)[0]
        self.sections = []
        for i in range(nsec):
            o = opt + optsize + i * 40
            name = bytes(data[o:o + 8]).rstrip(b"\0")
            vsize, va, rsize, raw = struct.unpack_from("<IIII", data, o + 8)
            self.sections.append((name, va, max(vsize, rsize), raw, rsize))

    def off(self, rva):
        for _, va, size, raw, _ in self.sections:
            if va <= rva < va + size:
                return raw + rva - va
        raise ValueError("bad address")

    def _entries(self, base, rel):
        named, ids = struct.unpack_from("<HH", self.d, base + rel + 12)
        for i in range(min(named + ids, 4096)):
            yield struct.unpack_from("<II", self.d, base + rel + 16 + i * 8)

    def resources(self, rtype):
        """[(id, bytes)] of one resource type, in file order (first language only)."""
        out = []
        if not self.resdir:
            return out
        base = self.off(self.resdir)
        for tid, trel in self._entries(base, 0):
            if tid != rtype or not trel & 0x80000000:
                continue
            for rid, rrel in self._entries(base, trel & 0x7FFFFFFF):
                rel = rrel
                if rel & 0x80000000:
                    rel = next(iter(self._entries(base, rel & 0x7FFFFFFF)), (0, 0))[1]
                rva, size = struct.unpack_from("<II", self.d, base + rel)
                o = self.off(rva)
                out.append((rid, bytes(self.d[o:o + size])))
        return out

    def version_strings(self):
        """ProductName, CompanyName, ... from the version resource."""
        found = {}
        for _, blob in self.resources(16)[:1]:
            for key in ("ProductName", "FileDescription", "CompanyName", "ProductVersion", "OriginalFilename"):
                k = (key + "\0").encode("utf-16-le")
                p = blob.find(k)
                while p >= 6:
                    words = struct.unpack_from("<H", blob, p - 4)[0]      # value length in characters
                    v = (p + len(k) + 3) & ~3                              # values are 4-byte aligned
                    text = blob[v:v + words * 2].decode("utf-16-le", "replace").split("\0")[0].strip()
                    if text:
                        found[key] = text
                        break
                    p = blob.find(k, p + 2)
        return found


def open_map(path):
    with open(path, "rb") as f:
        return mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)


INSTALLER_MARKS = [
    (b"NullsoftInst", "NSIS"), (b"Inno Setup", "Inno Setup"), (b".wixburn", "WiX"),
    (b"InstallShield", "InstallShield"), (b"Squirrel", "Squirrel"), (b"Advanced Installer", "Advanced Installer"),
    (b"I\0n\0s\0t\0a\0l\0l\0S\0h\0i\0e\0l\0d", "InstallShield"), (b"Wise Installation", "Wise"),
    (b"I\0n\0n\0o\0 \0S\0e\0t\0u\0p", "Inno Setup"),
]


def clean_name(text):
    """'Foo Bar Setup 1.2.3 (x64).exe' -> 'Foo Bar'"""
    t = re.sub(r"\.(exe|msi|zip)$", "", text, flags=re.I)
    t = re.sub(r"[™®©]", "", t)
    if " " not in t.strip():
        t = re.sub(r"[_+]|(?<=[a-zA-Z])[-.](?=[a-zA-Z0-9])|(?<=\d)-", " ", t)
    t = re.sub(r"(?<=[a-z0-9])(Setup|Installer|Install)\b", r" \1", t)
    t = re.sub(r"\b(web|online|offline|full|user|system)?[ _-]?(set-?up|installer|installation|install|bootstrapper|downloader)\b", " ", t, flags=re.I)
    t = re.sub(r"\bwin(dows)?[-_ ]?(32|64|x64|x86)\b|(?<=\S)\s+(for )?win(dows)?\s*$", " ", t, flags=re.I)
    t = re.sub(r"\b(x64|x86|x86[-_]64|amd64|arm64|64[- ]?bit|32[- ]?bit|portable)\b", " ", t, flags=re.I)
    t = re.sub(r"\bv?\d+([._]\d+)+\w*\b", " ", t)
    t = re.sub(r"[()\[\]{}]", " ", t)
    t = re.sub(r"[\t\r\n|\\/<>\"&]", " ", t)
    return re.sub(r"\s+", " ", t).strip(" -_.,")[:60]


def cmd_info(path):
    name = os.path.basename(path)
    out = {"file": name, "kind": "unknown", "name": clean_name(name)}
    head = open(path, "rb").read(8)
    if head == bytes.fromhex("d0cf11e0a1b11ae1") and name.lower().endswith(".msi"):
        out.update(kind="msi", installer="MSI")
    elif head[:4] == b"PK\x03\x04":
        out["kind"] = "msix" if name.lower().endswith((".msix", ".appx", ".msixbundle", ".appxbundle")) else "zip"
    elif head[:2] == b"MZ":
        data = open_map(path)
        try:
            pe = PE(data)
        except (ValueError, struct.error, IndexError):
            return out
        out["kind"] = "exe"
        out["arch"] = {0x14C: "x86", 0x8664: "x64", 0xAA64: "arm64"}.get(pe.machine, "other")
        try:
            ver = pe.version_strings()
        except (ValueError, struct.error, IndexError):
            ver = {}
        product = clean_name(ver.get("ProductName", "")) or clean_name(ver.get("FileDescription", ""))
        if len(product) > 1 and product.lower() not in ("microsoft windows operating system", "7-zip sfx"):
            out["name"] = product
        out["company"] = ver.get("CompanyName", "")
        for mark, kind in INSTALLER_MARKS:
            if data.find(mark) != -1:
                out["installer"] = kind
                break
        else:
            hint = name + " " + ver.get("FileDescription", "") + " " + ver.get("OriginalFilename", "")
            if re.search(r"set-?up|instal|bootstrap|downloader", hint, re.I):
                out["installer"] = "other"
    hint = (name + " " + out.get("company", "") + " " + out["name"]).lower()
    if "fusion" in hint and ("autodesk" in hint or re.search(r"fusion( ?360)?[ _.%20-]*(client|admin|installer|install)", hint)):
        out["recipe"] = "fusion"
    elif re.search(r"cricut[ _.%20-]*design[ _.%20-]*space", hint):
        out["recipe"] = "cricut"
    if not out["name"]:
        out["name"] = os.path.splitext(name)[0][:60]
    return out


# ----------------------------------------------------------------------- icons
def png(width, height, rgba):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    rows = b"".join(b"\0" + rgba[y * width * 4:(y + 1) * width * 4] for y in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 6)) + chunk(b"IEND", b""))


def dib_to_png(dib):
    hsize, w, h, _, bpp = struct.unpack_from("<IiiHH", dib, 0)
    h //= 2                                                      # icon + its mask
    if not (0 < w <= 1024 and 0 < h <= 1024):
        raise ValueError("icon size")
    colors = struct.unpack_from("<I", dib, 32)[0] or (1 << bpp if bpp <= 8 else 0)
    pal = [dib[hsize + i * 4:hsize + i * 4 + 3] for i in range(colors if bpp <= 8 else 0)]
    pos = hsize + (colors * 4 if bpp <= 8 else 0)
    stride = (w * bpp + 31) // 32 * 4
    mask, mstride = pos + stride * h, (w + 31) // 32 * 4
    out, any_alpha = bytearray(w * h * 4), False
    for y in range(h):
        row, mrow, o = pos + (h - 1 - y) * stride, mask + (h - 1 - y) * mstride, y * w * 4
        for x in range(w):
            if bpp == 32:
                b, g, r, a = dib[row + x * 4:row + x * 4 + 4]
                any_alpha |= a > 0
            else:
                if bpp == 24:
                    b, g, r = dib[row + x * 3:row + x * 3 + 3]
                elif bpp in (1, 4, 8):
                    byte = dib[row + x * bpp // 8]
                    b, g, r = pal[(byte >> (8 - bpp - (x * bpp) % 8)) & ((1 << bpp) - 1)]
                else:
                    raise ValueError("icon depth")
                a = 0 if dib[mrow + x // 8] >> (7 - x % 8) & 1 else 255
            out[o + x * 4:o + x * 4 + 4] = bytes((r, g, b, a))
    if bpp == 32 and not any_alpha:
        out[3::4] = b"\xff" * (w * h)
    return png(w, h, bytes(out))


def best_icon(path, index=0):
    data = open_map(path)
    images = []                                                  # (width, depth, bytes)
    if data[:4] == b"\0\0\1\0":
        for i in range(struct.unpack_from("<H", data, 4)[0]):
            w, _, _, _, _, bpp, size, off = struct.unpack_from("<BBBBHHII", data, 6 + i * 16)
            images.append((w or 256, bpp, bytes(data[off:off + size])))
    else:
        pe = PE(data)
        groups, icons = pe.resources(14), dict(pe.resources(3))
        if not groups:
            raise ValueError("no icon")
        if index < 0:
            group = dict(groups).get(-index, groups[0][1])
        else:
            group = groups[index if index < len(groups) else 0][1]
        for i in range(struct.unpack_from("<H", group, 4)[0]):
            w, _, _, _, _, bpp, _, rid = struct.unpack_from("<BBBBHHIH", group, 6 + i * 14)
            if rid in icons:
                images.append((w or 256, bpp, icons[rid]))
    for _, _, blob in sorted(images, key=lambda i: (i[0], i[1]), reverse=True):
        try:
            return blob if blob[:8] == b"\x89PNG\r\n\x1a\n" else dib_to_png(blob)
        except (ValueError, struct.error, IndexError):
            continue
    raise ValueError("no usable icon")


# ------------------------------------------------------------------- shortcuts
def parse_lnk(path):
    """A .lnk's target, arguments, folder and icon (Windows paths)."""
    d = Path(path).read_bytes()
    if d[:4] != b"L\0\0\0":
        raise ValueError("not a shortcut")
    flags, pos, r = struct.unpack_from("<I", d, 20)[0], 76, {}
    r["index"] = struct.unpack_from("<i", d, 56)[0]
    if flags & 1:
        pos += 2 + struct.unpack_from("<H", d, pos)[0]
    if flags & 2:
        size, hsize, iflags, _, base, _, suffix = struct.unpack_from("<IIIIIII", d, pos)
        if iflags & 1:
            if hsize >= 0x24:
                ubase, usuffix = struct.unpack_from("<II", d, pos + 28)
                target = u16z(d, pos + ubase) + u16z(d, pos + usuffix)
            else:
                target = cz(d, pos + base) + cz(d, pos + suffix)
            r["target"] = target
        pos += size
    for bit, key in ((4, "name"), (8, "relative"), (16, "folder"), (32, "args"), (64, "icon")):
        if flags & bit:
            n = struct.unpack_from("<H", d, pos)[0]
            pos += 2
            wide = flags & 128
            raw = d[pos:pos + n * (2 if wide else 1)]
            pos += len(raw)
            r[key] = raw.decode("utf-16-le" if wide else "cp1252", "replace")
    while pos + 8 <= len(d):                                     # extra blocks
        size, sig = struct.unpack_from("<II", d, pos)
        if size < 8:
            break
        if sig in (0xA0000001, 0xA0000007):                      # paths with %Variables%
            text = u16z(d, pos + 8 + 260)
            if text:
                r.setdefault("target" if sig == 0xA0000001 else "icon", text)
        pos += size
    return r


def cz(d, o):
    return d[o:d.index(b"\0", o)].decode("cp1252", "replace")


def u16z(d, o):
    e = o
    while d[e:e + 2] not in (b"\0\0", b""):
        e += 2
    return d[o:e].decode("utf-16-le", "replace")


def unix_path(prefix, win, user_dir=None):
    """C:\\Foo\\bar.exe -> the real file in the prefix, whatever its upper/lower case. None if missing."""
    win = win.strip().strip('"')
    env = {"programfiles": r"C:\Program Files", "programfiles(x86)": r"C:\Program Files (x86)",
           "programw6432": r"C:\Program Files", "systemroot": r"C:\windows", "windir": r"C:\windows",
           "programdata": r"C:\ProgramData", "systemdrive": "C:", "allusersprofile": r"C:\ProgramData"}
    if user_dir:
        up = "C:\\users\\" + user_dir
        env.update({"userprofile": up, "appdata": up + r"\AppData\Roaming", "localappdata": up + r"\AppData\Local"})
    win = re.sub(r"%([^%]+)%", lambda m: env.get(m.group(1).lower(), m.group(0)), win)
    m = re.match(r"^([a-zA-Z]):[\\/]*(.*)$", win)
    if not m:
        return None
    cur = Path(prefix, "drive_c") if m.group(1).lower() == "c" else Path(prefix, "dosdevices", m.group(1).lower() + ":")
    for part in re.split(r"[\\/]+", m.group(2)):
        if not part or part == ".":
            continue
        nxt = cur / part
        if not nxt.exists():
            try:
                nxt = next(c for c in cur.iterdir() if c.name.lower() == part.lower())
            except (StopIteration, OSError):
                return None
        cur = nxt
    return cur if cur.exists() else None


NOT_A_PROGRAM = re.compile(r"\b(un-?install|deinstall|uninst|remove|repair|modify)|read ?me|\b(help|manual|documentation|website|web site|"
                           r"home ?page|on the web|release notes|changelog|what'?s new|licen[cs]e|support|report a)\b", re.I)
HELPER_EXE = re.compile(r"^(unins|uninst|setup|install|vc_?redist|vcredist|dotnet|dxsetup|crash|update|.*(crash|updat|uninstall|helper|elevat|report|"
                        r"service|install(er)?|squirrel|notification|proxy).*)", re.I)


def user_dirs(prefix):
    base = Path(prefix, "drive_c/users")
    return [p for p in base.iterdir() if p.is_dir() and p.name.lower() != "public"] if base.is_dir() else []


def programs(prefix, since=0.0):
    c, seen, out = Path(prefix, "drive_c"), set(), []
    places = [c / "ProgramData/Microsoft/Windows/Start Menu"]
    for u in user_dirs(prefix):
        places += [u / "AppData/Roaming/Microsoft/Windows/Start Menu", u / "Desktop"]
    places.append(c / "users/Public/Desktop")
    for place in places:
        if not place.is_dir():
            continue
        for lnk in sorted(place.rglob("*")):
            if lnk.suffix.lower() != ".lnk" or not lnk.is_file():
                continue
            try:
                s = parse_lnk(lnk)
            except (ValueError, struct.error, IndexError, OSError):
                continue
            user = next((u.name for u in user_dirs(prefix) if u in lnk.parents), None) or \
                next((u.name for u in user_dirs(prefix)), None)
            exe = unix_path(prefix, s.get("target", ""), user)
            if not exe or not exe.is_file() or exe.suffix.lower() not in (".exe", ".bat", ".cmd"):
                continue
            args = s.get("args", "").strip()
            if NOT_A_PROGRAM.search(lnk.stem) or re.match(r"unins", exe.name, re.I) or \
                    (exe.name.lower() in ("msiexec.exe", "rundll32.exe", "explorer.exe", "hh.exe", "winebrowser.exe")):
                continue
            key = (str(exe).lower(), args)
            if key in seen:
                continue
            seen.add(key)
            folder = unix_path(prefix, s.get("folder", ""), user) or exe.parent
            icon = s.get("icon", "")
            iconfile = unix_path(prefix, icon, user) if icon else None
            src = "%s,%d" % (iconfile, s["index"]) if iconfile and iconfile.is_file() else "%s,0" % exe
            out.append((lnk.stem, str(exe), args, str(folder), src))
    if out:
        return out
    # No shortcuts: programs that appeared in the usual places
    skip = {"common files", "internet explorer", "windows media player", "windows nt", "windows mail", "microsoft",
            "microsoft.net", "reference assemblies", "temp", "package cache", "edgeupdate", "winhttp", "windowspowershell"}
    roots = [c / "Program Files", c / "Program Files (x86)"] + \
            [u / "AppData/Local/Programs" for u in user_dirs(prefix)] + [u / "AppData/Local" for u in user_dirs(prefix)]
    roots += [p for p in c.iterdir() if p.is_dir() and p.name.lower() not in
              ("program files", "program files (x86)", "programdata", "users", "windows")] if c.is_dir() else []
    found = []
    for root in roots:
        if not root.is_dir():
            continue
        for base, dirs, files in os.walk(root):
            depth = len(Path(base).relative_to(root).parts)
            dirs[:] = [d for d in dirs if d.lower() not in skip] if depth == 0 else (dirs if depth < 5 else [])
            for f in files:
                p = Path(base, f)
                if f.lower().endswith(".exe") and not HELPER_EXE.match(p.stem) and str(p).lower() not in seen:
                    try:
                        st = p.stat()
                    except OSError:
                        continue
                    if st.st_ctime >= since:
                        seen.add(str(p).lower())
                        found.append((depth, -st.st_size, p))
    for _, _, p in sorted(found)[:12]:
        try:
            label = clean_name(PE(open_map(p)).version_strings().get("FileDescription", "")) or p.stem
        except (ValueError, struct.error, IndexError, OSError):
            label = p.stem
        out.append((label, str(p), "", str(p.parent), "%s,0" % p))
    return out


# -------------------------------------------------------------------- registry
def unescape(s):
    s = re.sub(r"\\x([0-9a-fA-F]{1,4})", lambda m: chr(int(m.group(1), 16)), s)
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "r": "\r", "t": "\t", "0": "\0"}.get(m.group(1), m.group(1)), s)


def classes(prefix):
    """{lower-case key below Classes: {value name: data}} from the machine and user registry files."""
    out = {}
    for name, start in (("system.reg", "software\\classes\\"), ("user.reg", "software\\classes\\")):
        try:
            lines = open(Path(prefix, name), encoding="utf-8", errors="replace")
        except OSError:
            continue
        key = None
        with lines:
            for line in lines:
                if line.startswith("["):
                    k = line[1:line.rfind("]")].replace("\\\\", "\\").lower()
                    key = k[len(start):] if k.startswith(start) else None
                    if key is not None and key.startswith("wow6432node\\"):
                        key = None
                    if key is not None:
                        out.setdefault(key, {})
                elif key is not None:
                    m = re.match(r'^(@|"((?:[^"\\]|\\.)*)")=(?:str\(\w+\):)?"((?:[^"\\]|\\.)*)"', line)
                    if m:
                        out[key]["@" if m.group(1) == "@" else unescape(m.group(2)).lower()] = unescape(m.group(3))
    return out


COMMON_SCHEMES = {"http", "https", "ftp", "mailto", "file", "res", "about", "news", "nntp", "snews", "telnet", "gopher", "mk",
                  "its", "ms-its", "ldap", "javascript", "vbscript", "data", "blob", "tel", "sms", "irc", "magnet",
                  "msi", "wineinstall", "microsoft-edge", "microsoft-edge-holographic", "read", "search", "search-ms"}


def schemes(prefix):
    reg, out = classes(prefix), []
    for key, values in reg.items():
        if "\\" in key or "url protocol" not in values or key in COMMON_SCHEMES or not re.fullmatch(r"[a-z][a-z0-9+.-]{1,60}", key):
            continue
        if reg.get(key + "\\shell\\open\\command", {}).get("@"):
            out.append(key)
    return sorted(out)


def split_args(text):
    """Windows' own rules for splitting a command line."""
    out, cur, quoted, started, i = [], "", False, False, 0
    while i < len(text):
        ch = text[i]
        if ch == "\\":
            n = 0
            while i < len(text) and text[i] == "\\":
                n, i = n + 1, i + 1
            if i < len(text) and text[i] == '"':
                cur += "\\" * (n // 2)
                if n % 2:
                    cur, i = cur + '"', i + 1
            else:
                cur += "\\" * n
            started = True
            continue
        if ch == '"':
            quoted, started = not quoted, True
        elif ch in " \t" and not quoted:
            if started:
                out.append(cur)
            cur, started = "", False
        else:
            cur, started = cur + ch, True
        i += 1
    if started:
        out.append(cur)
    return out


def scheme_command(prefix, scheme, url):
    cmd = classes(prefix).get(scheme.lower() + "\\shell\\open\\command", {}).get("@", "")
    m = re.match(r'^\s*(?:"([^"]+)"|(.*?\.exe)(?=\s|$))\s*(.*)$', cmd, re.I)
    if not m:
        raise ValueError("no command")
    user = next((u.name for u in user_dirs(prefix)), None)
    exe = unix_path(prefix, m.group(1) or m.group(2), user)
    if not exe:
        raise ValueError("program not found")
    args = split_args(m.group(3))
    used = any("%1" in a or "%l" in a.lower() for a in args)
    args = [re.sub(r"%1|%[lL]", lambda _: url, a) for a in args]
    return [str(exe)] + args + ([] if used else [url])


# ------------------------------------------------------------------- processes
SYSTEM_PROCS = {"wineserver", "services.exe", "winedevice.exe", "plugplay.exe", "explorer.exe", "rpcss.exe", "svchost.exe",
                "conhost.exe", "wineboot.exe", "start.exe", "tabtip.exe", "winemenubuilder.exe", "mscorsvw.exe", "ngen.exe",
                "microsoftedgeupdate.exe", "wineconsole.exe", "winemgmt.exe", "wmiprvse.exe", "spoolsv.exe", "sppsvc.exe",
                "rundll32.exe", "winecfg.exe", "wine", "wine64", "wine-preloader", "wine64-preloader", "reg.exe", "regedit.exe"}


def procs(prefix, everything=False):
    want, out = os.path.realpath(prefix), []
    for p in Path("/proc").iterdir():
        if not p.name.isdigit():
            continue
        try:
            env = (p / "environ").read_bytes().split(b"\0")
            pre = next((e[11:] for e in env if e.startswith(b"WINEPREFIX=")), None)
            if pre is None or os.path.realpath(os.fsdecode(pre)) != want:
                continue
            argv = [os.fsdecode(a) for a in (p / "cmdline").read_bytes().split(b"\0") if a]
        except (OSError, PermissionError):
            continue
        if not argv:
            continue
        # Wine processes show the Windows path as their command
        name = re.split(r"[\\/]", argv[0])[-1]
        if name.startswith("wine") and "server" not in name and len(argv) > 1:
            name = re.split(r"[\\/]", argv[1])[-1]
        is_wine = name.lower().endswith(".exe") or name == "wineserver"
        if not is_wine:
            continue
        if not everything and (name.lower() in SYSTEM_PROCS or
                               (name.lower() == "msiexec.exe" and argv[-1].lower() in ("/v", "-embedding"))):
            continue
        out.append((p.name, name))
    return out


# ------------------------------------------------------------- Autodesk Fusion
def fusion_options(prefix, user, driver):
    """Sets the 3D view driver in Fusion's options (UTF-16 XML), keeping everything else."""
    if not re.fullmatch(r"\w+", driver):
        raise ValueError("driver name")
    tag = '<driverOptionId ToolTip="The driver used to display the graphics" UserName="Graphics driver" Value="%s"/>' % driver
    base = Path(prefix, "drive_c/users", user, "AppData")
    for part in ("Roaming", "Local"):
        f = base / part / "Autodesk/Neutron Platform/Options/NMachineSpecificOptions.xml"
        if f.exists():
            raw = f.read_bytes()
            enc = "utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8"
            text = raw.decode(enc)
        elif part == "Roaming":
            enc = "utf-16"
            text = ('<?xml version="1.0" encoding="UTF-16" standalone="no" ?>\n<OptionGroups>\n  <BootstrapOptionsGroup '
                    'SchemaVersion="2" ToolTip="Special preferences that require the application to be restarted after a change." '
                    'UserName="Bootstrap">\n  </BootstrapOptionsGroup>\n</OptionGroups>\n')
            f.parent.mkdir(parents=True, exist_ok=True)
        else:
            continue
        new = re.sub(r"<driverOptionId\b[^>]*/>", tag, text)
        if "<driverOptionId" not in new:
            new = new.replace("</BootstrapOptionsGroup>", "  " + tag + "\n  </BootstrapOptionsGroup>", 1)
        if new != text or not f.exists():
            tmp = f.with_name(f.name + ".new")
            tmp.write_bytes(new.encode(enc))
            tmp.replace(f)
            print("3D view driver: %s in %s" % (driver, part))


# --------------------------------------------------------------- graphics card
def amount(text):
    """'912 MiB' -> KiB"""
    n, unit = (text.split() + ["", ""])[:2]
    return int(n) * {"MiB": 1024, "GiB": 1048576, "KiB": 1}.get(unit, 0) if n.isdigit() else 0


def gpu_sample(pid, proc="/proc", stats=None):
    """What the kernel says about one process: {client: (driver, card, busy ns, memory KiB)} and processor time.
    A busy program closes files while we look: skip those, never give up on the rest."""
    clients, opened = {}, {}
    try:
        names = [n for n in os.listdir(Path(proc, str(pid), "fdinfo")) if n.isdigit()]
    except OSError:
        return clients, None
    missed = 0
    for n in names:
        try:
            link = os.readlink(Path(proc, str(pid), "fd", n))
        except OSError:
            link = ""
        m = re.match(r"/dev/(dri/\w+|nvidia\d+)", link)
        if m:
            opened[m.group(1)] = 1
        try:
            text = Path(proc, str(pid), "fdinfo", n).read_text(errors="replace")
        except OSError:
            missed += 1
            continue
        if "drm-driver" not in text:
            continue
        v = dict(re.findall(r"^(drm-[\w-]+):[ \t]*(.*?)[ \t]*$", text, re.M))
        busy = sum(int(x.split()[0]) for k, x in v.items()
                   if k.startswith("drm-engine-") and "capacity" not in k and re.fullmatch(r"\d+ ns", x))
        mem = max([amount(x) for k, x in v.items() if re.match(r"drm-(memory|resident|total)-(vram|local)", k)] or [0])
        clients[(v["drm-driver"], v.get("drm-pdev", ""), v.get("drm-client-id", n))] = (busy, mem)
    if stats is not None:
        stats.append("pid %s: %d files, %d closed meanwhile, %d graphics clients, open: %s" %
                     (pid, len(names), missed, len(clients), ",".join(sorted(opened)) or "-"))
    if not clients:                                     # the driver keeps no counters: at least it's open
        for dev in opened:
            driver, card = "nvidia" if dev.startswith("nvidia") else "?", ""
            try:
                card = os.path.basename(os.path.realpath("/sys/class/drm/%s/device" % os.path.basename(dev))) if driver == "?" else ""
            except OSError:
                pass
            clients[(driver, card, "")] = (0, 0)
    try:
        stat = Path(proc, str(pid), "stat").read_text().rsplit(")", 1)[1].split()
        return clients, (int(stat[11]) + int(stat[12])) / os.sysconf("SC_CLK_TCK")
    except (OSError, ValueError, IndexError):
        return clients, None


def gpu_usage(plist, seconds, proc="/proc", wait=time.sleep, stats=None):
    before = {pid: gpu_sample(pid, proc) for pid, _ in plist}
    wait(seconds)
    rows = []
    for pid, name in plist:
        (c0, cpu0), (c1, cpu1) = before[pid], gpu_sample(pid, proc, stats)
        cards = {}
        for key, (busy, mem) in {**c0, **c1}.items():   # (a client missed in one of the two looks still counts as open)
            b, m = cards.get(key[:2], (0, 0))
            cards[key[:2]] = (b + (max(0, busy - c0[key][0]) if key in c0 else 0), m + mem)
        cpu = 0 if cpu0 is None or cpu1 is None else (cpu1 - cpu0) / seconds * 100
        for (driver, card), (busy, mem) in cards.items():
            rows.append((name, driver, card, "%.1f" % (busy / 1e9 / seconds * 100), str(mem // 1024), "%.0f" % cpu))
    return rows


INTERESTING = re.compile(r"error|fail|warn|exception|denied|expired|log(ged)?[ _-]?in|sign[ _-]?(in|out)|entitle|licen[cs]|subscri|"
                         r"certif|ssl|tls|curl|timed? ?out|offline|online|proxy|http[^a-z]{1,4}[345]\d\d|status.{0,8}[45]\d\d", re.I)


def fusion_logs(prefix):
    """The telling lines of Autodesk's own logs from the last start (the caller removes tokens and e-mail addresses)."""
    logs = []
    for u in user_dirs(prefix):
        base = u / "AppData/Local/Autodesk"
        for f in base.rglob("*.log") if base.is_dir() else ():
            if "webdeploy" not in f.name.lower() and f.is_file():
                logs.append((f.stat().st_mtime, f, base))
    logs.sort(reverse=True)
    newest = logs[0][0] if logs else 0
    for mtime, f, base in logs[:12]:
        if mtime < newest - 3600:
            continue
        raw = f.read_bytes()[-3000000:]
        text = raw.decode("utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8", "replace").replace("\0", "")
        lines = [x.strip() for x in text.splitlines() if x.strip()]
        picked = [x for x in lines[:-15] if INTERESTING.search(x)][-60:]
        print("## %s (%d lines; the telling ones, then the last 15)" % (f.relative_to(base), len(lines)))
        for x in picked + ["..."] + lines[-15:]:
            print("   " + x[:400])


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    cmd, a = argv[1], argv[2:]
    if cmd == "info":
        for k, v in cmd_info(a[0]).items():
            print("%s=%s" % (k, re.sub(r"[\r\n]", " ", str(v))))
    elif cmd == "programs":
        for row in programs(a[0], float(a[1]) if len(a) > 1 and a[1] else 0.0):
            print("\t".join(re.sub(r"[\t\r\n]", " ", f) for f in row))
    elif cmd == "icon":
        src, index = a[0], int(a[2]) if len(a) > 2 else 0
        m = re.match(r"^(.*),(-?\d+)$", src)
        if m and not os.path.exists(src):
            src, index = m.group(1), int(m.group(2))
        Path(a[1]).write_bytes(best_icon(src, index))
    elif cmd == "schemes":
        print("\n".join(schemes(a[0])))
    elif cmd == "scheme-cmd":
        sys.stdout.write("\0".join(scheme_command(*a[:3])) + "\0")
    elif cmd == "split":
        sys.stdout.write("".join(x + "\0" for x in split_args(a[0])))
    elif cmd == "procs":
        for pid, name in procs(a[0], len(a) > 1):
            print("%s\t%s" % (pid, name))
    elif cmd == "gpu":
        stats = []
        for row in gpu_usage(procs(a[0]), float(a[1]), stats=stats):
            print("\t".join(row))
        print("\n".join(stats), file=sys.stderr)
    elif cmd == "fusion-logs":
        fusion_logs(a[0])
    elif cmd == "fusion-options":
        fusion_options(*a[:3])
    elif cmd == "unzip":
        with zipfile.ZipFile(a[0]) as z:
            z.extractall(a[1])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv)
    except (OSError, ValueError, struct.error, IndexError, zipfile.BadZipFile) as e:
        sys.exit("winfiles: %s" % e)
