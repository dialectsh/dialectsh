# SPDX-License-Identifier: MIT
import gc, os, tempfile, warnings
with tempfile.TemporaryDirectory() as root:
    with warnings.catch_warnings(record=True) as seen:
        warnings.simplefilter('always')
        list(os.scandir(root))
        os.scandir(root).close()
        os.scandir(root)
        gc.collect()
        print([w.category.__name__ for w in seen])
