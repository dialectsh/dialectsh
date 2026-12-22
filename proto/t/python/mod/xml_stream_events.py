# SPDX-License-Identifier: MIT
from io import BytesIO
from xml.etree import ElementTree as ET

file = BytesIO(b"<a><b/></a>bad")
it = ET.iterparse(file)
print(file.tell(), next(it)[1].tag, next(it)[1].tag)
try:
    next(it)
except ET.ParseError as exc:
    print(exc.position)
it = ET.iterparse(BytesIO(b"<a/>"))
root = list(it)[0][1]
print(root is it.root)
it = ET.iterparse(file)
it.close()
print(list(it), file.closed)
