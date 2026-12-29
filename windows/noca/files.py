"""File actions, limited to folders the user added. Windows paths are case-insensitive: every name test is casefolded."""
import os
import re
import shutil
import time
from pathlib import Path

WINDOWS = os.name == "nt"
# AppData and Startup hold credentials and auto-run entries; the rest is the system.
BLOCKED = {"appdata", "application data", "local settings", "startup", "start menu", "$recycle.bin",
           "windows", "program files", "program files (x86)", "programdata", "system volume information", "library"}
# An allow list: a list of dangerous types is never complete. Only these can be created or renamed into being.
PLAIN = set(".txt .md .csv .tsv .json .log .yaml .yml .xml .rtf .srt".split())
# Also movable and copyable, keeping their type. Anything not listed (programs, scripts, shortcuts, images of disks) stays put.
INERT = PLAIN | set((".pdf .docx .xlsx .pptx .odt .ods .odp .epub .jpg .jpeg .png .gif .bmp .webp .heic .tif .tiff "
                     ".mp3 .wav .m4a .flac .ogg .mp4 .mov .mkv .avi .zip .7z").split())
SHELL_NAMES = {"desktop.ini", "autorun.inf"}  # Explorer acts on these by name
DEVICE = re.compile(r"^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³]|conin\$|conout\$)(\..*)?$", re.I)


class Refused(ValueError):
    pass


def _key(path):
    return os.path.normpath(str(path)).lower()  # lower, not casefold: NTFS keeps ß and SS apart


def inside(path, root):
    path, root = _key(path), _key(root)
    return path == root or path.startswith(root.rstrip(os.sep) + os.sep)


def _is_link(path):
    return os.path.islink(path) or getattr(os.path, "isjunction", lambda _: False)(path)


def resolve(raw):
    """Absolute, link-free, long-name form of a path, or Refused. Says nothing about which folders are allowed."""
    raw = str(raw).strip().strip('"')
    if not raw or "\0" in raw or len(raw) > 1000:
        raise Refused("That is not a usable path.")
    if raw.replace("/", "\\").startswith("\\\\"):
        raise Refused("Network and device paths are not allowed.")
    path = os.path.expanduser(raw)
    drive, rest = os.path.splitdrive(path)
    if not os.path.isabs(path) or (WINDOWS and not re.fullmatch(r"[A-Za-z]:", drive)):
        raise Refused("Use a full path, such as C:\\Users\\you\\Documents\\file.txt.")
    for part in re.split(r"[\\/]", rest):
        if part in ("", "."):
            continue
        if part == ".." or ":" in part or part != part.rstrip(". ") or DEVICE.match(part):
            raise Refused("That path uses '..', a stream, a device name or a trailing dot or space.")
    path = os.path.normpath(path)
    probe = path
    while probe != os.path.dirname(probe):
        if os.path.lexists(probe) and _is_link(probe):
            raise Refused("That path goes through a link or junction.")
        probe = os.path.dirname(probe)
    real = os.path.realpath(path)  # also expands 8.3 short names (APPDAT~1) before the name checks
    if real.startswith("\\\\"):
        raise Refused("Network and device paths are not allowed.")
    if WINDOWS:
        import ctypes
        if ctypes.windll.kernel32.GetDriveTypeW(os.path.splitdrive(real)[0] + "\\") == 4:
            raise Refused("Network drives are not allowed.")
    for part in re.split(r"[\\/]", os.path.splitdrive(real)[1]):
        if part.startswith(".") or part.casefold() in BLOCKED:
            raise Refused("That location can hold passwords, app data or startup programs, so I don’t touch it.")
    return Path(real)


