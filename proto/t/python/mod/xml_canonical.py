# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET
from io import BytesIO, StringIO

data = b'<a xmlns:q="urn:q" z="1" a="2"><!--x--><q:b> q:c </q:b></a>'
print(ET.canonicalize(data, with_comments=[1], strip_text=True, rewrite_prefixes=True,
                      qname_aware_tags={'{urn:q}b'}))
out = StringIO()
print(ET.canonicalize(from_file=BytesIO(data), out=out, exclude_attrs={'a'}, exclude_tags={'{urn:q}b'}))
print(out.getvalue())
