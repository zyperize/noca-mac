#!/usr/bin/env python3
"""Call a running NOCA Mac from the command line or as an MCP server (stdlib only).

  python3 noca_remote.py "open youtube"       run one request, print the replies
  python3 noca_remote.py --mcp                MCP stdio server (tool: noca_run) for Claude, Codex, Cursor

Turn on Tools > "Let other apps and agents call NOCA" in the app first.
"""
import json, os, sys, urllib.request

CFG = os.path.expanduser("~/Library/Application Support/NOCA Mac/remote.json")


def call(path, body=None, timeout=130):
    try:
        cfg = json.load(open(CFG))
    except OSError:
        return {"error": "NOCA Mac is not accepting calls. Open it and switch on Tools > Let other apps and agents call NOCA."}
    req = urllib.request.Request(
        f"http://127.0.0.1:{cfg['port']}{path}",
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": "Bearer " + cfg["token"], "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        return json.load(e)
    except OSError as e:
        return {"error": f"Could not reach NOCA Mac: {e}"}


def run(text, timeout=120):
    return call("/run", {"text": text, "timeout": timeout}, timeout + 10)


def mcp():
    tools = [{
        "name": "noca_run",
        "description": "Ask the user's local NOCA Mac assistant to do something on their Mac (open apps or sites, click a named button, volume, screenshot, notes, search, draft a text). Returns its replies. It may report needs_user when a macOS permission or approval is waiting on the human.",
        "inputSchema": {"type": "object", "properties": {"text": {"type": "string", "description": "The request, in plain English."}}, "required": ["text"]},
    }]
    for line in sys.stdin:
        try:
            m = json.loads(line)
        except ValueError:
            continue
        i, method = m.get("id"), m.get("method")
        if i is None:
            continue
        if method == "initialize":
            res = {"protocolVersion": m["params"].get("protocolVersion", "2025-06-18"), "capabilities": {"tools": {}}, "serverInfo": {"name": "noca-mac", "version": "1"}}
        elif method == "tools/list":
            res = {"tools": tools}
        elif method == "tools/call":
            out = run(str(m["params"].get("arguments", {}).get("text", "")))
            res = {"content": [{"type": "text", "text": json.dumps(out, ensure_ascii=False)}], "isError": "error" in out}
        else:
            print(json.dumps({"jsonrpc": "2.0", "id": i, "error": {"code": -32601, "message": "unknown method"}}), flush=True)
            continue
        print(json.dumps({"jsonrpc": "2.0", "id": i, "result": res}), flush=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["--mcp"]:
        mcp()
    elif len(sys.argv) > 1:
        out = run(" ".join(sys.argv[1:]))
        print("\n".join(out.get("replies", [])) or json.dumps(out))
        sys.exit(0 if out.get("status") == "done" else 1)
    else:
        sys.exit(__doc__)
