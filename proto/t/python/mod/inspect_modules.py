# SPDX-License-Identifier: MIT
import codecs
import inspect
import os

for obj in (codecs.encode, codecs.IncrementalDecoder, codecs.Codec.decode,
            codecs.Codec().decode, os.stat):
    print(inspect.signature(obj))

import re
print(inspect.signature(re.compile))
print(inspect.signature(re.compile("x").match))
