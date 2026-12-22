# SPDX-License-Identifier: MIT
"""Focused utility compatibility cases. Run with python3 t/ar12.py build/dsh."""
import os
import pathlib
import struct
import subprocess
import sys
import tempfile

close_test = str(pathlib.Path(__file__).with_name('ar12-close.lua').resolve())
binary = str(pathlib.Path(sys.argv[1]).resolve())
env = dict(os.environ, LC_ALL='C', TZ='UTC', DSH_NOFALLBACK='1')

def check(name, command, expected, status=0, locale='C'):
    result = subprocess.run([binary, '-c', command], input=b'', stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, env=dict(env, LC_ALL=locale), timeout=15)
    assert (result.stdout, result.returncode) == (expected, status), (name, result)
    print('ok', name)

with tempfile.TemporaryDirectory(prefix='dxf9-cases-') as tmp:
    os.chdir(tmp)
    for size in ['99999999999999999999', '18446744073709551616', '16E']:
        check('stdbuf ' + size, 'stdbuf -o' + size + ' echo executed', b'', 125)
    record = bytearray(384)
    struct.pack_into('h', record, 0, 7)
    record[8:13] = b'pts/1'
    record[44:49] = b'alice'
    record[76:77] = b'h'
    struct.pack_into('i', record, 340, 1798020000)
    pathlib.Path('u').write_bytes(record)
    result = subprocess.run([binary, '-c', 'who u'], env=env, capture_output=True, timeout=15)
    assert b'Dec 23 10:00' in result.stdout, result
    print('ok who')
    check('pr form feed', "printf 'a\\n\\f\\nb\\n' | pr -t -l 1", b'a\nb\n')
    check('pr width numbering', "printf 'abcdef\\n' | pr -t -W 3 -n", b'    1\ta\n')
    check('b2sum strict', ': > e; b2sum e > s; printf "\\n" >> s; b2sum -c --strict s', b'e: OK\n')
    check('b2sum status', 'b2sum -c --status -l 512 s', b'')
    check('b2sum malformed strict', 'printf bad >> s; b2sum -c --strict s', b'e: OK\n', 1)
    check('b2sum mixed', ': > e; b2sum e > s; sed "s/  / /" s > m; cat s >> m; b2sum -c m',
          b'e: OK\n e: FAILED open or read\n', 1)
    check('column combining', "printf 'क्ष x 1\\nab y 22\\n' | column -t", b'\xe0\xa4\x95\xe0\xa5\x8d\xe0\xa4\xb7  x  1\nab  y  22\n', locale='C.UTF-8')
    check('file comment', "printf '<!-- c -->\\n<html><body>x</body></html>\\n' > h; file -b h; file -bi h",
          b'HTML document, ASCII text\ntext/html; charset=us-ascii\n')
    check('getent v6', 'getent ahostsv6 127.0.0.1', b'', 2)
    check('getent unknown', 'getent unknown', b'', 1)
    check('tput sgr', 'tput -T xterm-256color sgr 0 0 0 0 0 0 0 0 0', b'\x1b(B\x1b[0m')
    check('tput raw cub', 'tput -T xterm-256color cub', b'\x1b[%p1%dD')
    check('locale classes', 'locale -k ctype-class-names',
          b'ctype-class-names="upper";"lower";"alpha";"digit";"xdigit";"space";"print";"graph";"blank";"cntrl";"punct";"alnum"\n')
    check('locale empty', 'env -i locale | head -n 3', b'LANG=\nLANGUAGE=\nLC_CTYPE="POSIX"\n')
    check('iconv wchar', "printf 'a\\0\\0\\0\\0\\330\\0\\0b\\0\\0\\0' | iconv -c -f WCHAR_T -t UTF-16", b'\xff\xfea\0b\0')
    check('envsubst permute', "A=1 envsubst '$A' -v", b'A\n')
    result = subprocess.run([binary, '-c', 'ps -p $$; ps -p $$ -o pid,user,rss'], env=env,
                            capture_output=True, timeout=15)
    lines = result.stdout.splitlines()
    assert not lines[0].endswith(b' '), result
    assert b'USER     ' in lines[2] and b'USER      ' not in lines[2], result
    print('ok ps padding')

subprocess.run([binary, '--dialect', 'lua', close_test],
               env=dict(env, DSH_TEST_LUA='1'), check=True, timeout=15)
