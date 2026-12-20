# SPDX-License-Identifier: MIT
import copy
import pickle
from email.message import Message

msg = Message()
msg['X-Test'] = 'one'
msg.set_payload('body')
for other in (copy.deepcopy(msg), pickle.loads(pickle.dumps(msg))):
    other.replace_header('x-test', 'two')
    print(other.items(), other.get_payload(), msg.items())
