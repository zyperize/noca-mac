"""Write an 8-bar beat (drums, bass, chords) to a MIDI file and open it in FL Studio or GarageBand."""
import glob
import os
import random
import re
import struct
import subprocess
import time

TICKS = 96  # per quarter note, so a 16th step is 24
KICK, SNARE, CLAP, HAT, OPEN_HAT = 36, 38, 39, 42, 46
# style: tempo, then {drum: 16th-note steps within one bar}
STYLES = {
    'trap':     (140, {KICK: [0, 7, 10], CLAP: [8], HAT: list(range(0, 16, 2)) + [13, 15]}),
    'drill':    (142, {KICK: [0, 3, 10, 11], SNARE: [8, 15], HAT: [0, 3, 6, 8, 11, 14]}),
    'house':    (124, {KICK: [0, 4, 8, 12], CLAP: [4, 12], OPEN_HAT: [2, 6, 10, 14]}),
    'lofi':     (78,  {KICK: [0, 9, 10], SNARE: [4, 12], HAT: list(range(0, 16, 2))}),
    'boom bap': (90,  {KICK: [0, 7, 10], SNARE: [4, 12], HAT: list(range(0, 16, 2))}),
}
PROGRESSIONS = [[0, -4, 3, -2], [0, -2, -4, -2], [0, 5, -4, -5]]  # semitones from the minor key's root


def settings(request):
    """(style, bpm) named in the request; trap at its own tempo when unsaid."""
    low = request.lower().replace('lo-fi', 'lofi').replace('lo fi', 'lofi').replace('boombap', 'boom bap')
    style = next((s for s in STYLES if s in low), 'trap')
    bpm = re.search(r'\b(\d{2,3})\s*bpm\b|\bat\s+(\d{2,3})\b', low)
    bpm = int(bpm.group(1) or bpm.group(2)) if bpm else STYLES[style][0]
    return style, min(220, max(50, bpm))


def varlen(n):
    out = [n & 0x7F]
    while n > 0x7F:
        n >>= 7
        out.insert(0, 0x80 | n & 0x7F)
    return bytes(out)


def track(notes, channel, tempo=None):
    """notes: (start, length, pitch, velocity) in ticks."""
    events = sorted([(s, 0x90, p, v) for s, _, p, v in notes] + [(s + n, 0x80, p, 0) for s, n, p, _ in notes],
                    key=lambda e: (e[0], e[1]))  # note-offs first at the same tick
    data, now = b'', 0
    if tempo:
        data += b'\x00\xff\x51\x03' + (60_000_000 // tempo).to_bytes(3, 'big')
    for at, kind, pitch, velocity in events:
        data += varlen(at - now) + bytes([kind | channel, pitch, velocity])
        now = at
    data += b'\x00\xff\x2f\x00'
    return b'MTrk' + struct.pack('>I', len(data)) + data


def compose(style, bpm, rng):
    drums, bass, chords = [], [], []
    root = rng.choice([48, 50, 52, 53, 55, 57])
    progression = rng.choice(PROGRESSIONS)
    pattern = STYLES[style][1]
    for bar in range(8):
        start = bar * TICKS * 4
        note = root + progression[bar % 4]
        for drum, steps in pattern.items():
            drums += [(start + s * 24, 20, drum, rng.randint(75, 110)) for s in steps]
        bass += [(start + s * 24, 60, note - 12, 100) for s in pattern[KICK]]
        # major third on the borrowed chords, minor on the root and fourth
        third = 3 if progression[bar % 4] % 12 in (0, 5) else 4
        chords += [(start, TICKS * 4 - 6, note + step, 62) for step in (0, third, 7)]
    header = b'MThd' + struct.pack('>IHHH', 6, 1, 3, TICKS)
    return header + track(drums, 9, tempo=bpm) + track(bass, 0) + track(chords, 1)


def make(request, folder='~/Music/NOCA Beats', open_it=True):
    style, bpm = settings(request)
    folder = os.path.expanduser(folder)
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, f"{style.replace(' ', '-')}-{bpm}bpm-{time.strftime('%m%d-%H%M%S')}.mid")
    with open(path, 'wb') as file:
        file.write(compose(style, bpm, random.Random()))
    said = f"Made an 8-bar {style} beat at {bpm} BPM (drums, bass, chords): {os.path.basename(path)}."
    if not open_it:
        return said
    apps = sorted(glob.glob('/Applications/FL Studio*.app')) + glob.glob('/Applications/GarageBand.app')
    if apps and subprocess.run(['open', '-a', apps[0], path]).returncode == 0:
        return f"{said} Opened it in {os.path.basename(apps[0])[:-4]}; if the notes don't appear, drag the file in."
    subprocess.run(['open', '-R', path])
    return f"{said} I couldn't open it in FL Studio or GarageBand, so I showed it in Finder (Music ▸ NOCA Beats)."


if __name__ == '__main__':
    import tempfile
    assert settings('make a lo-fi beat') == ('lofi', 78)
    assert settings('make a drill beat at 150') == ('drill', 150)
    assert varlen(0) == b'\x00' and varlen(128) == b'\x81\x00'
    for name in STYLES:
        data = compose(name, 120, random.Random(1))
        at, tracks = 14, 0
        while at < len(data):
            assert data[at:at + 4] == b'MTrk'
            at += 8 + struct.unpack('>I', data[at + 4:at + 8])[0]
            tracks += 1
        assert at == len(data) and tracks == 3
    with tempfile.TemporaryDirectory() as folder:
        assert 'boom bap beat at 90' in make('cook up a boom bap beat', folder, open_it=False)
    print('beat ok')
