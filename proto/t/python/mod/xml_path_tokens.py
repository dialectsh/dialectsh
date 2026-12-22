# SPDX-License-Identifier: MIT
from xml.etree.ElementPath import xpath_tokenizer

ns = {"": "default", "x": "item"}
print(list(xpath_tokenizer(".//x:line[@key='foo/bar']/name", ns)))
print(list(xpath_tokenizer("{http://host/path}*/../*")))
