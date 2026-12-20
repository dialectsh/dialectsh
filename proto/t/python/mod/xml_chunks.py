# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

root = ET.XML("<r><x/></r>")
for enc in ("unicode", "utf-16"):
    chunks = ET.tostringlist(root, enc, xml_declaration=True)
    print(type(chunks).__name__, chunks[0][:0].join(chunks) == ET.tostring(root, enc, xml_declaration=True))
