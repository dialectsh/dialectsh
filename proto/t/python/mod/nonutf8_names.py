# SPDX-License-Identifier: MIT
# File names that are not UTF-8: a lone surrogate from os.fsdecode is its byte again on disk, and comes back as itself.
import glob, io, os, pathlib, shutil, tarfile, tempfile
top = tempfile.mkdtemp()
os.chdir(top)
n=os.fsdecode(b'a\xff')
def t(l,f):
    try: r=f()
    except Exception as e: r=repr(e)
    print(l,ascii(r))
def w():
    with open(n,'w') as f: f.write('x')
    return sorted(os.listdir(b'.'))
t('open',w)
t('listdir',lambda:sorted(os.listdir('.'))); t('stat',lambda:os.stat(n).st_size); t('exists',lambda:(os.path.exists(n),os.path.isfile(n),os.path.lexists(n)))
t('mkdir',lambda:(os.mkdir('d'+n),sorted(os.listdir(b'.')))[1]); t('ren',lambda:(os.rename(n,n+'2'),sorted(os.listdir(b'.')))[1])
t('sym',lambda:(os.symlink(n,'l'),os.readlink('l'),os.readlink(b'l'))); t('walk',lambda:[(d,sorted(ds),sorted(fs)) for d,ds,fs in os.walk('.')])
t('scandir',lambda:sorted(e.name for e in os.scandir('.'))); t('bad',lambda:os.mkdir('\ud800')); t('badopen',lambda:open('\ud800','w'))
t('path',lambda:(pathlib.Path(n+'p').write_text('y'),sorted(os.listdir(b'.')))[1]); t('real',lambda:os.path.realpath(n+'2')[-3:]); t('glob',lambda:sorted(glob.glob('*')))
t('rm',lambda:(os.remove(n+'2'),sorted(os.listdir(b'.')))[1]); t('rmtree',lambda:(shutil.rmtree('d'+n),sorted(os.listdir(b'.')))[1])
t('utime',lambda:(os.utime(n+'p',(1,1)),os.chmod(n+'p',0o600)))
t('bytes', lambda: sorted(glob.glob(b'*')))
def tar():
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w') as out:
        info = tarfile.TarInfo('t' + n)
        info.size = 1
        out.addfile(info, io.BytesIO(b'z'))
    buf.seek(0)
    with tarfile.open(fileobj=buf) as archive:
        archive.extractall('out', filter='data')
    return sorted(os.listdir(b'out'))
t('tar', tar)
os.chdir('/')
shutil.rmtree(top)
