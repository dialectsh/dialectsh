# SPDX-License-Identifier: MIT
from typing import Optional, TypeVarTuple, Unpack, get_args

Fields = TypeVarTuple("Fields")
args = get_args(Optional[Unpack[Fields]])
print(args[0] is Unpack[Fields], args[1] is type(None))
