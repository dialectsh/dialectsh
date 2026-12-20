# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

root = ET.Element("{http://www.w3.org/1999/xhtml}main")
ET.SubElement(root, "{http://purl.org/dc/elements/1.1/}title")
print(ET.tostring(root, encoding="unicode"))
