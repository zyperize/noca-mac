"""Windows actions through Win32, the registry and Core Audio. No shell strings are built from user text."""
import json
import os
import re
import subprocess
import time
from pathlib import Path

WINDOWS = os.name == "nt"
APP = re.compile(r"[^\W_][\w .&'’+-]{0,59}")
SETTINGS_PANES = {"wifi-settings-extension": "network-wifi", "BluetoothSettings": "bluetooth", "Battery-Settings.extension": "batterysaver",
                  "Displays-Settings.extension": "display", "Sound-Settings.extension": "sound",
                  "Notifications-Settings.extension": "notifications", "settings.PrivacySecurity.extension": "privacy",
                  "Keyboard-Settings.extension": "typing", "Trackpad-Settings.extension": "devices-touchpad",
                  "Network-Settings.extension": "network", "Wallpaper-Settings.extension": "personalization-background",
                  "settings.Storage": "storagesense", "systempreferences.GeneralSettings": "system"}


def parse(arg):
    """planner.py's skill argument -> (name, value), or None."""
    verb, _, rest = arg.strip().partition(" ")
    verb, rest = verb.lower(), rest.strip()
    low = rest.lower()
    fixed = {("volume", "up"): ("volume_step", 10), ("volume", "down"): ("volume_step", -10),
             ("volume", "mute"): ("mute", True), ("volume", "unmute"): ("mute", False),
             ("dark", "on"): ("dark", True), ("dark", "off"): ("dark", False), ("dark", "toggle"): ("dark", None),
             ("screenshot", ""): ("screenshot", None), ("minimise", ""): ("minimise", None), ("lock", ""): ("lock", None)}
    if (verb, low) in fixed:
        return fixed[verb, low]
    if verb == "volume" and re.fullmatch(r"set \d{1,3}", low) and int(low[4:]) <= 100:
        return "volume_set", int(low[4:])
    if verb == "close" and low.startswith("windows"):
        name = rest[7:].strip()
        if not name or APP.fullmatch(name):
            return "close", name or None
    if verb in ("quit", "hide", "switch") and APP.fullmatch(rest):
        return verb, rest
    if verb in ("press", "type"):
        return "unsupported", verb
    return None


def confirm_text(skill):
    name, value = skill
    return {"quit": f"Quit {value}?", "close": f"Close all windows of {value or 'the front app'}?", "lock": "Lock the screen?"}.get(name)


# ---- windows ----

def _windows():
    """[(handle, title, exe name, pid)] for visible top-level windows other than our own."""
    import ctypes
    from ctypes import wintypes
    user32, kernel32 = ctypes.windll.user32, ctypes.windll.kernel32
    kernel32.OpenProcess.restype = wintypes.HANDLE
    kernel32.QueryFullProcessImageNameW.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
    kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
    found = []

    @ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    def visit(hwnd, _):
        if not user32.IsWindowVisible(hwnd) or user32.GetWindow(hwnd, 4):  # skip owned dialogs
            return True
        title = ctypes.create_unicode_buffer(300)
        user32.GetWindowTextW(hwnd, title, 300)
        pid = wintypes.DWORD()
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        if not title.value or title.value == "Program Manager" or pid.value == os.getpid():
            return True
        exe, size = "", wintypes.DWORD(600)
        process = kernel32.OpenProcess(0x1000, False, pid.value)
        if process:
            path = ctypes.create_unicode_buffer(600)
            if kernel32.QueryFullProcessImageNameW(process, 0, path, ctypes.byref(size)):
                exe = Path(path.value).stem
            kernel32.CloseHandle(process)
        found.append((hwnd, title.value, exe, pid.value))
        return True

    user32.EnumWindows(visit, 0)
    return found


def matches(name, title, exe):
    name, title, exe = name.casefold(), title.casefold(), exe.casefold()
    aliases = {"file explorer": "explorer", "edge": "msedge", "microsoft edge": "msedge", "google chrome": "chrome",
               "word": "winword", "excel": "excel", "vs code": "code", "calculator": "calculatorapp"}
    return (exe == aliases.get(name, name.replace(" ", "")) or title == name
            or title.endswith((" - " + name, " — " + name)))


