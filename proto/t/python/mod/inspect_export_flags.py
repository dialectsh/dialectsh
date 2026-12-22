# SPDX-License-Identifier: MIT
import inspect

def sample(*args, **kwargs):
    pass

for flag in ("CO_VARARGS", "CO_VARKEYWORDS", "CO_GENERATOR"):
    print(flag in inspect.__all__, bool(sample.__code__.co_flags & getattr(inspect, flag)))
print("getclasstree" in inspect.__all__, "_empty" in inspect.__all__)
