# SPDX-License-Identifier: MIT
import pickle
import io
import unittest

test = unittest.TestCase()
print(pickle.loads(pickle.dumps(test)) == test)
r = unittest.TextTestRunner(io.StringIO("ready"))
print(pickle.loads(pickle.dumps(r)).stream.getvalue())
