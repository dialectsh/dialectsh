# SPDX-License-Identifier: MIT
class Owner:
    __slots__ = ("member",)

marker = object()
for attr, cls, name in [(object.__repr__, object, "__repr__"),
                        (Owner.member, Owner, "member"),
                        (dict.fromkeys, dict, "fromkeys")]:
    env = {"a": attr, "__builtins__": {"getattr": marker}}
    exec("r = a.__reduce__()", env)
    print(env["r"] == (marker, (cls, name)))
for it in [iter([1, 2]), reversed([1, 2])]:
    next(it)
    constructor, args, index = it.__reduce__()
    restored = constructor(*args)
    restored.__setstate__(index)
    print(list(restored))
