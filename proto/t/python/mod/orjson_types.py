# SPDX-License-Identifier: MIT
import sys, json, datetime, uuid, enum, dataclasses

@dataclasses.dataclass
class A:
    a: int

class E(enum.Enum):
    X = 3

obj = [A(1), E.X, uuid.UUID(int=0), datetime.datetime(2024, 1, 2), "é", {8}]
if sys.implementation.name == "dialectsh":
    import orjson as j
    data = j.dumps(obj, default=list, option=j.OPT_NAIVE_UTC | j.OPT_UTC_Z)
    print(data, j.loads(data)[0])
    print(j.dumps({"z": 0, "a": False}, option=j.OPT_INDENT_2 | j.OPT_SORT_KEYS))
    try:
        j.loads(b"{")
    except json.JSONDecodeError as e:
        print(isinstance(e, j.JSONDecodeError), e.pos)
else:
    expected = [dataclasses.asdict(obj[0]), E.X.value, str(obj[2]), obj[3].isoformat()+"Z", "é", [8]]
    data = json.dumps(expected, ensure_ascii=False, separators=(",", ":")).encode()
    print(data, json.loads(data)[0])
    print(json.dumps({"z": 0, "a": False}, indent=2, sort_keys=True).encode())
    try:
        json.loads(b"{")
    except json.JSONDecodeError as e:
        print(isinstance(e, json.JSONDecodeError), e.pos)

if sys.implementation.name == "dialectsh":
    assert j.loads(memoryview(b"1")) == 1
    assert j.loads(bytearray(b"false")) is False
    assert j.dumps({2: True}, option=j.OPT_NON_STR_KEYS | j.OPT_APPEND_NEWLINE) == b'{"2":true}\n'
    assert j.dumps(float("nan")) == b"null"
    try:
        j.dumps(2**54, option=j.OPT_STRICT_INTEGER)
        assert False
    except j.JSONEncodeError:
        pass
