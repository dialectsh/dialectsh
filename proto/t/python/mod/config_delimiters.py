# SPDX-License-Identifier: MIT
import configparser
p = configparser.ConfigParser(delimiters=('=>','🐈'), inline_comment_prefixes=('//',))
p.read_string('[s]\na 🐈 x=y // note\nb=>https://example.com')
print(p.items('s'))
