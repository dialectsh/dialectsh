# SPDX-License-Identifier: MIT
import shlex, io
print(list(shlex.shlex("a§§b", punctuation_chars="§")))
stream = io.StringIO("ready")
try:
    shlex.shlex(stream, bad=True)
except TypeError:
    print(stream.tell())
