# SPDX-License-Identifier: MIT
from xml.etree import ElementTree as ET

r = ET.XML('<r xmlns:p="urn:one"><p:x a="a/b">1</p:x><x>2</x><x>3</x></r>')
print(r.findtext("p:x[@a='a/b']", namespaces={"p": "urn:one"}))
print([e.text for e in r.findall("{*}x[.!='2']")])
print(r.findtext("x[last()-1]"), len(r.findall("x/..")))
print(r.findtext("{}x[2]"), r.find("x[.='2']/..") is r)
for path in ("/x", "x[0]", "x[last()+1]"):
    try:
        r.find(path)
    except SyntaxError:
        print("invalid", path)
