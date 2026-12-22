import os
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT.parent / "mac-local"))
sys.path.insert(0, str(ROOT / "noca"))


def scratch(test):
    """A real folder outside AppData (the guard blocks it, and Windows temp lives there)."""
    base = Path.home() if os.name == "nt" else None
    path = Path(os.path.realpath(tempfile.mkdtemp(prefix="noca-test-", dir=base)))
    test.addCleanup(shutil.rmtree, path, True)
    return path
