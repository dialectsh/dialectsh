# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

xml = """<!DOCTYPE p [
<!ENTITY greeting "Hi">
<!ATTLIST p words NMTOKENS #IMPLIED>
]><p words=" one   two  ">&greeting;!</p>"""
e = ET.fromstring(xml)
print(e.get('words'), e.text)
