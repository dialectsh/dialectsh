# SPDX-License-Identifier: MIT
import argparse, contextlib, io
class Capture(io.TextIOWrapper):
    def __init__(self):
        super().__init__(io.BufferedWriter(io.BytesIO()), encoding="utf-8")
with contextlib.redirect_stderr(Capture()) as err:
    try:
        argparse.ArgumentParser().exit(1, "oops")
    except SystemExit:
        err.flush()
print(err.buffer.raw.getvalue())
