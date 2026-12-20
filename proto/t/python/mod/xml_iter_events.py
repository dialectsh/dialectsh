# SPDX-License-Identifier: MIT
import io
import xml.etree.ElementTree as ET
it = ET.iterparse(io.BytesIO(b'<r><n/></r>'), ('start', 'end'), parser=ET.XMLParser())
print([(k, v.tag) for k, v in it], it.root.tag)
