# SPDX-License-Identifier: MIT
import sys
import _pkg.child as child
import _pkg
from _pkg import child as same

if __name__ == "__main__":
    import __main__
    assert __main__.__dict__ is globals()
    assert child is same is sys.modules["_pkg.child"]
    assert child._pkg is _pkg
    assert _pkg.__spec__.parent == _pkg.__package__ == "_pkg"
    assert _pkg.__spec__.submodule_search_locations is _pkg.__path__
    assert child.__spec__.name == child.__name__ == "_pkg.child"
    assert child.__spec__.origin == child.__file__ == sys.path[0] + "/_pkg/child.py"
    assert child.__spec__.parent == child.__package__ == "_pkg"
    assert child.__spec__.submodule_search_locations is None
    sys.path.insert(1, sys.path[0] + "/_other")
    from _ns import left
    import _ns
    assert _ns.__file__ is None and _ns.__spec__.origin is None
    print(child.answer, left.value, len(_ns.__path__))
    for i in range(2):
        try:
            from _pkg import broken
        except ModuleNotFoundError as e:
            assert e.name == "no_such_dependency_405" and "_pkg.broken" not in sys.modules
        else:
            raise AssertionError
    try:
        from _pkg import absent
    except ImportError as e:
        assert e.path == _pkg.__file__ and e.name == "_pkg"
        print(str(e).replace(e.path, "FILE"))
    try:
        import _pkg.child.absent
    except ModuleNotFoundError as e:
        print(e)
