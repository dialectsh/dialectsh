# SPDX-License-Identifier: MIT
from collections.abc import Collection, Reversible, MappingView, Set
for view in ({}.keys(), {}.items(), {}.values()):
    print([issubclass(type(view), base) for base in (Collection, Reversible, MappingView)], isinstance(view, Set))
