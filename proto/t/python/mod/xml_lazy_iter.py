# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET
import warnings
import copy

root = ET.Element("root")
root.text = "a"
cursor = root.iter()
print(next(cursor).tag)
comment = ET.Comment("omit")
comment.tail = "b"
root.append(comment)
ET.SubElement(root, "row").text = "c"
print(next(cursor) is comment, next(cursor).tag, list(root.itertext()))
try:
    copy.copy(cursor)
except TypeError:
    print("cannot copy")
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    print(bool(root), bool(comment), len(seen))
