# SPDX-License-Identifier: MIT
class Custom(Exception):
    pass


try:
    raise KeyError("key")
except LookupError as original:
    saved = Custom(False)
    print(saved.__context__ is None)
    try:
        raise saved from original
    except Custom as err:
        print(err.args, err.__cause__ is original, err.__context__ is original)
        print(err.__suppress_context__)
        try:
            raise ValueError from None
        except ValueError as outer:
            print(outer.__context__ is err, outer.__suppress_context__)
try:
    print(original)
except NameError:
    print("cleared")
