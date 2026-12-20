# SPDX-License-Identifier: MIT
import pickle

def publish():
    global Record, factory
    class Record:
        def method(self):
            pass
    def factory():
        return Record()
    class Private:
        pass
    print(Private.__qualname__)

publish()
print(Record.__qualname__, Record.method.__qualname__, factory.__qualname__)
print(pickle.loads(pickle.dumps(factory)) is factory)
print(type(pickle.loads(pickle.dumps(factory()))) is Record)