class Files:
    def __init__(self, roots=()):
        self.roots = []
        for root in roots:
            try:
                self.add(root)
            except Refused:
                pass

    def add(self, folder):
        root = resolve(folder)
        if root == Path(root.anchor) or not root.is_dir():
            raise Refused("Choose a folder, not a whole drive.")
        if root not in self.roots:
            self.roots.append(root)

    def checked(self, raw):
        # ponytail: check-then-use; another program could swap a folder for a junction in between.
        if not self.roots:
            raise Refused("Add a folder first (Add folder button).")
        raw = str(raw).strip().strip('"')
        if not os.path.isabs(os.path.expanduser(raw)) and not raw.startswith(("\\", "/")):
            if len(self.roots) != 1:
                raise Refused("Use a full path; more than one folder is added.")
            raw = os.path.join(str(self.roots[0]), raw)
        path = resolve(raw)
        if not any(inside(path, r) for r in self.roots):
            raise Refused("That path is outside the folders you added.")
        return path

    def target(self, raw):
        path = self.checked(raw)
        if path.suffix.lower() not in PLAIN or path.name.lower() in SHELL_NAMES:
            raise Refused("I only create plain text types such as .txt, .md or .csv, never programs or scripts.")
        return path

    def _item(self, raw):
        path = self.checked(raw)
        if any(inside(r, path) for r in self.roots):
            raise Refused("I don’t move or recycle a folder you added.")
        return path

    def search(self, query, seconds=3, limit=40):
        if not self.roots:
            raise Refused("Add a folder first (Add folder button).")
        found, deadline, query = [], time.monotonic() + seconds, query.casefold()
        for root in self.roots:
            for folder, dirs, names in os.walk(root):
                if time.monotonic() > deadline or len(found) >= 1000:
                    break
                dirs[:] = [d for d in dirs if not d.startswith(".") and d.casefold() not in BLOCKED
                           and not _is_link(os.path.join(folder, d))]
                found += [os.path.join(folder, n) for n in names + dirs if not n.startswith(".") and query in n.casefold()]
        found.sort(key=lambda p: (len(os.path.basename(p)), len(p)))
        return found[:limit]

    def read(self, raw):
        path = self.checked(raw)
        if not path.is_file() or path.stat().st_size > 10_000_000:
            raise Refused("I can read files under 10 MB.")
        if path.suffix.lower() == ".pdf":
            from pypdf import PdfReader
            return "\n".join(p.extract_text() or "" for p in PdfReader(path).pages[:10])[:40_000]
        try:
            return path.read_text("utf-8-sig")[:40_000]
        except UnicodeDecodeError:
            raise Refused("That is not a text or PDF file.") from None

    def create(self, raw, text):
        path = self.target(raw)
        with open(path, "x", encoding="utf-8") as f:
            f.write(text)
        return path

    def move(self, source, destination, copy=False):
        """Single documents and media files only. Folders could carry programs along, so they stay where they are."""
        src, dst = self._item(source), self.checked(destination)
        if not src.is_file():
            raise Refused("I only move or copy single files, not folders.")
        kind = dst.suffix.lower()
        if src.suffix.lower() not in INERT or kind not in INERT or dst.name.lower() in SHELL_NAMES:
            raise Refused("I only move or copy documents and media files, never programs or scripts.")
        if kind != src.suffix.lower():
            self.target(destination)  # a new type must be a plain text one
        if os.path.lexists(dst):
            raise Refused("The destination already exists.")
        if copy:
            with open(src, "rb") as a, open(dst, "xb") as b:
                shutil.copyfileobj(a, b)
        else:
            os.rename(src, dst)  # refuses to overwrite on Windows, and stays on one drive
        return dst

    def recycle(self, raw):
        path = self._item(raw)
        if not path.exists():
            raise Refused("That file does not exist.")
        recycle_bin(path)
        return path


def recycle_bin(path):
    """Recycle Bin only. FOF_WANTNUKEWARNING makes Windows ask before any permanent delete."""
    if not WINDOWS:
        raise Refused("The Recycle Bin is only available on Windows.")
    import ctypes
    from ctypes import wintypes

    class Operation(ctypes.Structure):
        _fields_ = [("hwnd", wintypes.HWND), ("wFunc", wintypes.UINT), ("pFrom", wintypes.LPCWSTR),
                    ("pTo", wintypes.LPCWSTR), ("fFlags", ctypes.c_ushort), ("aborted", wintypes.BOOL),
                    ("mappings", wintypes.LPVOID), ("title", wintypes.LPCWSTR)]

    if ctypes.windll.kernel32.GetDriveTypeW(path.anchor) != 3:
        raise Refused("That drive has no Recycle Bin, so I leave the file where it is.")
    op = Operation(wFunc=3, pFrom=str(path) + "\0", fFlags=0x0040 | 0x0004 | 0x4000)  # ALLOWUNDO | SILENT | WANTNUKEWARNING
    if ctypes.windll.shell32.SHFileOperationW(ctypes.byref(op)) or op.aborted:
        raise Refused("Windows did not move it to the Recycle Bin.")
