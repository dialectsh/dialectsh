# SPDX-License-Identifier: MIT
import shlex
s = shlex.shlex("a|b", "base", punctuation_chars=True)
s.push_source("first", "child")
print(s.error_leader(), list(s), s.infile)
