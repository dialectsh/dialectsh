# SPDX-License-Identifier: MIT
import sys
seen = []
def trace(frame, event, arg):
    if event == 'call':
        seen.append(event)
    return trace
def f():
    pass
sys.settrace(trace)
f()
sys.settrace(None)
print(seen)

def local(frame, event, arg):
    events.append((event, arg))
    return local

def global_trace(frame, event, arg):
    events.append((event, frame.f_code.co_name))
    return local

def answer():
    value = False
    return value

events = []
sys.settrace(global_trace)
answer()
sys.settrace(None)
print(events)
