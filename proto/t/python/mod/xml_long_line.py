# SPDX-License-Identifier: MIT
import xml.etree.ElementTree as ET

try:
    ET.XML("<r>" + "z" * 100000 + "<</r>")
except ET.ParseError as exc:
    print(exc.position)
