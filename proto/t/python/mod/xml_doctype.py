# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET
class Reader:
    def doctype(self, *args):
        print(args)
p = ET.XMLParser(target=Reader())
p.feed("""<!DOCTYPE root PUBLIC 'name' "sample.dtd" [<!ENTITY x "]">]><root/>""")
p.close()
print(ET.XML("<!DOCTYPE a SYSTEM 'local.dtd'><a/>").tag)
