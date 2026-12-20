# SPDX-License-Identifier: MIT
import struct as s
for order in '@=<>!':
    st = s.Struct(order+'bxBhHiIlLqQ?efdc3s5p0q')
    data = st.pack(-1,2,-3,4,-5,6,-7,8,-9,2**64-1,True,1.5,-2.5,4.0,b'x',b'y',b'abcdz')
    print(st.format, st.size, data.hex(), st.unpack(data))
print(s.unpack('nNP',s.pack('nNP',-1,2**64-1,-1)))
a = bytearray(9)
s.pack_into('!I',memoryview(a)[1:],-4,65536)
print(a, s.unpack_from('!I',a,offset=-4),list(s.iter_unpack('!H',a[1:])))
for f,args in [(s.calcsize,('>P',)),(s.pack,('B',256)),(s.unpack,('I',b'')),(s.pack,('2h',1))]:
    try:
        f(*args)
    except s.error as e:
        print(e)
print(s.unpack('0p', b''))
for f,args in [(s.pack_into,('I',bytearray(1),0)),(s.pack_into,('!H',bytearray(3),-1,4)),(s.pack_into,('i',bytes(4),0,1))]:
    try:
        f(*args)
    except (s.error,TypeError) as e:
        print(e)
buf = bytearray(b'abc')
it = s.iter_unpack('c',buf)
buf[1] = 100
try:
    buf.append(1)
except BufferError:
    print('locked')
print(list(it))
buf.append(1)
print(buf)
