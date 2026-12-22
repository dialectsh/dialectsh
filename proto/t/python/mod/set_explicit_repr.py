# SPDX-License-Identifier: MIT
class Choices(set):
    def __repr__(self):
        return set.__repr__(self)
class Tags(frozenset):
    pass
print(Choices(), Choices([1]), frozenset.__repr__(Tags([2])))
