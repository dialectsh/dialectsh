# SPDX-License-Identifier: MIT
# Blanks beyond ASCII, dashes beside them, and max_lines with words that do not fit.
import textwrap

for text in ["\xa0", "a \xa0 b", "word\n\xa0\n\xa0", "one　two three", "a--\xa0b c--d", "x  ", "é-long", "éé-long-word", "a-b-c-d"]:
    print(ascii(text), [ascii(textwrap.wrap(text, width)) for width in (4, 9)])
print(ascii(textwrap.indent("a\n\xa0\n\n b\n　", "# ")))
for options in (dict(width=4, max_lines=1), dict(width=5, max_lines=1), dict(width=5, max_lines=1, break_long_words=False),
                dict(width=9, max_lines=2, placeholder="..."), dict(width=6, max_lines=2, subsequent_indent="  "),
                dict(width=9, max_lines=1, drop_whitespace=False)):
    for text in ("verylongword", "one two three four", "short  "):
        try:
            print(options, textwrap.wrap(text, **options))
        except ValueError as err:
            print(options, err)
