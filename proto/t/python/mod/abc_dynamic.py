# SPDX-License-Identifier: MIT
from abc import ABC, abstractmethod, update_abstractmethods

class Record(ABC):
    @abstractmethod
    def read(self):
        pass

Record.read = lambda self: self.x
obj = update_abstractmethods(Record)()
object.__setattr__.__get__(obj)("x", 19)
print(Record.read.__get__(obj)())
