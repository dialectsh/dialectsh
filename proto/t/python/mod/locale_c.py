# SPDX-License-Identifier: MIT
import locale as l
print(l.setlocale(l.LC_ALL, 'C'), l.getlocale(), l.localeconv()['decimal_point'])
print(l.atoi('23'), l.atof('12.3'), l.format_string('%.2f', 3.125))
print(sorted(['z','a','A'],key=l.strxfrm))
