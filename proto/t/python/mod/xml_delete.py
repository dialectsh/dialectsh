# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

root = ET.XML("<r><a/><b/><c/><d/></r>")
del root[-1]
del root[::2]
print(ET.tostring(root))
