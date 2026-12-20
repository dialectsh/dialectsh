# SPDX-License-Identifier: MIT
import io


def read_closed():
    with io.StringIO("text") as f:
        print(f.read())
    f.readline()


read_closed()
