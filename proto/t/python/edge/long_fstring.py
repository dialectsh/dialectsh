# SPDX-License-Identifier: MIT
events = []
def field():
    events.append(len(events))
    return str(events[-1] % 10)

text = eval('f"' + '{field()}' * 1000 + '"')
print(len(text), text[:15], text[-15:], events[-1])
