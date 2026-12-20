# SPDX-License-Identifier: MIT
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from importlib import metadata as m
with TemporaryDirectory() as root:
    d = Path(root) / "w_demo-1.2.dist-info"
    d.mkdir()
    (d / "METADATA").write_text("Name: W-Demo\nVersion: 1.2\nSummary: Test\n\n")
    (d / "entry_points.txt").write_text("[w.demo]\nhello = sys:version_info\n")
    sys.path.insert(0,root)
    print(m.version("w.demo"), m.distribution("W_DEMO").metadata["summary"])
    eps = m.entry_points(group="w.demo")
    print(len(eps), eps.names, eps["hello"].load().major)
    for ep in eps.select(name="hello"):
        print(ep.name, ep.module, ep.attr, ep.dist.version)
    try: m.version("w-definitely-absent")
    except m.PackageNotFoundError as e: print(e.name, str(e))
