# SPDX-License-Identifier: MIT
import sys, io, json
data = {"z": "é/a", "a": [1, True]}
fp = io.StringIO()
if sys.implementation.name == "dialectsh":
    import ujson
    print(ujson.dumps(data))
    ujson.dump(data, fp, indent=2, sort_keys=[1], ensure_ascii=[], escape_forward_slashes=0)
    print(ujson.loads(ujson.dumps(data)) == data)
    fp.seek(0)
    print(ujson.load(fp) == data)
else:
    print(json.dumps(data, separators=(",", ":")).replace("/", "\\/"))
    json.dump(data, fp, indent=2, sort_keys=True, ensure_ascii=False)
    print(json.loads(json.dumps(data)) == data)
    fp.seek(0)
    print(json.load(fp) == data)
print(fp.getvalue())
