# SPDX-License-Identifier: MIT
"""Search boundaries, Unicode separators, trimming and padding."""


class Offset:
    def __init__(self, value):
        self.value = value

    def __index__(self):
        return self.value


class Text(str):
    def __str__(self):
        return "overridden"


def index_or_error(method, *args):
    try:
        return method(*args)
    except ValueError as exc:
        return str(exc)


s = "😀aaéaé\0" + chr(0xd800)
for begin, end in [(None, None), (0, 0), (1, -1), (-2, -3), (3, 5), (8, 8),
                   (9, None), (-10**90, 10**90), (10**90, None), (Offset(-8), Offset(5))]:
    for needle in ["", "aé", "é", "😀", chr(0xd800), Text("a")]:
        args = (needle, begin, end)
        print(s.find(*args), s.rfind(*args), s.count(*args),
              index_or_error(s.index, *args), index_or_error(s.rindex, *args),
              s.startswith(*args), s.endswith(*args))

print(str.startswith(s, (Text("😀"), 0), None, -1))
print(s.endswith((Text("z"), chr(0xd800), None), -1, None))
print(str.count("aaaaa", "aa"), "aaaaa".rindex("aa"))
for sep in ["aa", "é", ":", ".*", "\0", Text("😀")]:
    value = "aaaé😀.*\0é😀aaa"
    print(value.partition(sep), value.rpartition(sep))
    for limit in [-1, 0, 1, 2]:
        print(value.split(sep, limit), value.rsplit(maxsplit=limit, sep=sep))

for value in ["", "   ", "a  b  c", "  a\xa0b\u3000c\x1c", "\t😀\u2007é\u2028"]:
    for limit in [-5, 0, 1, 2, 4]:
        print(value.split(None, Offset(limit)), value.rsplit(maxsplit=limit))
    print([value.strip(), value.lstrip(None), value.rstrip()])

for affix in ["", "aa", "😀a", "a😀", Text("😀")]:
    value = "😀aaa😀"
    print([value.removeprefix(affix), value.removesuffix(affix),
           value.strip(affix), value.lstrip(affix), value.rstrip(affix)])

for value in ["", "é", "+é", "-😀", "a\u0301", chr(0xdc80)]:
    for size in [-1, 1, 4, 5]:
        width = Offset(size)
        print([value.center(width, Text("😀")), value.ljust(width),
               value.rjust(width, "\0"), value.zfill(width)])
for size in [-1, 0, 1, 4, 8]:
    print(repr("é\t😀\t\t-\r\t\n\t\u2028\t".expandtabs(tabsize=Offset(size))))

print(Text("/").join([Text("a"), Text("b")]))
print(Text("aa").replace(Text("a"), Text("é"), count=1))
print(s.replace("", ":", count=3).endswith(chr(0xd800)))
