# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET
r = ET.fromstring("<r><a><x>1</x></a><a><x>2</x></a></r>")
print([x.text for x in r.findall(".//x[1]")])
