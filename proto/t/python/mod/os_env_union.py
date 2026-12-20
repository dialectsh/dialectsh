# SPDX-License-Identifier: MIT
import os
key = "LT_ENV_DEMO"
os.environ |= [(key, "abc")]
print((os.environ | {key:"new"})[key], ({key:"new"} | os.environ)[key])
print(os.environ == os.environ.copy())
it = iter(os.environ.items())
next(it)
os.environ["LT_ENV_MORE"] = "value"
print(len(next(it)))
