# SPDX-License-Identifier: MIT
from unittest.mock import call, _Call

print(call() == (), call(4) == ((4,),), call(a=1) == ({'a': 1},))
print(call.find(2) == ('find', (2,)), call.find() == ('other',))
print(call(1).a().b == call(2).a().b, call(1).a == call(1).a)
print(_Call((), 'save')[0])
