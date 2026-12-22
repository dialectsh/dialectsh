# SPDX-License-Identifier: MIT
class Descriptor:
    __get__ = staticmethod(lambda *args: args)
class Owner:
    value = Descriptor()
d = vars(Owner)['value']
o = Owner()
assert o.value == (d, o, Owner)
assert Owner.value == (d, None, Owner)
assert object.__subclasshook__(Owner) is NotImplemented
print('ok')
