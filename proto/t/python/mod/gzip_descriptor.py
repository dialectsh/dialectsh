# SPDX-License-Identifier: MIT
import gzip, os, tempfile, warnings
with tempfile.TemporaryDirectory() as d:
    name = d + "/log"
    for mode, flags in [("xb", os.O_CREAT | os.O_EXCL), ("ab", os.O_APPEND)]:
        with os.fdopen(os.open(name, os.O_WRONLY | flags), mode) as f:
            with warnings.catch_warnings(record=True) as seen:
                warnings.simplefilter("always")
                with gzip.GzipFile(fileobj=f) as g:
                    print(g.name == "", g.mode, seen[0].category.__name__)
                    g.write(b"abc")
    with gzip.open(name) as g:
        print(g.seek(2, whence=1), g.read())
