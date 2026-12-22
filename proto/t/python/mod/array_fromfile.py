# SPDX-License-Identifier: MIT
import array, io
a = array.array('H')
for data, count in [(b'abcd', 1), (b'ef', 2), (b'g', 1), (b'', -1)]:
    stream = io.BytesIO(data)
    try:
        a.fromfile(stream, count)
    except Exception as e:
        print(type(e).__name__)
    print(stream.tell(), a.tobytes())
