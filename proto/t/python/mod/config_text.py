# SPDX-License-Identifier: MIT
import configparser
import io

class Text(str):
    pass

p = configparser.ConfigParser(delimiters=(' ', '='))
p.read_string('[s]\na = b=c\nd e')
p.set('s', 'v', Text('one\rtwo\r\nthree'))
out = io.StringIO()
p.write(out)
print(repr(out.getvalue()))
