# SPDX-License-Identifier: MIT
import io
for stream in (io.StringIO(), io.BytesIO(), io.IOBase()):
    print(isinstance(stream, io.IOBase), isinstance(stream, io.TextIOBase),
          isinstance(stream, io.BufferedIOBase), stream.closed)
    stream.close()
    print(stream.closed)
print(issubclass(io.FileIO, io.RawIOBase), issubclass(io.FileIO, io.BufferedIOBase))
