# SPDX-License-Identifier: MIT
for text, base in [("  +1__0 ", 10), ("0xg", 0), ("01", 0), ("0b2", 2),
                   (b"\xff", 16), ("", 8), ("β" * 210, 10), ("1", 37)]:
    try:
        int(text, base)
    except ValueError as exc:
        print(exc.args)
