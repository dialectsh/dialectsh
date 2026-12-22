# SPDX-License-Identifier: MIT
import json

print(json.encoder.encode_basestring_ascii.__name__)
print(json.encoder.encode_basestring.__name__)
print(json.encoder.encode_basestring_ascii("π"))
