# SPDX-License-Identifier: MIT
import pickle, typing
class Missing:
    def __reduce__(self): return "absent"
try:
    pickle.dumps(Missing())
except pickle.PicklingError:
    print("unresolved")
for a in (list[str], typing.Dict[str, int], typing.Annotated[int, 42]):
    print(pickle.loads(pickle.dumps(a)) == a)
