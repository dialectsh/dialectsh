# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryDirectory() as root:
    saved = tempfile.tempdir
    tempfile.tempdir = os.fsencode(root)
    try:
        for kw in ({}, {'prefix':'abc'}, {'suffix':b'.b'}):
            print(type(tempfile.mkdtemp(**kw)).__name__)
    finally:
        tempfile.tempdir = saved
