# SPDX-License-Identifier: MIT
import importlib.util
import zipimport
print(importlib.util.find_spec("sys").name)
print(importlib.util.find_spec("_missing_sample_"))
try:
    zipimport.zipimporter("/missing_sample/path")
except zipimport.ZipImportError as exc:
    print(isinstance(exc, ImportError))
