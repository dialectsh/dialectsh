# SPDX-License-Identifier: MIT
from xml.etree import ElementTree as ET

class Tracing(ET.TreeBuilder):
    def start_ns(self, prefix, uri):
        print("+", repr(prefix), uri)

    def end_ns(self, prefix):
        print("-", repr(prefix))

p = ET.XMLParser()
print(isinstance(p.target, ET.TreeBuilder))
p = ET.XMLParser(target=Tracing())
p.feed('<doc xmlns="urn:doc"><entry')
p.feed('/></doc>')
tree = ET.ElementTree(p.close())
print([e.tag for e in tree.iter()])
