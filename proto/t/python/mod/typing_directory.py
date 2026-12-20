# SPDX-License-Identifier: MIT
from typing import Annotated, List, Union
for alias in (List[int], Union[int, str], Annotated[str, "hint"]):
    print(sorted(set(dir(alias)) & {"__args__", "__parameters__", "__origin__", "__metadata__"}))
