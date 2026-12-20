# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

root = ET.XML("<p><br/><Style>a &gt; b</Style> &amp; c</p>")
root.tail = "!"
print(ET.tostring(root, encoding="unicode", method="html"))
print(ET.tostring(root, "utf-8", "text"))
