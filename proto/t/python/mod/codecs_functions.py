# SPDX-License-Identifier: MIT
import codecs, inspect

for f in (codecs.encode, codecs.decode, codecs.namereplace_errors):
    print(f.__name__, f.__module__, inspect.isbuiltin(f), isinstance(f, type))
print(codecs.StreamReader.charbuffertype)
