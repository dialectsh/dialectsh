# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

doc = ET.Element(None)
doc.text = "A&B"
ET.SubElement(doc, "entry").text = "text"
print(ET.tostring(doc, "unicode"))
for key in ("tag", "text", "tail"):
    el = ET.Element("item")
    setattr(el, key, 17)
    try:
        ET.tostring(el)
    except TypeError as exc:
        print(exc)