def _window_action(action, name):
    import ctypes
    user32 = ctypes.windll.user32
    open_windows = _windows()
    if name is None:  # "close all windows": the first window behind ours is the one the user came from
        if not open_windows:
            return "There are no other open windows."
        name = open_windows[0][2] or open_windows[0][1]
    hits = [w for w in open_windows if matches(name, w[1], w[2])]
    if not hits:
        return f"I can’t find an open window for {name}."
    if action == "switch":
        hwnd = hits[0][0]
        if user32.IsIconic(hwnd):
            user32.ShowWindow(hwnd, 9)
        return f"Switched to {name}." if user32.SetForegroundWindow(hwnd) else f"Windows would not bring {name} forward. Click it in the taskbar."
    for hwnd, *_ in hits:
        if action == "hide":
            user32.ShowWindow(hwnd, 6)
        else:  # WM_CLOSE asks the app to close, so it can still prompt to save. Never kills a process.
            user32.PostMessageW(hwnd, 0x0010, 0, 0)
    return f"Minimised {name}." if action == "hide" else f"Asked {name} to close {len(hits)} window(s)."


def start_apps():
    """{lowercase name: AppID} from the Start menu. The command is fixed; no user text goes into it."""
    out = subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
                          "[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-StartApps | ConvertTo-Json -Compress"],
                         capture_output=True, encoding="utf-8", timeout=30, creationflags=0x08000000).stdout
    rows = json.loads(out or "[]")
    rows = rows if isinstance(rows, list) else [rows]
    return {r["Name"].casefold(): r["AppID"] for r in rows if "uninstall" not in r["Name"].casefold()}


def pick_app(name, apps):
    name = name.casefold().strip()
    if name in apps:
        return name
    close = [n for n in apps if re.search(r"\b" + re.escape(name), n)]
    return min(close, key=len) if name and close else None


def launch(name):
    apps = start_apps()
    found = pick_app(name, apps)
    if not found:
        return f"I can’t find an app called {name} in the Start menu."
    os.startfile("shell:AppsFolder\\" + apps[found])
    return f"Opened {found.title()}."


# ---- system ----

def _volume():
    from pycaw.pycaw import AudioUtilities
    return AudioUtilities.GetSpeakers().EndpointVolume


def _dark(value):
    import ctypes
    import winreg
    key = r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, key, 0, winreg.KEY_READ | winreg.KEY_SET_VALUE) as k:
        if value is None:
            try:
                value = bool(winreg.QueryValueEx(k, "AppsUseLightTheme")[0])
            except FileNotFoundError:
                value = True
        for name in ("AppsUseLightTheme", "SystemUsesLightTheme"):
            winreg.SetValueEx(k, name, 0, winreg.REG_DWORD, int(not value))
    ctypes.windll.user32.SendMessageTimeoutW(0xFFFF, 0x001A, 0, "ImmersiveColorSet", 2, 1000, None)
    return f"Dark mode {'on' if value else 'off'}."


def pictures():
    import winreg
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders") as k:
        return Path(winreg.QueryValueEx(k, "My Pictures")[0])


def run(skill):
    name, value = skill
    if name == "unsupported":
        return f"Pressing buttons and typing into other apps is not supported on Windows yet."
    if not WINDOWS:
        return "That only works on Windows."
    import ctypes
    if name in ("volume_step", "volume_set", "mute"):
        volume = _volume()
        if name == "mute":
            volume.SetMute(int(value), None)
            return "Muted." if value else "Unmuted."
        level = value if name == "volume_set" else round(volume.GetMasterVolumeLevelScalar() * 100) + value
        level = max(0, min(100, level))
        volume.SetMasterVolumeLevelScalar(level / 100, None)
        return f"Volume {level}%."
    if name == "dark":
        return _dark(value)
    if name == "screenshot":
        from PIL import ImageGrab
        path = pictures() / time.strftime("Screenshot %Y-%m-%d at %H.%M.%S.png")
        with open(path, "xb") as f:
            ImageGrab.grab(all_screens=True).save(f, "PNG")
        return f"Saved a screenshot to {path}."
    if name == "lock":
        return "Locked the screen." if ctypes.windll.user32.LockWorkStation() else "Windows would not lock the screen."
    if name == "minimise":
        for hwnd, *_ in _windows():
            ctypes.windll.user32.ShowWindow(hwnd, 6)
        return "Minimised all windows."
    return _window_action(name, value)


def observe(tool):
    if not WINDOWS:
        return "That only works on Windows."
    import ctypes
    from ctypes import wintypes
    user32 = ctypes.windll.user32
    if tool == "display":
        return f"The main screen is {user32.GetSystemMetrics(0)} by {user32.GetSystemMetrics(1)}."
    if tool == "cursor":
        point = wintypes.POINT()
        user32.GetCursorPos(ctypes.byref(point))
        return f"The pointer is at {point.x}, {point.y}."
    names = sorted({exe or title for _, title, exe, _ in _windows()})
    return "Visible apps include " + ", ".join(names) if names else "No visible apps detected."
