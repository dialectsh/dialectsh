# SPDX-License-Identifier: MIT
import tempfile

with tempfile.TemporaryFile(mode="w+b") as stream:
    stream.write(b"a" * 25000 + b"\n" + b"b" * 17000)
    stream.seek(0)
    print([len(line) for line in stream])

with tempfile.TemporaryFile(mode="w+", encoding="utf-8") as stream:
    stream.write("a" * 20000 + "é\r\n" + "b" * 25000 + "\nend")
    stream.seek(0)
    for line in stream:
        print(len(line), repr(line[-3:]))
