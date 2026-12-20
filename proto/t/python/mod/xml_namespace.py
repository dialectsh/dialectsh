# SPDX-License-Identifier: MIT
from xml.etree import ElementTree as ET, ElementPath

ET.register_namespace('ex', 'urn:ex')
print(ET.tostring(ET.Element('{urn:ex}doc'), encoding='unicode'))
root = ET.fromstring('<root><name>A</name></root>')
print(ElementPath.findtext(root, './name'))
