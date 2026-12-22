# SPDX-License-Identifier: MIT
from xml.parsers import expat

parser = expat.ParserCreate(namespace_separator="/")
parser.ordered_attributes = True
parser.StartNamespaceDeclHandler = print
parser.EndNamespaceDeclHandler = print
parser.StartElementHandler = print
parser.EndElementHandler = print
parser.XmlDeclHandler = print
parser.CharacterDataHandler = print
doc = '<?xml version="1.0"?><a xmlns="outer" xmlns:p="inner"><p:b z="1" p:y="2">𝄞</p:b></a>'
data = doc.encode("utf-16")
for i in range(0, len(data), 3):
    parser.Parse(data[i:i + 3], False)
parser.Parse(b"", True)

parser = expat.ParserCreate()
parser.buffer_size = 32
parser.CharacterDataHandler = print
parser.Parse("<a>£<b/>€</a>", True)
print(parser.buffer_text, parser.buffer_used)

parser = expat.ParserCreate()
data = bytearray(b"<r/>")
def resize(*args):
    data.clear()
parser.StartElementHandler = resize
try:
    parser.Parse(data, True)
except BufferError:
    print(parser.StartElementHandler is None)
data.clear()
print(len(data))

parser = expat.ParserCreate()
for doc in (b"<r><a></r>", b"<r/>"):
    try:
        parser.Parse(doc, True)
    except expat.ExpatError as err:
        print(err.code, err.lineno, parser.ErrorByteIndex == parser.CurrentByteIndex)

parser = expat.ParserCreate()
parser.CharacterDataHandler = print
parser.StartCdataSectionHandler = lambda: print("start")
parser.EndCdataSectionHandler = lambda: print("end")
parser.Parse("<a>Hi", False)
print(parser.CurrentByteIndex)
parser.Parse("<![CDATA[<]]></a>", True)
