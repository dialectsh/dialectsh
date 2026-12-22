# SPDX-License-Identifier: MIT
import pickle

class Output:
    def __init__(self):
        self.parts = []
    def write(self, data):
        self.parts.append(data)

data = [b"a" * 80000, "last"]
for protocol in [4, 5]:
    sink = Output()
    pickle.Pickler(sink, protocol).dump(data)
    print(len(sink.parts) > 1, pickle.loads(b"".join(sink.parts)) == data)
