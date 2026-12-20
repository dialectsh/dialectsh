# SPDX-License-Identifier: MIT
"""Lexical forms that distinguish Python source from the generated Lua."""
numbers = (
    0x7f_ff, 0b1101_0101, 0o2_7, 1_000_000,
    1.25e-2, .5, 1., -9_223_372_036_854_775_808,
)
print(numbers)
print("left"  # implicit concatenation across a physical line
      "right", r"\u1234", "\x00\101\u03c0\U0001f600")
s = """alpha
   beta
gamma"""
print(repr(s))
width = 6
values = {"key": 42}
print(f"{values["key"] = :0{width}d}")
print(f"{{{f"{width}!"}}}")
print(f"{1 +  # replacement field spanning lines
         2}")
for i in range(2):
    if i == 0: print(i); continue
    print(i + \
          2)
