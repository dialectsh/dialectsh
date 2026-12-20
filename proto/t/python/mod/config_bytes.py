# SPDX-License-Identifier: MIT
import configparser
import tempfile

with tempfile.NamedTemporaryFile() as f:
    f.write(b"[sample]\nkey = yes\n")
    f.flush()
    path = f.name.encode()
    parser = configparser.ConfigParser()
    print(parser.read(path) == [path], parser["sample"]["key"])
