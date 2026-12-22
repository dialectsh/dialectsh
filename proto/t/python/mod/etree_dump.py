# SPDX-License-Identifier: MIT
from xml.etree import ElementTree as ET

tree = ET.ElementTree()
root = ET.Element('item', name='café')
tree._setroot(root)
print(ET.iselement(root), ET.iselement(tree))
ET.dump(tree)
root.tail = '\n'
ET.dump(root)
print('done')
print(repr(root).startswith("<Element 'item' at 0x"))
try:
    tree._setroot(None)
except TypeError:
    print(tree.getroot() is root)
