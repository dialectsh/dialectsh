# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET
for flag in ([], [1]):
    b = ET.TreeBuilder(insert_comments=flag, insert_pis=flag)
    p = ET.XMLParser(target=b)
    p.feed("<r>start<!--x-->a<?go now?>b<c/>tail</r>")
    print(ET.tostring(p.close(), encoding="unicode"))
print(ET.TreeBuilder(comment_factory=len).comment("abcd"))
