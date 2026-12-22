# SPDX-License-Identifier: MIT
import _json, json

def quote(value):
    return '"' + value.upper() + '"'

encode = _json.make_encoder({}, str, quote, None, ":", ",", True, False, True)
print(encode({"message": "hello", "count": 2}, 0))
print(json.encoder.c_encode_basestring is _json.encode_basestring)
print(_json.scanstring('"word"', 1))
print(_json.make_scanner(json.JSONDecoder())("42,", 0))
markers = {}
def fallback(obj):
    print(markers[id(obj)] is obj)
    return 1

print(_json.make_encoder(markers, fallback, quote, None, ":", ",", False, False, True)(object(), 0))
print(markers)
