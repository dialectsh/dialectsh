# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

root = ET.XML("<élément règle='un'/>")
print(root.tag, root.get("règle"))
