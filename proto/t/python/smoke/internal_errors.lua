-- SPDX-License-Identifier: MIT
-- A native function of the Python frontend that is at fault raises a plain Lua error. Python code sees SystemError,
-- but never a signal, a limit or a refusal. The faults are made here: str methods are replaced in the shared module.
local methods = R.need("python/unicode").methods
local S = R.cur
local raised
function methods.istitle() return raised() end

local function run(source)
  local ok, err = pcall(R.eval, S, source, "python", "test.py")
  if ok then return "ended" end
  return type(err) == "table" and "stopped by " .. tostring(err.k) or "stopped: " .. tostring(err)
end
local CATCH = [[
import contextlib
def attempt():
    try:
        "x".istitle()
    finally:
        print("finally", end=" ")
try:
    attempt()
except BaseException as e:
    print(type(e).__name__, "internal error" in str(e))
with contextlib.suppress(Exception):
    attempt()
print("still running")
]]
local function each(name, f)
  raised = f
  print(name)
  print(run(CATCH))
end
local absent
each("index", function() return absent.field end)
each("library", function() return ("x"):rep(-1, 2, 3) .. utf8.char(-1) end)
each("inside C", function() error("attempt to index a nil value", 0) end)

for _, text in ipairs {
  "lib/x.lua:1: pcre: out of memory: the limit is 1 MiB (R.limits.memory in the policy)",
  "lib/x.lua:1: matching limit exceeded",
  "lib/x.lua:1: os.tmpname makes a name no policy was asked about; use R.opentmp",
  "denied by policy: secret",
  "lib/x.lua:1: cannot create scope: Cannot allocate memory",
  "lib/x.lua:1: denied: secret",
  "127.0.0.1:80: denied: none",
  "cannot create strand: out of memory",
} do
  each("refusal", function() error(text, 0) end)
end
for _, k in ipairs {"cancel", "exit"} do
  each("host", function() error({k = k, n = 3}, 0) end)
end

-- native code that hands on every exception of the code it runs
raised = function() return absent.field end
print(run([[
import atexit, asyncio, threading, unittest, concurrent.futures as futures
def fault(*args): "x".istitle()
async def task(): fault()
async def both(): return await asyncio.gather(task(), return_exceptions=True)
print([type(e).__name__ for e in asyncio.run(both())])
with futures.ThreadPoolExecutor() as pool:
    print(type(pool.submit(fault).exception()).__name__)
threading.excepthook = lambda info: print("thread", info.exc_type.__name__)
t = threading.Thread(target=fault); t.start(); t.join()
class Case(unittest.TestCase):
    def test_fault(self): fault()
    def test_expected(self): self.assertRaises(SystemError, fault)
result = unittest.TestResult()
unittest.defaultTestLoader.loadTestsFromTestCase(Case).run(result)
print(result.testsRun, len(result.errors))
def generate():
    yield 1
    fault()
try: print(list(generate()))
except SystemError: print("generator")
class Manager:
    def __enter__(self): pass
    def __exit__(self, kind, value, traceback):
        print("exit", kind and kind.__name__, type(value).__name__)
        return True
with Manager(): fault()
import sqlite3, sys
sys.unraisablehook = lambda info: print("callback", info.exc_type.__name__)
sqlite3.enable_callback_tracebacks(True)
db = sqlite3.connect(":memory:")
db.create_function("fault", 0, fault)
db.set_trace_callback(fault)
try: db.execute("select fault()")
except sqlite3.OperationalError as e: print(e)
db.set_trace_callback(None)
db.set_authorizer(fault)
try: db.execute("select 1")
except sqlite3.DatabaseError as e: print(e)
]]))
