# SPDX-License-Identifier: MIT
import pickle, ipaddress as ip
for x in (ip.ip_address('::1%lo'), ip.ip_network('10.0.0.0/8'), ip.ip_interface('::1/32')):
    y = pickle.loads(pickle.dumps(x))
    print(type(y).__name__, y, x == y)
