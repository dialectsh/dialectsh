# SPDX-License-Identifier: MIT
class Alias:
    def __init__(self, value):
        self.value = value

    def __hash__(self):
        return hash(self.value)

    def __eq__(self, other):
        return self.value == other


for text in ("", "hello", "snake 🐍", "a" * 100):
    alias = Alias(text)
    print(hash(alias) == hash(text), len({alias, text}), len({text, alias}))
    d = {alias: 1}
    d[text] += 1
    print(d.pop(text), len(d))
    d = {text: 1}
    d[alias] = False
    print(len(d), d[text], list(d))
