# SPDX-License-Identifier: MIT
import pickle

class Group(set):
    pass

class Member:
    pass

member = Member()
member.group = Group([member])
for protocol in range(6):
    group = pickle.loads(pickle.dumps(member.group, protocol))
    print(type(group).__name__, len(group), next(iter(group)).group is group)
