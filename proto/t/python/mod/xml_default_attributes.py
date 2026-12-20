# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

xml = """<!DOCTYPE r [
<!ATTLIST child xml:lang CDATA 'en'>
]><r><child/><child xml:lang="fr"/></r>"""
for node in ET.fromstring(xml):
    print(node.attrib)
