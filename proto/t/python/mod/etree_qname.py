# SPDX-License-Identifier: MIT
from xml.etree import ElementTree as ET

tag = ET.QName('urn:book', 'title')
print(tag, repr(tag), tag == '{urn:book}title', tag < ET.QName('urn:book', 'volume'))
root = ET.Element(tag, {ET.QName('urn:a', 'kind'): ET.QName('urn:b', 'text')})
print(ET.tostring(root, encoding='unicode'))
