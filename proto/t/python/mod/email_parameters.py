# SPDX-License-Identifier: MIT
from email.message import Message
m = Message()
m.add_header('Content-Disposition', 'attachment', filename='a;b.txt', x_mode='rw')
m.set_param('x-mode', 'ro', header='Content-Disposition', replace=True)
m.set_param('charset', 'ascii')
m.add_header('Other', 'item', title='café')
print(m.items())
print(m.get_param('filename', header='Content-Disposition'))
