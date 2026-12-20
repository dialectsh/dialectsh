# SPDX-License-Identifier: MIT
"""Group identity, pruning and control transfer across except* suites."""


def rejects(kind, call, *args):
    try:
        call(*args)
    except kind:
        return
    raise AssertionError("expected an exception")


def construction():
    value, key, interrupt = ValueError(1), KeyError(2), KeyboardInterrupt()
    items = [value, key]
    group = BaseExceptionGroup("outer", items)
    assert type(group) is ExceptionGroup
    assert isinstance(group, Exception) and isinstance(group, BaseExceptionGroup)
    assert ExceptionGroup[ValueError].__origin__ is ExceptionGroup
    assert group.args[1] is items
    items.clear()
    assert group.exceptions == (value, key)
    assert repr(group) == "ExceptionGroup('outer', [ValueError(1), KeyError(2)])"
    assert str(group) == "outer (2 sub-exceptions)"
    rejects(ValueError, ExceptionGroup, "empty", [])
    rejects(ValueError, ExceptionGroup, "bad", [TypeError])
    rejects(TypeError, ExceptionGroup, "bad", iter([value]))
    rejects(TypeError, ExceptionGroup, "bad", [interrupt])
    rejects(TypeError, ExceptionGroup, 1, [value])
    rejects(AttributeError, setattr, group, "message", "new")
    rejects(AttributeError, delattr, group, "exceptions")
    mixed = BaseExceptionGroup("mixed", [interrupt, group])
    assert type(mixed) is BaseExceptionGroup
    assert type(mixed.derive([value])) is ExceptionGroup
    assert mixed.subgroup(BaseException) is mixed
    assert mixed.subgroup(ZeroDivisionError) is None
    ordinary, fatal = mixed.split(Exception)
    assert ordinary.exceptions == (group,) and type(ordinary) is ExceptionGroup
    assert type(fatal) is BaseExceptionGroup and fatal.exceptions == (interrupt,)
    assert str(fatal) == "mixed (1 sub-exception)"
    rejects(TypeError, mixed.split, (ValueError, int))
    rejects(TypeError, mixed.subgroup, object)
    calls = []

    def pred(error):
        calls.append(error)
        return error is group

    assert mixed.subgroup(pred).exceptions == (group,)
    assert calls == [mixed, interrupt, group]


class Tagged(ExceptionGroup):
    def __new__(cls, message, items, code):
        group = super().__new__(cls, message, items)
        group.code = code
        return group

    def derive(self, items):
        return Tagged(self.message, items, self.code)

    def __bool__(self):
        return False


def split_metadata():
    first, second = ValueError(1), IndexError(2)
    inner = Tagged("inner", [first, second], 10)
    original = Tagged("outer", [inner, first], 20)
    original.add_note("source")
    cause = RuntimeError()
    try:
        try:
            raise cause
        except RuntimeError as err:
            raise original from err
    except ExceptionGroup as caught:
        left, right = caught.split((LookupError, OSError))
        for sub in (left, right):
            assert sub.__traceback__ is caught.__traceback__
            assert sub.__cause__ is cause and sub.__context__ is cause
            assert sub.__suppress_context__
            assert sub.code == 20 and sub.exceptions[0].code == 10
            assert not sub
        left.add_note("match")
        assert original.__notes__ == right.__notes__ == ["source"]
        assert right.__notes__ is not original.__notes__
        assert left.__notes__ == ["source", "match"]
        assert left.exceptions[0].exceptions == (second,)
        assert right.exceptions[0].exceptions == (first,)
        assert right.exceptions[1] is first


def combine():
    a, b, c = ValueError(), KeyError(), TypeError()
    original = ExceptionGroup("o", [ExceptionGroup("i", [a, b]), c])
    events = []
    try:
        try:
            raise original
        except* ValueError as part:
            events.append("value")
            assert part.exceptions[0].exceptions == (a,)
            raise
        except* LookupError as part:
            events.append("lookup")
            saved = part
            raise RuntimeError("translated") from part
        except* RuntimeError:
            raise AssertionError("handler caught another handler's error")
        else:
            raise AssertionError("unexpected else")
        finally:
            events.append("finally")
    except ExceptionGroup as combined:
        assert combined.message == ""
        translated, remainder = combined.exceptions
        assert translated.__context__ is translated.__cause__ is saved
        assert translated.__suppress_context__
        assert saved.exceptions[0].exceptions == (b,)
        assert remainder.message == "o" and remainder.exceptions[1] is c
        assert remainder.exceptions[0].exceptions == (a,)
        assert remainder.__traceback__ is original.__traceback__
        print(events, repr(combined))
    else:
        raise AssertionError("lost exceptions")
    try:
        part
    except UnboundLocalError:
        pass
    else:
        raise AssertionError("handler target survived")


def explicit_raise():
    original = ExceptionGroup("mixed", [TypeError(), ValueError()])
    try:
        try:
            raise original
        except* TypeError as caught:
            saved = caught
            raise caught
        except* ValueError:
            raise
    except ExceptionGroup as merged:
        assert merged.message == ""
        first, second = merged.exceptions
        assert first is saved and first.__traceback__.tb_next is original.__traceback__
        assert second.__traceback__ is original.__traceback__
        assert second.exceptions[0] is original.exceptions[1]
    else:
        raise AssertionError("lost explicit raise")


def naked_and_suspended():
    err = ValueError("plain")
    try:
        raise err
    except* LookupError:
        raise AssertionError("wrong match")
    except* ValueError as wrapped:
        assert wrapped.message == "" and wrapped.exceptions == (err,)
        yield wrapped
        raise


def active():
    try:
        raise
    except BaseException as error:
        return error


def cleanup():
    events = []
    try:
        raise KeyError("outer")
    except KeyError as outer:
        gen = naked_and_suspended()
        wrapped = next(gen)
        assert active() is outer
        try:
            next(gen)
        except ExceptionGroup as caught:
            assert caught is wrapped
        assert active() is outer
        try:
            raise ExceptionGroup("group", [ValueError(), TypeError()])
        except* ValueError as first:
            assert active() is first
            for i in range(3):
                if i == 0:
                    continue
                events.append(i)
                break

            def nested():
                return "inner"
            events.append(nested())
        except* Exception as rest:
            assert active() is rest
            events.append(rest.message)
        finally:
            assert active() is outer
        assert active() is outer
    try:
        pass
    except* Exception:
        raise AssertionError("handler ran without an error")
    else:
        events.append("else")
    finally:
        events.append("finally")
    assert events == [1, "inner", "group", "else", "finally"]
    print(events)


def escape():
    try:
        raise ExceptionGroup("two", [ValueError(), KeyError()])
    except* ValueError:
        raise RuntimeError("translated")


def traceback_check():
    try:
        escape()
    except ExceptionGroup as merged:
        assert merged.__traceback__.tb_next is None
        new, rest = merged.exceptions
        assert new.__traceback__.tb_frame.f_code.co_name == "escape"
        assert rest.__traceback__.tb_frame.f_code.co_name == "escape"
    else:
        raise AssertionError("merged error did not escape")


def invalid_target(cls):
    try:
        raise ValueError()
    except* cls:
        pass


construction()
split_metadata()
combine()
explicit_raise()
cleanup()
traceback_check()
for target in (BaseExceptionGroup, ExceptionGroup, (ValueError, Tagged), (ValueError, int)):
    rejects(TypeError, invalid_target, target)
