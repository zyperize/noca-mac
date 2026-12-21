#!/bin/bash
# usage: rounds.sh NAME AUG ITERS LR LAYERS   -> trains train/NAME and prints raw label accuracy
cd "$(dirname "$0")"; PY=../.venv/bin/python
AUG=$2 $PY make_data.py
$PY -m mlx_lm.lora --model mlx-community/Qwen3-1.7B-4bit --train --data . --adapter-path "$1" --iters $3 --batch-size 1 --num-layers $5 --learning-rate $4 --max-seq-length 640 --mask-prompt --grad-checkpoint --steps-per-eval 1000 --save-every 1000 > "$1.log" 2>&1
rm -f "$1"/0*_adapters.safetensors
echo "== $1 aug=$2 iters=$3 lr=$4 layers=$5"; $PY eval_label.py "$1" 2>&1 | grep -E "^(dev|holdout) "
