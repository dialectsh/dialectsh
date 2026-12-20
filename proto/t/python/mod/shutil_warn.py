# SPDX-License-Identifier: MIT
import shutil, tempfile, warnings, os
with tempfile.TemporaryDirectory() as d:
    os.mkdir(d + "/empty")
    archive = shutil.make_archive(d + "/a", "tar", d + "/empty")
    with warnings.catch_warnings(record=True) as seen:
        warnings.simplefilter("always", DeprecationWarning)
        shutil.unpack_archive(archive, d + "/out")
        print([w.category.__name__ for w in seen])
