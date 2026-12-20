# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET, io
doc='<r><a x="1">é&amp;<b/>tail</a><a x="2"/></r>'
root=ET.fromstring(doc)
print(root[0].tag,list(root.itertext()),[e.tag for e in root.iter()])
print(root.find(".//a[@x='2']").items(),len(root.findall('a')))
ET.SubElement(root,'c',id='3').text='ok>'
print(ET.tostring(root))
f=io.BytesIO()
ET.ElementTree(root).write(f,encoding='utf-8',xml_declaration=[1])
print(f.getvalue())
print([(k,e.tag) for k,e in ET.iterparse(io.StringIO(doc),('start','end'))])
print(ET.parse(io.BytesIO(f.getvalue())).getroot().findtext('a'))
print(ET.tostring(ET.Element('item',attrib={'x':'x'}), encoding='unicode',short_empty_elements=[]))
