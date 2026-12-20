# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

root = ET.XML("<r><a>one<b/>two</a><c/></r>")
ET.indent(ET.ElementTree(root), space=" ", level=1)
print(ET.tostring(root))
ET.indent(root)
print(ET.tostring(root))
