# SPDX-License-Identifier: MIT
class Base:
    status = property(lambda self: 42)
class Record(Base):
    pass
item = Record()
print(Record.status.__name__)
for op in (lambda: setattr(item, 'status', 1), lambda: delattr(item, 'status')):
    try:
        op()
    except AttributeError as exc:
        print(exc)
