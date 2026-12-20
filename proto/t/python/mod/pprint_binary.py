# SPDX-License-Identifier: MIT
import pprint
for x in [b"1234567890", bytearray(range(11)), [b"longer string"]]:
    print(pprint.pformat(x, width=12))
