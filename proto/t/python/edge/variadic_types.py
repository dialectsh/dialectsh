# SPDX-License-Identifier: MIT
class Around[T, *Ts, U]:
    pass
class WithDefault[T, *Ts = *tuple[int, str]]:
    pass
class Only[*Ts = *tuple[int, str]]:
    pass
class Args[**P]:
    pass
class Tail[T, **P]:
    pass
class Template[T, **P = [str, int]]:
    pass
class Related[T, U = list[T]]:
    pass
class Double[T, U = T]:
    pass

type Pack[T, *Ts, U] = tuple[T, *Ts, U]
for t in [Around, WithDefault, Only, Args, Tail, Template, Related, Double, Pack.__value__]:
    print(t, t.__parameters__)
    for x in [(), int, (int, str), (int, str, bytes), [int, str], (int, [str]), (int, ...), ...]:
        try:
            print(x, t[x], t[x].__args__)
        except Exception as e:
            print(x, type(e).__name__)
