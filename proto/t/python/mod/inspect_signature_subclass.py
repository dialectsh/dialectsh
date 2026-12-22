# SPDX-License-Identifier: MIT
import inspect
import pickle

class Signature(inspect.Signature): pass
class Field(inspect.Parameter): pass

sig = Signature.from_callable(lambda label: None)
print(type(sig).__name__, sig)
renamed = Field("x", Field.POSITIONAL_ONLY).replace(name="y")
saved = pickle.loads(pickle.dumps(sig.replace(parameters=[renamed])))
print(type(saved).__name__, saved, type(saved.parameters["y"]).__name__)
