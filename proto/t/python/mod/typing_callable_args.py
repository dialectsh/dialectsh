# SPDX-License-Identifier: MIT
import collections.abc
from typing import Callable, get_args, get_type_hints

for form in Callable, collections.abc.Callable:
    params = [int, str]
    alias = form[params, bool]
    params.clear()
    print(alias, alias.__args__, get_args(alias))
    print(len({alias, form[[int, str], bool]}), form[[], int].__args__)
    try:
        form[int]
    except TypeError:
        print("arity")

def apply(fn: Callable[["int"], str]): pass
print(get_type_hints(apply))
