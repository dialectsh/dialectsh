# SPDX-License-Identifier: MIT
import argparse

class Record(argparse.Action):
    def __call__(self, parser, namespace, values, option_string=None):
        print(self.dest, option_string, values, namespace.x)
        setattr(namespace, self.dest, values)

p = argparse.ArgumentParser()
p.add_argument('-x', type=int, default=3, action=Record)
p.add_argument('word', action=Record)
print(p.parse_args(['-x', '9', 'yes']).word)
print(argparse.Action([], "name"))
