# SPDX-License-Identifier: MIT
import io, tarfile, tempfile

for kind, options in [('xz', {'preset': 0}), ('bz2', {'compresslevel': 1})]:
    for mode in ['w:', 'w|', 'x:']:
        with tempfile.TemporaryDirectory() as d:
            path = d + '/archive'
            with tarfile.open(path, mode + kind, **({} if mode == 'w|' and kind == 'xz' else options)) as archive:
                info = tarfile.TarInfo('payload')
                info.size = 5
                archive.addfile(info, io.BytesIO(b'hello'))
            for readmode in ['r:' + kind, 'r:*', 'r|' + kind, 'r|*']:
                with tarfile.open(path, readmode) as archive:
                    member = archive.next()
                    print(kind, mode, readmode, member.name, archive.extractfile(member).read())
    for mode in ['a:' + kind, 'a|' + kind]:
        try:
            tarfile.open(fileobj=io.BytesIO(), mode=mode)
        except Exception as error:
            print(mode, type(error).__name__)
    try:
        tarfile.open(fileobj=io.BytesIO(), mode='w:' + kind,
                     **({'preset': 10} if kind == 'xz' else {'compresslevel': 0}))
    except Exception as error:
        print(kind, 'invalid level', type(error).__name__)

# Compressed fixture generated with CPython 3.13 tarfile and bz2.
compressed = b"BZh11AY&SYl\x1cV\xd6\x00\x00r{\x80\xc9\x80\x00\x02@\x00o\x80\x00 fD\xde \x08\x08 \x00TBF5\x0c'\xa4\x0c\xd4~\xa8$\x8a\x06F\x86@\x01\xf5 :\x10oZ\x10\x89r\xd7\x19_\x0bP!\x81\x898\x9d\x84Q\xd1\x96\xf6]\xac\xa8\x8e*\xb6;\xb8\xc3\x07\x13D\x01\x9d\x0c\xcc\x8b\xf1w$S\x85\t\x06\xc1\xc5m`"
for mode in ['r:bz2', 'r:*', 'r|bz2', 'r|*']:
    with tarfile.open(fileobj=io.BytesIO(compressed), mode=mode) as archive:
        member = archive.next()
        print('bz2', mode, member.name, archive.extractfile(member).read())

for mode, data in [('r:xz', b'not xz'), ('r:bz2', b'not bzip2'),
                   ('r|xz', b'not xz'), ('r|bz2', b'not bzip2')]:
    try:
        tarfile.open(fileobj=io.BytesIO(data), mode=mode)
    except Exception as error:
        print(mode, 'malformed', type(error).__name__)
