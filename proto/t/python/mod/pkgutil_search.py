# SPDX-License-Identifier: MIT
import pkgutil, sys
from tempfile import TemporaryDirectory
from pathlib import Path
with TemporaryDirectory() as root:
    pkg = Path(root) / "wtestpkg"
    pkg.mkdir()
    (pkg / "__init__.py").write_text("a = 3")
    (pkg / "leaf.py").write_text("x = 2")
    sys.path.insert(0,root)
    print([(x.name,x.ispkg) for x in pkgutil.walk_packages([root])])
    print(pkgutil.get_data("wtestpkg","leaf.py"), pkgutil.resolve_name("wtestpkg:a"))
    print(len(pkgutil.extend_path([], "wtestpkg")))
