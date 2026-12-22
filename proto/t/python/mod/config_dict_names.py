# SPDX-License-Identifier: MIT
import configparser
for strict in [True,False]:
    p = configparser.ConfigParser(strict=strict)
    try:
        p.read_dict({7: {'color':'blue'}, '7': {'size':2}})
    except configparser.DuplicateSectionError as e:
        print(e)
    print(p.items('7'))
