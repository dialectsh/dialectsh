# SPDX-License-Identifier: MIT
from abc import ABC, get_cache_token
from functools import singledispatch

class Renderable(ABC): pass
class Shape: pass

@singledispatch
def render(x):
    return "fallback"

render.register(Renderable, lambda x: "renderable")
print(render(Shape()))
before = get_cache_token()
Renderable.register(Shape)
print(before != get_cache_token(), render(Shape()))
before = get_cache_token()
Renderable.register(Shape)
print(before == get_cache_token())
render.register(Shape, lambda x: "shape")
print(render(Shape()))
