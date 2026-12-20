# SPDX-License-Identifier: MIT
import pickle
from typing import Annotated, List, Literal, NewType, Optional, Union

print(NewType.__module__)
for form in List[int], Annotated[str, "key"], Literal[True], Optional[int], Union[int, str]:
    print(form.__name__, form.__qualname__, form.__module__, pickle.loads(pickle.dumps(form)) is form)
print(Literal[1] is Literal[True])
print(Annotated[str, []] is Annotated[str, []])
