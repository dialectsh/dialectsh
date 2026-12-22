# SPDX-License-Identifier: MIT
import io
import lzma
import _lzma

print(lzma.LZMACompressor is _lzma.LZMACompressor)
print([i for i in range(17) if lzma.is_check_supported(i)])
# CPython 3.13 compressed XZ sample using the default CRC64 check.
compressed = bytes.fromhex(
    "fd377a585a000004e6d6b4460200210116000000742fe5a3e00897001d5d00341949"
    "ee8de917893a33600a363dd0bf6efceba2435004de917ae1484200000000ff712995"
    "75ed873c000139981100000093def3e9b1c467fb020000000004595a"
)
for check in [0, 1, 4, 10]:
    print(lzma.compress(b"xyz", check=check).hex())
    raw = bytes(range(256)) * 300
    c = lzma.LZMACompressor(check=check, preset=1)
    stream = c.compress(raw[:1]) + c.compress(raw[1:]) + c.flush()
    print(lzma.decompress(stream + lzma.compress(b"end")) == raw + b"end")
d = lzma.LZMADecompressor()
print(d.check)
out = b"".join(d.decompress(bytes([byte])) for byte in compressed)
print(out == b"hello world" * 200, d.check, d.eof)
for off in [8, 21, 64, -16, -1]:
    broken = bytearray(compressed)
    broken[off] ^= 1
    try:
        lzma.decompress(broken)
    except lzma.LZMAError as error:
        print(type(error).__name__)
file = io.BytesIO()
with lzma.open(file, "wt", encoding="utf-8") as f:
    print(f.write("hellö\n"))
print(file.closed)
file.seek(0)
with lzma.LZMAFile(file) as f:
    print(f.read(1), f.tell(), f.seek(-3, 2), f.read())
    print(f.seek(1), f.read(2))
file.seek(0)
with lzma.open(file, "rt", encoding="utf-8") as f:
    print(f.read())
