# SPDX-License-Identifier: MIT
from unittest.mock import patch
import uuid, io

print(uuid._parse_mac(b'10:20:30:40:50:60'))
print(uuid._parse_mac(b'01:02:ff:ee:dd'))
with patch.multiple(uuid, _node=None, _GETTERS=[lambda: 2**50, lambda: 23]):
    print(uuid.getnode())
def output(command, args):
    return io.BytesIO(b'dev addr\nfirst 02:00:00:00:00:02\nsecond 00:01:02:03:04:05\n')
with patch.object(uuid, '_get_command_stdout', output):
    print(uuid._find_mac_under_heading('demo', '', b'addr'))
