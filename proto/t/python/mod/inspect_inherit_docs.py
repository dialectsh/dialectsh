# SPDX-License-Identifier: MIT
from inspect import getdoc

class Base:
    """Measurements."""
    __slots__ = {"height": "In meters."}
    @property
    def area(self):
        """In square meters."""
    def measure(self):
        """Take a reading."""

class Child(Base):
    @property
    def area(self):
        pass
    def measure(self):
        pass

for obj in (Base.height, Child, Child.area, Child().measure):
    print(getdoc(obj))
