# SPDX-License-Identifier: MIT
import json


class Mapping(dict):
    def items(self):
        return iter([("z", False), ("a", 3)])


for sort in False, True:
    print(json.dumps([Mapping(), Mapping(x=1)], sort_keys=sort))


class Invalid(dict):
    def items(self):
        return [[1, 2]]


try:
    json.dumps(Invalid(x=1))
except ValueError as exc:
    print(exc)

for text, start in [('é☃x"', 2), ('abc"', 0), ('"é\\n"', 1), ('"x', 1)]:
    try:
        print(json.decoder.scanstring(text, start))
    except json.JSONDecodeError as exc:
        print(exc.pos)
