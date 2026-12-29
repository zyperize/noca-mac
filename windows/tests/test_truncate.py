import struct
import unittest

from common import scratch
from truncate import truncate


def text(b):
    return struct.pack("<Q", len(b)) + b


def build(layers):
    names = [b"token_embd"] + [b"blk.%d.w" % i for i in range(layers)] + [b"output_norm"]
    out = b"GGUF" + struct.pack("<IQQ", 3, len(names), 2)
    out += text(b"qwen3.block_count") + struct.pack("<II", 4, layers)
    out += text(b"tokens") + struct.pack("<IIQ", 9, 8, 2) + text(b"a") + text(b"bb")
    for i, name in enumerate(names):
        out += text(name) + struct.pack("<IQIQ", 1, 10, 0, 64 * i)
    out += b"\0" * (-len(out) % 32)
    return out + b"".join((bytes([i + 1]) * 40).ljust(64, b"\0") for i in range(len(names)))


class Truncate(unittest.TestCase):
    def test_drops_later_layers_only(self):
        folder = scratch(self)
        (folder / "a.gguf").write_bytes(build(3))
        truncate(folder / "a.gguf", folder / "b.gguf", 1)
        out = (folder / "b.gguf").read_bytes()
        self.assertEqual(struct.unpack("<Q", out[8:16])[0], 3)
        self.assertNotIn(b"blk.1.w", out)
        self.assertIn(text(b"qwen3.block_count") + struct.pack("<II", 4, 1), out)
        data = out[-3 * 64:]  # embedding, first layer, final norm, in that order
        self.assertEqual([data[0], data[64], data[128]], [1, 2, 5])


if __name__ == "__main__":
    unittest.main()
