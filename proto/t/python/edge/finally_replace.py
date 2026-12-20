# SPDX-License-Identifier: MIT
def action(which):
    try:
        try:
            if which:
                return "body"
            raise ValueError("body")
        finally:
            print("inner")
            if which:
                raise TypeError("override")
    finally:
        print("outer")


for choice in (True, False):
    try:
        action(choice)
    except TypeError:
        print("type")
    except ValueError:
        print("value")
