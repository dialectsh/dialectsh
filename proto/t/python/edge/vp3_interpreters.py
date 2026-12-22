# SPDX-License-Identifier: MIT
import _interpreters as api

main = api.get_current()
child = api.create()
try:
    print(api.is_running(child), api.is_running(main[0]))
    print(api.run_string(child, """
import _interpreters as api
assert api.get_current()[0] == me
assert api.get_main() == main
assert data == (None, b'x', False, 4.5)
assert 'private' not in globals()
private = 'saved'
""", dict(me=child, main=main, data=(None, b"x", False, 4.5))))
    print(api.run_string(child, "assert private == 'saved'"), "private" in globals())
    err = api.run_string(child, "raise ValueError('example')")
    print(err.formatted, err.type.__name__)
    try:
        api.run_string(child, "pass", {"bad": []})
    except api.NotShareableError:
        print("rejected")
finally:
    api.destroy(child)
try:
    api.is_running(child)
except api.InterpreterNotFoundError:
    print("gone")
