# SPDX-License-Identifier: MIT
match [1, 2]:
    case [first, *rest]:
        print(first, rest)


# Calls and annotations keep their meaning outside a match header.
def match(case):
    print("subject", case)
    return case


case = match
match(0)
match: object
x = "previous"
match [4, 2]:
    case [x, 0]:
        raise AssertionError
print(x)

match saved := case([0, (1, 2), 3]):
    case [x, [_, _], 5]:
        raise AssertionError
    case [x, (1, y), z] as whole if (total := x + y + z) > 5:
        raise AssertionError
    case [_, _, _]:
        print(saved is whole, x, y, z, total)

match 1, *range(2, 5), last := 6:
    case 1, *middle, 6:
        print(middle, last)
match (False,):
    case (case,):
        print(case)


class Tokens:
    start = "go"
    end = "end"


def classify(value):
    match value:
        case None | False | True:
            return "singleton"
        case 0 | -1.5 | -0x2 | "a" "b":
            return "literal"
        case Tokens.start | Tokens.end as word:
            return ("word", word)
        case [a, b, 0] | [b, a, 1]:
            return (a, b)
        case {"id": int(i), "data": [head, *tail], **extra}:
            return (i, head, tail, extra)
        case []:
            return "empty"
        case [*_, last] if last:
            return ("last", last)
        case [*_]:
            return "sequence"
        case {}:
            return "mapping"
        case other:
            return type(other).__name__


for value in (None, False, True, 0, 1, -1.5, -2, "ab", "go", "end", "abc",
              [2, 3, 0], [2, 3, 1], {"id": 4, "data": [False, 6], "x": None},
              (), range(4), [0], {"id": 4}, {1}, (x for x in [1])):
    print(classify(value))


def bind():
    x = "outside"
    def inner(seq):
        nonlocal x
        global exported
        match seq:
            case [x, exported, *tail]:
                return lambda: (x, tail)
    read = inner([1, 2, 3])
    print(read(), exported)
    inner([4, 5])
    print(read(), exported)


bind()
missing = 12


def local():
    match ():
        case [missing]:
            pass
    return missing


try:
    local()
except UnboundLocalError:
    print("local")


class Private:
    match [10]:
        case [__value]:
            item = __value


print(Private._Private__value, Private.item)


def generate(seq):
    for item in seq:
        try:
            match item:
                case 0: continue
                case 3: break
                case [x] if (yield x):
                    match x:
                        case n if n > 10: return n
                case _:
                    yield -1
        finally:
            print("finally", item)


g = generate([0, [8], 3])
print(next(g), g.send(False), next(g, "done"))
g = generate([[11]])
print(next(g))
try:
    g.send(True)
except StopIteration as stop:
    print("returned", stop.value)
