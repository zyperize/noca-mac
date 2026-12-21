"""Raw model-only label accuracy on bench prompts (no regex shortcuts). Usage: eval_label.py [adapter_dir]"""
import sys
from pathlib import Path
root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root))
import assistant, planner
from mlx_lm import load, generate
adapter = sys.argv[1] if len(sys.argv) > 1 else None
model, tok = load(assistant.MODEL, adapter_path=adapter)
for suite in ("dev", "holdout"):
    ok = n = 0
    for line in (root / "tests/bench" / f"{suite}.tsv").read_text().splitlines():
        tool, _, _, q = line.split("\t")
        p = tok.apply_chat_template([{"role":"system","content":planner.INSTRUCTIONS},{"role":"user","content":q}], tokenize=False, add_generation_prompt=True, enable_thinking=False)
        got = generate(model, tok, prompt=p, max_tokens=5, verbose=False).lower().strip(' .\n"')
        n += 1; ok += got == tool
        if got != tool: print(f"  {suite}: want {tool} got {got!r} <- {q}")
    print(suite, ok, "/", n)
