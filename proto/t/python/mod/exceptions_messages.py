# SPDX-License-Identifier: MIT
# The text of everyday exceptions. A case is one line; ";;" stands for a line break.
import collections, enum, functools, io, itertools, math, operator, os, re, types, typing, warnings, weakref

CASES = r"""
a,b=1
a,b=[1]
a,b=[1,2,3]
a,b,*c=[1]
a,*b,c=[1]
a,*b,c=[]
for x in 3: pass
for x in None: pass
[1][None]
[1]['a']
(1,)['a']
'abc'['a']
'abc'[10]
(1,)[3]
[1][3]
[1][3]=1
del [1][3]
{}['a']
{}[[]]
{1,[]}
{'a':1}.pop('b')
{}.popitem()
set().pop()
{1}.remove(2)
[1].remove(2)
1+'a'
'a'+1
[1]+(1,)
'a'*'b'
-'a'
~1.5
1<'a'
[1]<(1,)
None<1
sorted([1,'a'])
max([])
min(1,'a')
max(3)
1/0
1%0
1//0
1.0/0
1.0%0
divmod(1,0)
0**-1
None.x
(1).x
C().x
C.x
f.x
math.x
[].x
''.x
del C().x
import nosuchmod
undefined
def g():;; print(z);; z=1;;g()
f(1)[0]
def g(a,b): pass;;g(1)
def g(a,b): pass;;g(1,2,3)
def g(a): pass;;g(1,b=2)
def g(a): pass;;g(1,a=2)
def g(*,a): pass;;g()
C(1)
int('abc')
int('')
int('1.5')
int(1.5,2)
int(float('nan'))
int(float('inf'))
float('')
float(None)
float('1,5')
complex('a')
bool(1,2)
'é'.encode('ascii')
'a'.encode('nosuch')
chr('a')
ord('')
ord(None)
len(None)
abs('a')
round('a')
round(1.5,'a')
sum(['a'])
sum(['a'],'')
sum(3)
pow(2,-1,0)
pow(2,3,0)
pow('a',2)
hex('a')
bin(1.5)
range('a')
range(1,2,0)
range(1.5)
range(3)[5]
range(3)['a']
slice(1).x
enumerate(3)
zip(3)
map(f,3)
filter(None,3)
next(3)
next([])
next(iter([]))
iter(3)
iter(f)
iter(3,4)
reversed(3)
reversed({1})
any(3)
all(None)
isinstance(1)
issubclass(1,2)
issubclass(int,2)
callable()
hash({})
hash([])
hash(bytearray())
hash((1,[]))
open('/')
open(1.5)
input(1,2)
eval(3)
exec(3)
compile(1,2,3)
compile('1','a','b')
type('a',1,2)
type(1,(),{})
super()
class A(int,str): pass
class A(bool): pass
class A(C,metaclass=3): pass
raise 3
raise int
raise None
raise
try:;; 1/0;;except 3: pass
assert 0
assert 0,'m'
with 3: pass
with C(): pass
import asyncio;;async def g(): await 3;;asyncio.run(g())
import asyncio;;async def g():;;  async for x in 3: pass;;asyncio.run(g())
import asyncio;;async def g():;;  async with 3: pass;;asyncio.run(g())
f(*3)
f(**3)
f(**{1:2})
f(a=1,**{'a':2})
''.join([1,2])
''.join('a',1)
'a'.split('')
'a'.split(1)
'a'.partition('')
'a'.startswith(1)
'a'.startswith([1])
'a'.strip(1)
'a'.index('b')
'a'.rindex('b')
'a'.find(1)
'a'.count(1)
'a'.center('a')
'a'.zfill('a')
'a'.ljust(3,'ab')
'a'.translate(3)
1 in 'a'
1 in 3
1 in None
'a' in b'a'
b'a'+'a'
'%s %s'%1
'%s'%(1,2)
'%d'%'a'
'%d'%None
'%i'%[]
'%x'%'a'
'%x'%1.5
'%c'%[]
'%c'%'ab'
'%f'%None
'%(a)s'%{}
'%(a)s'%3
'%'%()
b'%s'%'a'
b'%c'%'a'
'{}'.format()
'{a}'.format()
'{0.x}'.format(1)
'{:d}'.format('a')
'{:d}'.format(1.5)
'{:s}'.format(1)
'{:q}'.format(1)
'{'.format(1)
'}'.format(1)
'{!z}'.format(1)
format(1,2)
format(1.5,'d')
format('a','5.2d')
format([],'5')
format(None,'5')
[1,2].index(5)
[1].insert('a',1)
[].insert(1)
[1,2,3][::0]
[1]['a':]
a=[1];a['a']=1
a=[1];a[0:1]=3
a=(1,);a[0]=1
a='a';a[0]='b'
del 'a'[0]
a=(1,);;del a[0]
a=1;;a[0]=1
a=1;;del a[0]
[1]*'a'
[1]*1.5
[1]*[1]
a=[1];;a+=1
a='a';;a+=1
a=1;;a+='a'
a={1};;a|=[1]
{1}|[1]
{1}&3
{1}-[1]
{1:2}|3
{1}<3
dict(3)
dict([1])
dict([(1,)])
dict(a=1).fromkeys(3)
list(3)
tuple(3)
set(3)
frozenset(3)
set([[]])
bytes('a')
bytes([300])
bytes(-1)
bytes(1.5)
bytearray('a')
bytearray([1])[5]
bytearray().pop()
bytearray(b'a').append(300)
bytearray(b'a').append('a')
memoryview('a')
memoryview(b'a')[5]
memoryview(b'a')[0]=1
math.sqrt(-1)
math.sqrt('a')
math.log(0)
math.log(-1)
math.factorial(-1)
math.factorial(1.5)
math.floor('a')
math.exp(1000)
math.gcd(1.5)
math.comb(1,-1)
import json;;json.loads('{')
import json;;json.loads('')
import json;;json.loads(3)
import json;;json.dumps(C)
import json;;json.dumps({(1,):2})
import json;;json.dumps(float('nan'),allow_nan=False)
import json;;json.load(3)
re.compile('(')
re.compile('*')
re.compile('[')
re.compile(3)
re.match('a',3)
re.sub('a','b',3)
re.match('a',b'a')
re.match('a','a').group(3)
re.match('a','a').group('b')
import struct;;struct.pack('i','a')
import struct;;struct.pack('i')
import struct;;struct.unpack('i',b'')
import struct;;struct.pack('b',300)
import struct;;struct.pack('z',1)
os.mkdir('/')
os.path.join(1)
os.path.basename(3)
os.environ['nosuch']
os.environ['a']=1
os.getenv(1)
import pathlib;;pathlib.Path('a')/3
import pathlib;;pathlib.Path('/a').relative_to('/b')
import pathlib;;pathlib.Path('a').write_text(3)
import pathlib;;pathlib.Path('a').with_suffix('b')
import datetime;;datetime.date(2020,13,1)
import datetime;;datetime.date(2020,2,30)
import datetime;;datetime.date('a',1,1)
import datetime;;datetime.date(2020)
import datetime;;datetime.date.fromisoformat('a')
import datetime;;datetime.date.fromisoformat(3)
import datetime;;datetime.datetime.strptime('a','%Y')
import datetime;;datetime.datetime.strptime(1,'%Y')
import datetime;;datetime.datetime.strptime('2020 1','%Y')
import datetime;;datetime.datetime(2020,1,1)-3
import datetime;;datetime.datetime(2020,1,1)+datetime.datetime(2020,1,1)
import datetime;;datetime.date(2020,1,1)<3
import datetime;;datetime.timedelta('a')
import datetime;;datetime.datetime.fromtimestamp('a')
import datetime;;datetime.date(2020,1,1).strftime(3)
import time;;time.sleep(-1)
import time;;time.sleep('a')
import time;;time.strftime(3)
import time;;time.strftime('%Y',3)
import time;;time.strftime('%Y',(1,2))
import time;;time.strptime('a','%Y')
import time;;time.localtime('a')
import time;;time.mktime(3)
import time;;time.mktime((1,2))
import random;;random.choice([])
import random;;random.choice(3)
import random;;random.randint(3,1)
import random;;random.randint('a',1)
import random;;random.randrange(0)
import random;;random.sample([1],2)
import random;;random.sample({1},1)
import random;;random.shuffle((1,2))
import random;;random.choices([],k=1)
import random;;random.gauss('a',1)
import random;;random.uniform('a',1)
import random;;random.seed([])
collections.deque().pop()
collections.deque().popleft()
collections.deque(3)
collections.deque([],-1)
collections.deque([])[0]
collections.deque([1]).remove(2)
collections.deque([1]).index(2)
collections.deque([1]).rotate('a')
collections.Counter(3)
collections.Counter('a')-3
collections.OrderedDict().popitem()
collections.OrderedDict()['a']
collections.OrderedDict().move_to_end('a')
collections.defaultdict(3)
collections.defaultdict()['a']
collections.namedtuple('A','a')(1,2)
collections.namedtuple('A','1')
collections.namedtuple('A','a a')
collections.namedtuple('A','def')
collections.ChainMap()['a']
itertools.count('a')
itertools.repeat(1,'a')
itertools.islice([1],0,1,0)
itertools.combinations([1],-1)
itertools.combinations(3,1)
itertools.product(3)
itertools.product([1],repeat=-1)
itertools.chain(3).__next__()
itertools.chain.from_iterable(3)
itertools.accumulate(3)
itertools.groupby(3)
itertools.batched([1],0)
itertools.cycle(3)
itertools.takewhile(f)
itertools.starmap(f,[1]).__next__()
itertools.tee([1],-1)
functools.reduce(f,[])
functools.reduce(f,3)
functools.partial(3)
functools.partial()
functools.lru_cache('a')
functools.cached_property(f).__get__(C())
operator.itemgetter(1)([])
operator.attrgetter('x')(3)
operator.attrgetter(3)
operator.add(1,'a')
operator.index('a')
import enum;;class A(enum.Enum): x=1;;A(2)
import enum;;class A(enum.Enum): x=1;;A['y']
import enum;;class A(enum.Enum): x=1;;A.y
import enum;;class A(enum.Enum): x=1;;A.x=2
import enum;;class A(enum.Enum): x=1;;class B(A): pass
import dataclasses;;@dataclasses.dataclass;;class A: x:int;;A()
import dataclasses;;@dataclasses.dataclass;;class A: x:list=[]
import dataclasses;;@dataclasses.dataclass(frozen=True);;class A: x:int;;A(1).x=2
import dataclasses;;dataclasses.asdict(3)
import dataclasses;;dataclasses.fields(3)
import copy;;copy.copy(f).x
import copy;;copy.replace(3)
import base64;;base64.b64decode('a')
import base64;;base64.b64encode('a')
import base64;;base64.b16decode('zz')
import binascii;;binascii.unhexlify('a')
import binascii;;binascii.unhexlify('zz')
import hashlib;;hashlib.new('a')
import hashlib;;hashlib.md5('a')
import hashlib;;hashlib.md5().update('a')
import textwrap;;textwrap.wrap('a',0)
import textwrap;;textwrap.dedent(3)
import string;;string.Template('$a').substitute()
import string;;string.Template('$').substitute()
import uuid;;uuid.UUID('a')
import uuid;;uuid.UUID()
import csv;;list(csv.reader(3))
import csv;;csv.writer(3)
import csv;;csv.reader([],delimiter='ab')
import csv;;csv.reader([],dialect='x')
import csv;;csv.writer(io.StringIO()).writerow(3)
import csv;;csv.DictWriter(io.StringIO(),['a']).writerow({'b':1})
import statistics;;statistics.mean([])
import statistics;;statistics.median([])
import statistics;;statistics.stdev([1])
import statistics;;statistics.mode([])
import heapq;;heapq.heappop([])
import heapq;;heapq.heappush(3,1)
import heapq;;heapq.heappop((1,))
import bisect;;bisect.bisect([1],1,-1)
import bisect;;bisect.bisect(3,1)
import bisect;;bisect.insort((1,),1)
import decimal;;decimal.Decimal('a')
import decimal;;decimal.Decimal([])
import decimal;;decimal.Decimal(1)/0
import decimal;;decimal.Decimal(1)+1.5
import fractions;;fractions.Fraction('a')
import fractions;;fractions.Fraction(1,0)
import fractions;;fractions.Fraction([])
import queue;;queue.Queue().get_nowait()
import queue;;queue.Queue().get(timeout=-1)
import urllib.parse;;urllib.parse.quote(3)
import urllib.parse;;urllib.parse.urlparse(3)
import ipaddress;;ipaddress.ip_address('a')
import ipaddress;;ipaddress.ip_network('1.2.3.4/8')
import logging;;logging.getLogger(3)
import logging;;logging.getLogger().setLevel('a')
import logging;;logging.getLogger().setLevel([])
import configparser;;configparser.ConfigParser()['a']
import configparser;;configparser.ConfigParser().get('a','b')
import configparser;;c=configparser.ConfigParser();;c.add_section('a');;c.set('a','b',1)
import configparser;;configparser.ConfigParser().add_section(3)
import tempfile;;tempfile.NamedTemporaryFile('z')
import fnmatch;;fnmatch.fnmatch('a',3)
import shlex;;shlex.split('"')
import shlex;;shlex.split(3)
import shlex;;shlex.quote(3)
import shlex;;shlex.join([3])
import getopt;;getopt.getopt(['-x'],'a')
import getopt;;getopt.getopt(['-a'],'a:')
import inspect;;inspect.signature(3)
import inspect;;inspect.getsource(3)
import importlib;;importlib.import_module('.a')
import importlib;;importlib.import_module('nosuch')
import pickle;;pickle.loads(b'')
import pickle;;pickle.loads('a')
import pickle;;pickle.dumps(1,99)
import zlib;;zlib.decompress(b'a')
import zlib;;zlib.compress('a')
import zlib;;zlib.crc32('a')
import array;;array.array('z')
import array;;array.array('i').pop()
import array;;array.array('i')[0]
import xml.etree.ElementTree as E;;E.fromstring('a')
import xml.etree.ElementTree as E;;E.fromstring('<a>')
import calendar;;calendar.monthrange(2020,13)
import zoneinfo;;zoneinfo.ZoneInfo('nosuch')
import secrets;;secrets.choice([])
import secrets;;secrets.token_bytes('a')
import contextlib;;@contextlib.contextmanager;;def g(): return 3;;with g(): pass
import contextlib;;@contextlib.contextmanager;;def g():;;  if 0: yield;;with g(): pass
import contextlib;;@contextlib.contextmanager;;def g(): yield;yield;;with g(): pass
import abc;;class A(abc.ABC):;;  @abc.abstractmethod;;  def f(s): pass;;A()
weakref.ref(3)
weakref.WeakKeyDictionary()[3]
types.SimpleNamespace(1)
types.SimpleNamespace().x
types.MethodType(3,4)
types.FunctionType(3,{})
types.ModuleType()
types.ModuleType(3)
typing.List[1,2]
typing.TypeVar()
io.StringIO(3)
io.StringIO().write(3)
io.BytesIO('a')
io.BytesIO().write('a')
io.StringIO().seek(-1)
x=io.StringIO();;x.close();;x.read()
print(1,sep=3)
print(1,end=3)
print(1,file=3)
class A:;; @property;; def x(s): return 1;;A().x=2
class A:;; @property;; def x(s): return 1;;del A().x
class A:;; __slots__=('a',);;A().b=1
class A:;; __slots__=('a',);;A().a
class A:;; def __repr__(s): return 3;;repr(A())
class A:;; def __str__(s): return 3;;str(A())
class A:;; def __len__(s): return 'a';;len(A())
class A:;; def __len__(s): return -1;;len(A())
class A:;; def __iter__(s): return 3;;list(A())
class A:;; def __index__(s): return 'a';;[1][A()]
class A:;; def __hash__(s): return 'a';;hash(A())
class A:;; def __eq__(s,o): return 1;;hash(A())
class A:;; def __format__(s,o): return 1;;format(A())
class A:;; def __int__(s): return 'a';;int(A())
class A:;; def __float__(s): return 'a';;float(A())
class A:;; def __bool__(s): return 'a';;bool(A())
class A:;; def __init__(s): return 3;;A()
class A:;; def __contains__(s,x): 1/0;;1 in A()
object().x=1
int.x=1
(1).real=2
def g(): yield;;x=g();;x.send(1)
def g(): yield;;x=g();;next(x);;next(x)
def g(): next(x);yield;;x=g();;next(x)
def g(): return 1;yield;;x=g();;next(x)
def g():;; global q;; del q;;g()
(1).x=1
del (1).real
del (1).x
'a'.x=1
[].append=1
del [].append
[].x=1
f.__globals__=1
f.__closure__=1
del f.x
f.__name__=1
del f.__name__
class A: __slots__=('a',);;A().b=1
class A: __slots__=('a',);;del A().a
class A: __slots__=('a',);;del A().b
class A: __slots__=('a',);;A().a
len.x=1
len.__name__=1
del C.x
C.__dict__=1
C.__mro__=1
C().__class__=1
del int.x
None.x=1
True.x=1
(1,).x=1
{}.x=1
C.__name__=1
del math.x
slice(1).start=1
range(3).start=1
range(3).x=1
(x for x in [1]).x=1
C().f.__self__=1
f.__code__.co_name=1
class A:;; def __init__(s): return 1;;A()
import io;;f=io.StringIO();;f.close();;f.read()
import io;;f=io.BytesIO();;f.close();;f.read()
'{'.format()
'}'.format()
'{a'.format(a=1)
'{0'.format(1)
import collections;;collections.deque()[1]
import collections;;collections.deque().remove(2)
import collections;;collections.deque().index(2)
import collections;;collections.deque().pop()
import enum;;class E(enum.Enum): x=1;;E.x=2
import functools;;functools.partial()
import functools;;functools.lru_cache('a')
import functools;;functools.reduce(f,3)
import functools;;functools.reduce(f,[])
import textwrap;;textwrap.dedent()
(1).to_bytes(1,3)
int.from_bytes(b'a',3)
memoryview()
import time;;time.sleep()
import time;;time.sleep(1,2)
import time;;time.time(1)
import time;;time.gmtime('a')
open()
[].sort(1)
sorted()
dict(1,2)
reversed()
round()
pow()
pow(1)
eval()
exec()
float.fromhex()
from decimal import *;;Decimal(3).quantize('a')
from decimal import *;;Decimal(1,2,3)
from decimal import *;;Decimal([1])
from decimal import *;;Decimal((2,(1,),1))
from decimal import *;;Decimal((1,1,1))
from decimal import *;;Decimal((1,(1,'a'),1))
from decimal import *;;Decimal((1,(1,),'a'))
from decimal import *;;Decimal({})
from decimal import *;;Decimal('a')
from decimal import *;;Decimal(3).compare('a')
from decimal import *;;Decimal(3).compare(1.5)
from decimal import *;;Decimal(3).fma('a',1)
from decimal import *;;Decimal.from_float('a')
from decimal import *;;Decimal.from_float()
from decimal import *;;Decimal(3).scaleb('a')
from decimal import *;;Decimal(3).__round__('a')
from decimal import *;;round(Decimal(3),'a')
from decimal import *;;Decimal(3).__format__(3)
from decimal import *;;format(Decimal(3),'z q')
from decimal import *;;setcontext(1)
from decimal import *;;localcontext(1)
from decimal import *;;Context(prec=0)
from decimal import *;;Context(prec='a')
from decimal import *;;Context(rounding='a')
from decimal import *;;Context(rounding=3)
from decimal import *;;Context(Emin=1)
from decimal import *;;Context(Emax=-1)
from decimal import *;;Context(capitals=3)
from decimal import *;;Context(clamp=3)
from decimal import *;;getcontext().prec=0
from decimal import *;;getcontext().prec='a'
from decimal import *;;getcontext().rounding='a'
from decimal import *;;getcontext().add(1,'a')
from decimal import *;;getcontext().sqrt()
from decimal import *;;getcontext().create_decimal([])
from decimal import *;;Decimal('nan').__int__()
from decimal import *;;int(Decimal('inf'))
from decimal import *;;Decimal(3)<'a'
from decimal import *;;Decimal(3)**'a'
from decimal import *;;Decimal(1)//0
from decimal import *;;Decimal(0)/0
from decimal import *;;Decimal(-1).sqrt()
from decimal import *;;Decimal(3).quantize(Decimal('1e-50'))
from decimal import *;;Decimal(3).to_integral_value('a')
from decimal import *;;Decimal(3).logical_and('a')
"""

warnings.simplefilter("ignore")
SETUP = "def f(*a, **k): pass\nclass C: pass\n"
names = {name: value for name, value in globals().items() if isinstance(value, types.ModuleType)}
for case in CASES.strip().split("\n"):
    try:
        exec(SETUP + case.replace(";;", "\n"), dict(names))
        text = "no error"
    except BaseException as error:
        text = f"{type(error).__name__}: {error}".strip()
    print(case, "=>", text)
