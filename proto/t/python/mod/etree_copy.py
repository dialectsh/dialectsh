# SPDX-License-Identifier: MIT
import copy, pickle
from xml.etree import ElementTree as ET

root = ET.Element('root', mode='a')
child = root.makeelement('item', {'n': '1'})
root.extend([child, child])
for value in (copy.copy(root), copy.deepcopy(root), pickle.loads(pickle.dumps(root))):
    print(value.tag, value.attrib is root.attrib, value[0] is child, value[0] is value[1])
    value.remove(value[0])
    print(len(value), len(root))
