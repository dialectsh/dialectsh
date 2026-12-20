# SPDX-License-Identifier: MIT
import configparser
p = configparser.ConfigParser({'x':'1'})
p.read_string('[s]\nx=2')
print(p.remove_option('s','x'), p['s']=={'x':'1'})
p.clear()
print(p.sections(), p.defaults())
