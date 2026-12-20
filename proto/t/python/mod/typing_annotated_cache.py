# SPDX-License-Identifier: MIT
from typing import Annotated

class Label(str): pass
plain = Annotated[int, "id"]
tagged = Annotated[int, Label("id")]
print(plain is tagged, type(tagged.__metadata__[0]).__name__)
