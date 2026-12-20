# SPDX-License-Identifier: MIT
class _Base:
    __prefix = "parent"

    def __init__(self, value):
        self.__value = value

    def __read(self, __suffix):
        return self.__prefix, self.__value, __suffix

    def read(self):
        return self.__read("read")


class Child(_Base):
    def __init__(self):
        super().__init__(7)
        self.__value = 11

    def both(self):
        return self.read(), self.__value

    class Inner:
        __label = "inner"

        def label(self):
            return self.__label


obj = Child()
print(obj.both())
print(getattr(obj, "_Base__value"), obj._Child__value)
print(obj._Base__read.__name__, Child.Inner().label())
