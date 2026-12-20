# SPDX-License-Identifier: MIT
import textwrap as t
assert t.wrap("one two three", 7) == ["one two", "three"]
assert t.fill("abcdef", 3) == "abc\ndef"
assert t.TextWrapper(width=4, subsequent_indent=" ").wrap("a b cc") == ["a b"," cc"]
assert t.shorten("a b c d e f", 8) == "a [...]"
assert t.dedent("  x\n    y\n") == "x\n  y\n"
assert t.indent("a\n\nb", ">") == ">a\n\n>b"
print("ok")
