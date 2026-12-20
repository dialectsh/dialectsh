# SPDX-License-Identifier: MIT
import json
from json.decoder import JSONDecodeError, scanstring
print(json.JSONDecodeError is JSONDecodeError, scanstring('"ok"', 1))
print(json.encoder.encode_basestring_ascii('π'))
