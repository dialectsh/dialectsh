# SPDX-License-Identifier: MIT
import ntpath as p
print(p.normpath('C:/abc/../def'), p.normcase('D:/FOO'))
print(p.splitdrive('//host/share/name'), p.splitroot('d:/x'))
print(p.join('C:/a', 'c:b', 'file'), p.split(b'C:/dir/file'))
print(p.isabs('/foo'), p.splitext('a/.file'))
