# SPDX-License-Identifier: MIT
try:
    import lzma
except ImportError:
    import _lzma as lzma

args = dict(format=lzma.FORMAT_RAW, filters=[dict(id=lzma.FILTER_LZMA2)])
# Encoded locally with CPython 3.13 using the default raw LZMA2 options.
compressed = bytes.fromhex("e00897001d5d00341949ee8de917893a33600a363dd0bf6efceba2435004de917ae1484200")
print(lzma.decompress(compressed, **args) == b"hello world" * 200)
for data in [b"", b"xyz", bytes(range(256)) * 600]:
    compressor = lzma.LZMACompressor(**args)
    stream = compressor.compress(data[:5]) + compressor.compress(data[5:]) + compressor.flush()
    decoder = lzma.LZMADecompressor(**args)
    result = decoder.decompress(stream + b"tail", max_length=9)
    while not decoder.eof:
        result += decoder.decompress(b"")
    print(data == result, decoder.unused_data, decoder.needs_input)
    print(lzma.decompress(stream + stream, **args) == data + data)
    try:
        compressor.flush()
    except ValueError as exc:
        print(exc)
for raw in [compressed[:-1], bytes([7]), b"\x02\0\0A\0"]:
    try:
        lzma.decompress(raw, **args)
    except lzma.LZMAError as exc:
        print(type(exc).__name__)
