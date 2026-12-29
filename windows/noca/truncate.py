"""Copy a GGUF keeping only the first N transformer layers. llama.cpp then returns that layer's hidden state."""
import os
import re
import struct

SIZES = {0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8}


def truncate(source, target, depth):
    with open(source, "rb") as f:
        def u(fmt):
            return struct.unpack("<" + fmt, f.read(struct.calcsize(fmt)))[0]

        def string():
            return f.read(u("Q"))

        def skip(kind):
            if kind == 8:
                string()
            elif kind == 9:
                inner, n = u("I"), u("Q")
                if inner in SIZES:
                    f.seek(SIZES[inner] * n, 1)
                else:
                    for _ in range(n):
                        skip(inner)
            else:
                f.seek(SIZES[kind], 1)

        if f.read(4) != b"GGUF":
            raise ValueError("Not a GGUF file")
        version, tensors, pairs = u("I"), u("Q"), u("Q")
        metadata, align = [], 32
        for _ in range(pairs):
            start = f.tell()
            key, kind = string(), u("I")
            value_at = f.tell()
            skip(kind)
            end = f.tell()
            f.seek(start)
            raw = f.read(end - start)
            if key.endswith(b".block_count"):
                raw = raw[:value_at - start] + struct.pack("<I" if kind in (4, 5) else "<Q", depth)
            if key == b"general.alignment":
                align = struct.unpack("<I", raw[-4:])[0]
            metadata.append(raw)
        infos = []
        for _ in range(tensors):
            name = string()
            dims = u("I")
            shape = f.read(8 * dims)
            infos.append((name, dims, shape, u("I"), u("Q")))
        pad = lambda n: (n + align - 1) // align * align
        data = pad(f.tell())
        offsets = sorted(i[4] for i in infos)
        ends = dict(zip(offsets, offsets[1:] + [os.path.getsize(source) - data]))
        keep = [i for i in infos if not (m := re.match(rb"blk\.(\d+)\.", i[0])) or int(m[1]) < depth]

        partial = str(target) + ".part"
        with open(partial, "wb") as out:
            out.write(b"GGUF" + struct.pack("<IQQ", version, len(keep), len(metadata)) + b"".join(metadata))
            position = 0
            for name, dims, shape, kind, offset in keep:
                out.write(struct.pack("<Q", len(name)) + name + struct.pack("<I", dims) + shape + struct.pack("<IQ", kind, position))
                position += pad(ends[offset] - offset)
            out.write(b"\0" * (pad(out.tell()) - out.tell()))
            for *_, offset in keep:
                size = ends[offset] - offset
                f.seek(data + offset)
                left = size
                while left:
                    chunk = f.read(min(left, 1 << 22))
                    if not chunk:
                        raise ValueError("Model file is cut short")
                    out.write(chunk)
                    left -= len(chunk)
                out.write(b"\0" * (pad(size) - size))
    os.replace(partial, target)
