# SPDX-License-Identifier: MIT
# Every name and number that HTML's character references know, in unescape and in HTMLParser's data and attributes.
import html
import html.entities as entities
from html.parser import HTMLParser
from zlib import crc32


def digest(values):
    return "%08x" % crc32(ascii(values).encode())


for name in entities.__all__:
    table = list(getattr(entities, name).items())
    print(name, len(table), digest(table), ascii(table[:4]))
print(entities.name2codepoint["lang"], ascii(html.unescape("&lang;")), entities.codepoint2name[0x20ac])

names = sorted({key.rstrip(";") for key in entities.html5})
letter = ""
for name in names + ["~"]:
    if name[0] != letter:
        if letter:
            print(letter, len(group), digest([html.unescape(text) for text in group]))
        letter, group = name[0], []
    group += [f"a&{name}{tail}b" for tail in (";", "", " ", "=", "1", "x;", ".", "\xe9;")] + [f"&{name}", f"&{name[:-1]};"]

print(ascii(html.unescape("J&uuml;rgen &auml; &Aring; &ccedil; &notit; &notin; &ampx &bogus; &Eacut; &NotEqualTilde;")))

numbers = [0, 1, 8, 9, 10, 11, 12, 13, 14, 31, 32, 126, *range(127, 162), 0xd7ff, 0xd800, 0xdfff, 0xe000, 0xfdcf, 0xfdd0,
           0xfdef, 0xfdf0, 0xfffd, 0xfffe, 0xffff, 0x10000, 0x1fffe, 0x1ffff, 0x10fffd, 0x10fffe, 0x110000, 10**12, 10**30]
for n in numbers:
    print(n, *(ascii(html.unescape(text)) for text in (f"&#{n};", f"&#{n}x", f"&#x{n:x};", f"&#X{n:X}g;", f"&#000{n};")))
for text in ("&#;", "&#x;", "&#xg;", "&", "&&amp;", "&;", "&a b;", "&Amp;", "&#-1;", "&#+5;", "&" + "a" * 40 + ";"):
    print(ascii(html.unescape(text)))


class Parser(HTMLParser):
    def __init__(self, **options):
        super().__init__(**options)
        self.seen = []

    def handle_starttag(self, tag, attrs):
        self.seen.append((tag, attrs))

    def handle_data(self, data):
        if self.seen and self.seen[-1][0] == "data":
            data = self.seen.pop()[1] + data
        self.seen.append(("data", data))

    def handle_entityref(self, name):
        self.seen.append(("entity", name))

    def handle_charref(self, name):
        self.seen.append(("char", name))


page = "".join(f'<p a="&{n};" b="x&{n}" c=&{n};y d="?q&{n}=1&{n}2" e=&{n}>&{n}; &{n} &{n}x &{n}</p>\n' for n in names[::3])
page += "".join(f'<p a="&#{n};" b=&#x{n:x}>&#{n}; &#x{n:x} &#{n}</p>\n' for n in numbers)
for options in ({}, {"convert_charrefs": False}):
    for size in (len(page), 4001, 17):
        parser = Parser(**options)
        for at in range(0, len(page), size):
            parser.feed(page[at:at + size])
        parser.close()
        print(options, size, len(parser.seen), digest(parser.seen), ascii(parser.seen[:3]))
