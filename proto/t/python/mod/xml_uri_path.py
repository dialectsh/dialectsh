# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

root = ET.fromstring('<r xmlns="https://example.net/ns"><item><name>ok</name></item></r>')
print(root.findtext('{https://example.net/ns}item/{https://example.net/ns}name'))
