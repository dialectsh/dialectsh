# SPDX-License-Identifier: MIT
def suspended():
    try:
        raise LookupError("original")
    except LookupError:
        yield 1


it = suspended()
print(next(it))
try:
    it.throw(ValueError("injected"))
except ValueError as e:
    first = e.__context__
    print(first.args)
    e.__context__ = first
    first.__context__ = e
    try:
        raise TypeError("linked")
    except TypeError as other:
        print(other.__context__ is e, e.__context__.__context__ is e)
        other.__cause__ = None
        print(other.__suppress_context__)
        other.__suppress_context__ = False
        print(other.__suppress_context__)
        other.__traceback__ = e.__traceback__
        print(other.__traceback__ is e.__traceback__)
        other.__traceback__ = None
        print(other.__traceback__)

for bad in ((ValueError, 2), ((ValueError,),)):
    try:
        try:
            raise ValueError
        except bad:
            print("invalid match")
    except TypeError:
        print("bad handler")
