# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

root = ET.XML('<r xmlns="urn:x" xmlns:p="urn:y"><c p:t="1"/></r>')
print(ET.tostring(root))
print(ET.tostring(root, encoding="unicode", default_namespace="urn:x"))
