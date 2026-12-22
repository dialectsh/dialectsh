# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET
import copy

root = ET.Element("root")
class More(ET.Element):
    def __deepcopy__(self, memo):
        root.append(ET.Element("extra"))
        return self

root.append(More("a"))
print([child.tag for child in copy.deepcopy(root)])
