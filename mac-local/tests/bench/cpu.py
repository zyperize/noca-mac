"""Benchmarks on a machine without Apple Silicon only. MLX's CPU path for 4-bit weights is its own slow loop, so
unpack the layers that will run into float32 and let BLAS do the work. Same weights, same answers, more memory.
(MLX's Linux wheel ships reference BLAS; point its libblas/liblapack at OpenBLAS first or this is slow too.)"""
import os
import mlx.core as mx
import mlx.nn as nn
import assistant


# float32 is fastest. A 4B model only fits in 16 GB as bfloat16, converted on each call: NOCA_CPU_DTYPE=bfloat16.
STORE = getattr(mx, os.environ.get("NOCA_CPU_DTYPE", "float32"))


class Dense(nn.Module):
    def __init__(self, q):
        super().__init__()
        self.weight = mx.dequantize(q.weight, q.scales, q.biases, q.group_size, q.bits).astype(STORE)
        if "bias" in q:
            self.bias = q.bias.astype(mx.float32)
        mx.eval(self.parameters())

    def __call__(self, x):
        y = x.astype(mx.float32) @ self.weight.astype(mx.float32).T
        return y + self.bias if "bias" in self else y


def unpack(upto=None):
    """Unpack the first `upto` layers (all of them, and the output head, when None)."""
    model, _ = assistant.brain()
    for layer in model.model.layers[:upto]:
        for block, names in ((layer.self_attn, ("q_proj", "k_proj", "v_proj", "o_proj")), (layer.mlp, ("gate_proj", "up_proj", "down_proj"))):
            for name in names:
                setattr(block, name, Dense(getattr(block, name)))
    if upto is None:
        embed = model.model.embed_tokens
        table = mx.dequantize(embed.weight, embed.scales, embed.biases, embed.group_size, embed.bits).astype(STORE)
        mx.eval(table)

        class Tied(nn.Module):
            def __call__(self, ids):
                return table[ids]

            def as_linear(self, x):
                return x.astype(mx.float32) @ table.astype(mx.float32).T

        model.model.embed_tokens = Tied()


def on_this_machine(upto=None):
    if os.uname().sysname == "Linux":
        unpack(upto)
