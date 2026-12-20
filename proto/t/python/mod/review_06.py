# SPDX-License-Identifier: MIT
import os, tempfile
before = os.getcwd()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    with open('f','w') as f: f.write('keep')
    try: open('f','w',buffering=None)
    except TypeError: print('rejected')
    print(repr(open('f').read()))
    for option in ("encoding", "errors", "newline"):
        try: open("f","w",**{option:"a\x00b"})
        except ValueError: print("rejected")
    print(open("f").read())
    os.chdir(before)
