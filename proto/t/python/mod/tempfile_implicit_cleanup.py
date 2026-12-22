# SPDX-License-Identifier: MIT
import gc, os, tempfile, warnings
with warnings.catch_warnings(record=True) as messages:
    warnings.simplefilter('always')
    d = tempfile.TemporaryDirectory()
    path = d.name
    del d
    gc.collect()
    print(os.path.exists(path), [m.category.__name__ for m in messages])
