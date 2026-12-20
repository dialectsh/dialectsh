# SPDX-License-Identifier: MIT
import io
import xml.etree.ElementTree as ET

source = '<a xmlns="urn:a"><b xmlns=""><c/></b><d/></a>'
print([x.tag for x in ET.XML(source).iter()])
print(list(ET.iterparse(io.StringIO(source), events=["start-ns", "end-ns"])))
