# SPDX-License-Identifier: MIT
from xml.etree import ElementTree as ET

root = ET.fromstring("<a><b>hello</b><c/></a>")
print(root.get("key", default=0), root.findtext(path="b", default=""))
print([e.tag for e in root.iter(tag="c")])
print(root.find(path="b", namespaces=None).text)
for arg in ([], "", None):
    try:
        ET.Element("item", attrib=arg)
    except TypeError:
        print("bad attributes")
print(ET.Element("row", {"index": "2"}).get("index"))
