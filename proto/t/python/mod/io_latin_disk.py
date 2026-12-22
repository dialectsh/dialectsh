# SPDX-License-Identifier: MIT
import tempfile
from pathlib import Path

with tempfile.TemporaryDirectory() as folder:
    file = Path(folder) / 'text'
    print(file.write_text('é£\nÿ', encoding='latin-1'))
    print(file.read_bytes())
    with file.open(encoding='iso-8859-1') as stream:
        print(stream.read(1), repr(stream.readline()), stream.read())
    print(file.read_text(encoding='latin1'))
