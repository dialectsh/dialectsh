# SPDX-License-Identifier: MIT
from typing import Annotated, TypeVar, TypeVarTuple, Unpack
T = TypeVar('T')
Ts = TypeVarTuple('Ts')
A = Annotated[T, 'outer']
print(A[Annotated[int, 'inner']].__metadata__)
for f in [lambda: Annotated[int], lambda: Annotated(), lambda: Annotated[*Ts, 'bad'], lambda: Annotated[Unpack[Ts], 'bad']]:
    try:
        f()
    except TypeError as e:
        print(e)
