"""The Mac repo's noca_remote.py client and MCP server, pointed at the Windows token file."""
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "mac-local"))
sys.path.insert(0, str(HERE))

import assistant
import noca_remote

noca_remote.CFG = str(assistant.HOME / "remote.json")

if sys.argv[1:] == ["--mcp"]:
    noca_remote.mcp()
elif len(sys.argv) > 1:
    out = noca_remote.run(" ".join(sys.argv[1:]))
    print("\n".join(out.get("replies", [])) or out)
    sys.exit(0 if out.get("status") == "done" else 1)
else:
    sys.exit('Usage: cli.py "open youtube"  |  cli.py --mcp')
