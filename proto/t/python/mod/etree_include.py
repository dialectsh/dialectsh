# SPDX-License-Identifier: MIT
from xml.etree import ElementInclude as xi, ElementTree as et

def loader(href, mode, encoding=None):
    if mode == 'text':
        return 'more'
    return et.Element('part', name=href)

def document():
    root = et.Element('book')
    et.SubElement(root, xi.XINCLUDE_INCLUDE, href='intro')
    et.SubElement(root, xi.XINCLUDE_INCLUDE, href='notes', parse='text').tail = '!'
    return root

root = document()
xi.include(root, loader, base_url='lib/index')
print(et.tostring(root, encoding='unicode'))
try:
    xi.include(document(), loader, max_depth=0)
except xi.LimitedRecursiveIncludeError:
    print('depth limit')
