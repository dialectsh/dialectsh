# SPDX-License-Identifier: MIT
# The text around variables stays: before, between and after them, and all of it when there is none.
import os, shutil, tempfile
from os.path import expandvars

os.environ.update({"FOO": "bar", "EMPTY": "", "LOOP": "x$FOO/${FOO}", "a b": "space", "UTF": "été", "RAW": "r\udcff"})
os.environ.pop("NOPE_Q", None)
cases = """plain|$FOO|$FOO/x|${FOO}/x|a$FOO|a/$FOO/b/${FOO}c|$FOO-$FOO-z|$FOO$FOO|$EMPTY|$EMPTY/x|a${EMPTY}b
$NOPE_Q|$NOPE_Q/x|${NOPE_Q}/x|a/${NOPE_Q}-$FOO-z|$|$/x|a$|$$|$$FOO|$$$FOO$|$-x|$ FOO|cost: 5$ or $FOO.
${|a${b|${FOO|$FOO/${FOO|${FOO$FOO|${}|a${}b|$FOO}|{$FOO}|${$FOO}|${a b}!|${ FOO}|$FOO_x|$1$FOO
$LOOP|<$LOOP>|$UTF|$UTF/x|é$FOOé|$é|$FOO漢|${é}x|漢$NOPE_Q漢|~/$FOO|$FOO\\$FOO|\\$FOO/x""".replace("\n", "|").split("|")
for text in cases + ["", "a\nb$FOO\nc\n", "$FOO\0x"]:
    got = expandvars(text)
    print(ascii(text), ascii(got), expandvars(os.fsencode(text)) == os.fsencode(got))
print(ascii(expandvars("<$RAW>")), expandvars(b"<$RAW>\xff$FOO\xfe"), ascii(os.environ["RAW"]))
print(expandvars(path="$FOO/x"))


class Path:
    def __fspath__(self):
        return "$FOO/x"


print(expandvars(Path()))
top = tempfile.mkdtemp()
os.environ["KEEP"] = top
os.mkdir(expandvars("$KEEP/cache"))
shutil.rmtree(expandvars("$KEEP/cache"))
print(os.path.exists(top), os.listdir(top))
os.rmdir(top)
