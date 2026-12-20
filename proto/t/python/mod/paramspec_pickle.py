# SPDX-License-Identifier: MIT
import pickle
from typing import ParamSpec

Params = ParamSpec("Params")
for obj in (Params.args, Params.kwargs):
    for protocol in (0, 5):
        restored = pickle.loads(pickle.dumps(obj, protocol))
        print(restored, restored == obj, restored.__origin__ is Params)
