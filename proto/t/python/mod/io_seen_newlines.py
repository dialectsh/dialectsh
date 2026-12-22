# SPDX-License-Identifier: MIT
import io
with io.TextIOWrapper(io.BytesIO(b'a\rb\nc\r\n'), newline='') as f:
    print(f.newlines, repr(f.read()), f.newlines)
