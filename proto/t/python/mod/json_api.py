# SPDX-License-Identifier: MIT
import json, io
data = {"z": [True, False, None, 1e-7], "a": "😀"}
s = json.dumps(data, sort_keys=True, separators=(",",":"))
assert s == '{"a":"\\ud83d\\ude00","z":[true,false,null,1e-07]}'
assert json.loads(s) == data
assert json.loads('{"a":1,"a":2}', object_pairs_hook=list, parse_int=str) == [('a','1'),('a','2')]
assert json.JSONDecoder(parse_float=str).decode('1.20') == '1.20'
assert json.JSONEncoder(default=list).encode({3}) == '[3]'
f = io.StringIO()
json.dump(data, f, indent=2, ensure_ascii=False)
f.seek(0)
assert json.load(f, object_hook=lambda d: d["a"]) == "😀"
try:
    json.loads('["é",\n 2,]')
except json.JSONDecodeError as e:
    assert (e.msg,e.pos,e.lineno,e.colno) == ("Illegal trailing comma before end of array",8,2,3)
else:
    assert False
class Encoder(json.JSONEncoder):
    def default(self, obj):
        return sorted(obj)
assert json.dumps(obj={2,1}, cls=Encoder) == "[1, 2]"
assert json.JSONDecoder().raw_decode(' "é" !', 1) == ("é", 4)
assert "".join(json.JSONEncoder().iterencode([1.0, -0.0])) == "[1.0, -0.0]"
assert json.loads(s=b'\xef\xbb\xbftrue') is True
try:
    json.dumps(float("nan"),allow_nan=False)
except ValueError:
    pass
else:
    assert False
print("ok")
