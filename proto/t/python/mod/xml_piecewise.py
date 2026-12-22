# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

doc = ET.fromstringlist(iter(["<r>", "<ch", "ild/>", "</r>"]))
print(ET.tostring(doc))
r, ids = ET.XMLID('<root><a id="k"/><b id="k"/></root>')
print(ids["k"] is r[1], ET.VERSION, "XMLID" in ET.__all__)
print(ET.fromstring("<r/>", parser=ET.XMLParser()).tag)
