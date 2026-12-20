# SPDX-License-Identifier: MIT
import io, gzip
class Capture(io.BytesIO):
    def close(self):
        print(self.getvalue())
        super().close()
with Capture(b'hi') as s:
    print(s.read())
print(gzip.READ, gzip.WRITE, io.DEFAULT_BUFFER_SIZE)
