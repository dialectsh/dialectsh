# SPDX-License-Identifier: MIT
import configparser
p = configparser.ConfigParser(converters={'len': len})
p.read_string('[s]\nx=abc')
print(p.getlen('s','x'), p['s'].getlen('x'), p['s'].getlen('missing'))
