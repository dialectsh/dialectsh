# SPDX-License-Identifier: MIT
from unittest.mock import create_autospec

class Writer:
    def write(self, text): pass
    @staticmethod
    def encode(data): pass
    @classmethod
    def make(cls, name): pass

factory = create_autospec(Writer)
writer = factory()
for target in (writer.write, factory.encode, factory.make):
    try:
        target()
    except TypeError:
        print(target.call_count)
    target('data')
    print(target.call_args)
print(callable(writer))
wrapped = create_autospec(Writer, wraps=Writer)
print(wrapped.encode._mock_wraps is Writer.encode)
