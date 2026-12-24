# SPDX-License-Identifier: MIT
# OSError(number, text) makes the subclass that belongs to the number; a refused connection is one.
import socket
for n in (1,2,4,10,11,13,17,20,21,32,103,104,107,108,110,111,112,113,114,115,3): print(n, type(OSError(n,"x")).__name__)
import pickle,copy
e=OSError(2,"x","f"); print(repr(e),e, e.filename, type(pickle.loads(pickle.dumps(e))), type(copy.copy(e)))
class M(OSError): pass
print(type(M(2,"x")), type(OSError(2)), type(IOError(13,'a','b',None,'c')), str(IOError(13,'a','b',None,'c')))
with socket.socket() as probe:
    probe.bind(("127.0.0.1", 0))
    port = probe.getsockname()[1]
try:
    socket.create_connection(("127.0.0.1", port))
except ConnectionRefusedError as error:
    print(type(error).__name__, error)
