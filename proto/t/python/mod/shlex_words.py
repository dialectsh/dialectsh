# SPDX-License-Identifier: MIT
import shlex
words = ["", "a'b", "a b", "a#b", "é", "a/b+=@:%", "x\ny"]
print(shlex.join(words))
print(shlex.split(shlex.join(words)))
print(shlex.split('a#b\nc "x#y" #end', comments=True))
print(shlex.split('a "b c" d', posix=False))
print(shlex.split(r'''a\ b "a\$x" 'foo'bar'''))
for s in ["'", "x\\"]:
    try:
        shlex.split(s)
    except ValueError as e:
        print(e)
lex = shlex.shlex('a.b && "x y"|cat', posix=True, punctuation_chars=True)
print(lex.get_token())
lex.push_token('again')
print(list(lex), lex.get_token())
