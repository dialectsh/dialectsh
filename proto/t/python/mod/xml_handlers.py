# SPDX-License-Identifier: MIT
from xml.parsers import expat
import xml.etree.ElementTree as ET
p = expat.ParserCreate()
p.StartElementHandler = print
p.CharacterDataHandler = print
p.EndElementHandler = print
p.Parse('<a id="1">ok</a>', True)
p = ET.XMLParser()
p.feed('<a>')
p.feed('ok</a>')
print(p.close().text)
