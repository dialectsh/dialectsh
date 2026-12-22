# SPDX-License-Identifier: MIT
from xml.etree import ElementTree as ET

print(ET.XML('<!DOCTYPE x [<!ENTITY n "&#x3B1;">]><x>&n;</x>').text)
data = '<!DOCTYPE x SYSTEM "names.dtd"><x>&fruit;</x>'
p = ET.XMLParser()
p.entity["fruit"] = "apple"
p.feed(data)
print(p.close().text)
try:
    ET.XML(data)
except ET.ParseError as exc:
    print(exc)
