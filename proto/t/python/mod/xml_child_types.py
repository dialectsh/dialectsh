# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET
from copy import deepcopy

class Child(ET.Element):
    def __deepcopy__(self, memo):
        return 2

root = ET.Element("root")
root.append(Child("valid"))
for op in (lambda: root.append(2), lambda: ET.ElementTree("bad"), lambda: deepcopy(root)):
    try:
        op()
    except TypeError:
        print("rejected", len(root))
try:
    root[:] = [None]
except TypeError:
    print(root[0].tag)
