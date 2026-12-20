# SPDX-License-Identifier: MIT
"""Small deterministic source programs for differential language tests."""
from random import Random
from textwrap import dedent


def arithmetic(rng):
    a, b = rng.randint(-400, 400), rng.randint(1, 25) * rng.choice((-1, 1))
    return f"""
        a, b = {a}, {b}
        print(a + b, a - b, a * b, a // b, a % b, (a % b) + (a // b) * b)
        print(a & b, a | b, a ^ b, ~a, a >> 3, b << 5)
    """


def limits(rng):
    lower = -(2**63)
    upper = 2**63 - 1
    delta = rng.randrange(1, 128)
    return f"""
        lo, hi = {lower}, {upper}
        d = {delta}
        print(lo + d, hi - d, lo // 3, lo % 3, hi >> 30, lo >> 63)
        print((-2) ** 63, 1 << 62, (hi - d) < hi, (lo + d) > lo)
        print(lo - d, hi + d, (lo - d) + d, (hi + d) - d)
        a, b = 13 ** d + lo, (1 << (d + 60)) - d
        print(a * b, divmod(a, -b), divmod(b, a), a / b, hash(a))
        print(a & b, a | b, a ^ b, (~b) >> d, hex(-b), pow(a, d, b))
    """


def floating(rng):
    value = rng.randint(-100, 100) / 8
    divisor = rng.choice((-2.0, -0.5, 0.5, 2.0))
    return f"""
        a, b = {value}, {divisor}
        print(a + b, a * b, a / b, a // b, a % b)
        print(f"{{a:.3f}} {{b:+.2f}}")
    """


def truth(rng):
    left, right = rng.choice(("", "value", 0, 3, None, False)), rng.choice(([], [2], (1,), True))
    return f"""
        def side(value):
            print("side", value)
            return value
        a, b = {left!r}, {right!r}
        print(a or side(b), a and side(b), not a, not b)
        print("left" if a else "right", 0 < side(2) <= 2)
    """


def unicode(rng):
    value = rng.choice(("é橋🙂", "πßÇ", "é🙂", "🧪λé"))
    return f"""
        s = {value!r}
        print(len(s), s[0], s[-1], s[::-1], s[1:] + s[:1], s[::2])
        print(f"{{s!a}}", f"{{s:*>6s}}", s[0] in s)
    """


def slices(rng):
    values = [rng.randrange(10) for _ in range(rng.randrange(4, 9))]
    return f"""
        xs = {values!r}
        print(xs[1:-1], xs[::-2], xs[-99:2], xs[100:0:-2])
        seq = ("first", "middle", "last")
        print(seq[:2], seq[-2:], seq[::2])
    """


def unpack(rng):
    values = [rng.randrange(10) for _ in range(rng.randrange(3, 8))]
    return f"""
        a, *middle, b = {values!r}
        out = [a, *middle, b]
        a, b = b, a
        print(a, b, middle, out, (a, *middle, b))
    """


def mappings(rng):
    a, b, c = rng.sample(range(-9, 10), 3)
    return f"""
        d = {{"a": {a}, "b": {b}}}
        d["a"] += {c}
        del d["b"]
        d["c"] = {b}
        d["b"] = {c}
        print(d, d["a"], "c" in d, "missing" not in d)
        print({{"x": 0, **d, "a": 12}})
    """


def comprehensions(rng):
    bound = rng.randrange(4, 10)
    modulus = rng.randrange(2, 5)
    return f"""
        x = "outside"
        print([x * x for x in range({bound}) if x % {modulus}])
        print({{x: x + y for x in range(3) for y in range(x + 1)}})
        seen = {{x % {modulus} for x in range({bound})}}
        print(len(seen), 0 in seen, {modulus} in seen, x)
        print(sum(x - 1 for x in range({bound})))
    """


def binding(rng):
    a, b, c = rng.sample(range(-12, 12), 3)
    return f"""
        def f(a, /, b={b}, *tail, mark={c}, **rest):
            print(a, b, tail, mark, rest)
        f({a})
        f(*({a}, 1, 2, 3), **{{"tag": "x", "mark": 4}})
        f({a}, b=5, a=6)
    """


def closures(rng):
    base, delta = rng.randint(-10, 10), rng.randint(1, 5)
    return f"""
        def outer(base):
            n = base
            def change(amount):
                nonlocal n
                n += amount
                return n
            def read():
                return n, base
            return change, read
        change, read = outer({base})
        other, other_read = outer(9)
        print(read(), change({delta}), other(-1), read(), other_read())
    """


def loops(rng):
    bound, target = rng.randrange(3, 9), rng.randrange(0, 9)
    return f"""
        out = []
        for i in range({bound}):
            if i == {target}:
                break
            if i % 2:
                continue
            out.append(i)
        else:
            out.append(-1)
        p = {bound}
        while p > 0:
            p -= 3
        else:
            out.append(p)
        print(out)
    """


def cleanup(rng):
    a, b = rng.sample(range(-10, 10), 2)
    return f"""
        def f(x):
            try:
                if x:
                    raise ValueError(x)
                return {a}
            except ValueError:
                return {b}
            finally:
                print("finally", x)
        print(f(0), f(1))
    """


def handled(rng):
    branch = rng.randrange(3)
    return f"""
        try:
            if {branch} == 0:
                x = [1][3]
            elif {branch} == 1:
                x = {{"here": 2}}["missing"]
            else:
                x = 1 // 0
        except (IndexError, KeyError):
            print("lookup")
        except ZeroDivisionError:
            print("zero")
        else:
            print("unexpected", x)
    """


def raised(rng):
    name = rng.choice(("ValueError", "TypeError", "IndexError"))
    return f"""
        print("before", {rng.randrange(20)})
        raise {name}("generated")
    """


def generators(rng):
    start = rng.randint(-10, 10)
    return f"""
        def gen(a):
            yield a
            yield a + 1
            yield a + 2
        g = gen({start})
        print(next(g), next(g))
        print([x * 2 for x in g], next(g, "done"))
    """


def objects(rng):
    start = rng.randint(-10, 10)
    return f"""
        class Box:
            def __init__(self, value):
                self.value = value
            def add(self, n=2):
                self.value += n
                return self.value
            def __len__(self):
                return self.value
        box = Box({start + 10})
        alias = box
        print(box.add(), alias.add(n=3), len(box), alias is box, bool(box))
    """


def reflection(rng):
    left, right = rng.randint(-10, 10), rng.randint(-10, 10)
    return f"""
        class Left:
            def __add__(self, other):
                return NotImplemented
        class Right:
            def __radd__(self, other):
                return {left} - {right}
        print(Left() + Right())
    """


TEMPLATES = (
    arithmetic, limits, floating, truth, unicode, slices, unpack, mappings,
    comprehensions, binding, closures, loops, cleanup, handled, raised,
    generators, objects, reflection,
)


def cases(count, seed):
    """Yield exactly count named programs, with each full round covering all templates."""
    if count < 0:
        raise ValueError("count must be nonnegative")
    rng = Random(seed)
    order = []
    for index in range(count):
        if not order:
            order = list(TEMPLATES)
            rng.shuffle(order)
        template = order.pop()
        source = dedent(template(rng)).strip() + "\n"
        yield f"generated_{index:05d}_{template.__name__}", source
