# SPDX-License-Identifier: MIT
class Key:
    def __init__(self, answer):
        self.answer = answer

    def __hash__(self):
        return -10

    def __eq__(self, obj):
        return self.answer


for size in (1, 7, 8, 15, 16):
    left = {Key(False)}
    right = {Key(True)}
    print(len((left | set(range(size - 1))).difference(right)))
    print(len(left.difference({}, right)))
    print(len(left.difference(dict.fromkeys(right))))
    left.difference_update(right | set(range(size - 1)))
    print(len(left))


class Entry:
    def __del__(self):
        print("dropping", sorted(state))
        state.add(3)


state = {Entry(), 2}
state &= {2, 4}
print(sorted(state))
