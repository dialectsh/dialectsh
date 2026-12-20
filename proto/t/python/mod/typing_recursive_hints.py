# SPDX-License-Identifier: MIT
from typing import Annotated, List, Literal, Optional, get_type_hints

class Base:
    names: List[Annotated['str', 'tag']]

class Node(Base):
    child: Optional['Node']
    label: Literal['unresolved']

h = get_type_hints(Node)
print(h['child'] == Optional[Node], h['names'], h['label'])
print(get_type_hints(Node, include_extras=True)['names'])
