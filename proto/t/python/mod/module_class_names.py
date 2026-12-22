# SPDX-License-Identifier: MIT
# Classes of the standard library name their module, pickle by reference, and accept patching like CPython's.
import json, pickle, subprocess, tarfile, zipfile, collections, datetime, unittest.mock
print(repr(tarfile.TarFile), subprocess.CalledProcessError.__module__, zipfile.ZipFile.__name__)
try:
    json.loads("x")
except ValueError as exc:
    print(type(exc).__name__, type(exc).__module__.split(".")[0])
err = pickle.loads(pickle.dumps(subprocess.CalledProcessError(2, "cmd")))
print(type(err).__name__, err.returncode, err.cmd)
with unittest.mock.patch.object(tarfile.TarFile, "extraction_filter", staticmethod(tarfile.data_filter)):
    print(tarfile.TarFile.extraction_filter is tarfile.data_filter)
print(tarfile.TarFile.extraction_filter)
for cls in (collections.deque, datetime.date):
    try:
        cls.probe = 1
    except TypeError:
        print(cls.__name__, "immutable")
