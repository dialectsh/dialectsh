# SPDX-License-Identifier: MIT
from xml.etree import ElementTree as ET
import xml.parsers.expat.errors as errors

for data in ("plain", "<r>\nç&bad;</r>", "<a><</a>", "<a><b></c>"):
    try:
        ET.XML(data)
    except ET.ParseError as exc:
        print(exc.code, exc.position, errors.messages[exc.code])
parser = ET.XMLParser()
parser.feed("<entry>line\n")
try:
    parser.feed("</record>")
except ET.ParseError as exc:
    print(exc.code, exc.position)
