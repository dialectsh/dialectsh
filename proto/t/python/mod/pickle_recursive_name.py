# SPDX-License-Identifier: MIT
import pickle

class Node:
    pass

Node.alias = Node
Node.__qualname__ = "Node.alias"
for protocol in range(6):
    print(pickle.loads(pickle.dumps(Node, protocol)) is Node)
