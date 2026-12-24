-- SPDX-License-Identifier: MIT
-- rt/hints/python.lua: what CPython 3.13 has and dialectsh-python does not, and what to write instead (lib/rt/hints.lua,
-- lib/rt/hints_python.lua). A module is a row with its name, a name of a module "MODULE.NAME", a module that -m runs
-- "-m MODULE". names: the other public names that are missing. In a replacement the words in capitals are the reader's
-- own. t/hints/python.tab has a case for each replacement. MIT
local COUNTER = "nearest: time.perf_counter() before and after (one run, the whole time)"
local SYNTAX = "to check the syntax, use: ast.parse(open(FILE).read())"
local RE = "use: re"
local HTTP = "for HTTPS, use: urllib.request.urlopen(URL)"
local RUN = "to run another program, use: subprocess.run([PROGRAM, ARGUMENT])"
local EXEC = "nearest: sys.exit(subprocess.run([PROGRAM, ARGUMENT]).returncode) (Python stays and waits for it)"
local KILL = "nearest: subprocess.run(f'kill -{int(SIGNAL)} {PID}', shell=True, check=True) "
  .. "(a process that is not there: subprocess.CalledProcessError, no OSError)"
local PACKAGE = "it is a package, not a part of Python, and dialectsh-python cannot install packages"
local SCIENCE = "with the modules that are here, nearest: math, statistics, decimal and csv"
local REQUEST = "for a plain GET, use: urllib.request.urlopen(URL).read()"
local TOML = "nearest: json.loads(subprocess.check_output(['dialectsh-nu', '-c', 'open FILE.toml | to json'])) (a date is text)"
local YAML = "nearest: json.loads(subprocess.check_output(['dialectsh-nu', '-c', 'open FILE.yaml | to json'])) (a date is text)"
local ELEMENTS = "nearest: xml.etree.ElementTree (reads the whole file, with other calls)"
local M = {
  ref = "CPython", ours = "dialectsh-python", program = "python3", neither = PACKAGE,
  tomllib = TOML,
  multiprocessing = "for the number of processors, use: os.cpu_count(); for a pool, use: concurrent.futures.ProcessPoolExecutor()",
  optparse = "nearest: argparse (add_argument in place of add_option, and one result)", timeit = COUNTER, profile = COUNTER, cProfile = COUNTER,
  reprlib = "nearest: repr(VALUE)[:LENGTH] (cut at the end, not in the middle)", posix = "use: os",
  sre_compile = RE, sre_constants = RE, sre_parse = RE,
  shelve = "nearest: dbm.open(FILE, 'c') with pickle.dumps(VALUE) and pickle.loads(DATA) (check that it reads a file of shelve)",
  filecmp = "use: open(FILE1, 'rb').read() == open(FILE2, 'rb').read()",
  sched = "nearest: threading.Timer(SECONDS, FUNCTION).start() (runs in a thread of its own)",
  runpy = "use: exec(compile(open(FILE).read(), FILE, 'exec'), {'__name__': '__main__'})",
  py_compile = SYNTAX, compileall = SYNTAX, tabnanny = SYNTAX,
  quopri = "use: binascii.b2a_qp(BYTES) or binascii.a2b_qp(BYTES)",
  ssl = HTTP, mmap = "to read a file, use: open(FILE, 'rb').read()",
  fcntl = "for a lock, nearest: os.mkdir(DIR), and os.rmdir(DIR) at the end (it stays when the program is killed)",
  grp = "use: open('/etc/group')", faulthandler = "without it: no traceback when the interpreter itself ends",
  readline = "without it: input() works, but its line cannot be edited",
  wsgiref = "nearest: http.server (a class with a method for each kind of request)",
  graphlib = "for names without blanks, use: subprocess.run(['tsort'], input=PAIRS, text=True)",
  ["xml.sax"] = ELEMENTS, ["xml.dom"] = ELEMENTS,
  -- names of modules
  ["platform.system"] = "use: os.uname().sysname", ["platform.machine"] = "use: os.uname().machine",
  ["platform.node"] = "use: os.uname().nodename", ["platform.release"] = "use: os.uname().release",
  ["platform.version"] = "use: os.uname().version", ["platform.uname"] = "use: os.uname()",
  ["platform.python_version_tuple"] = "use: tuple(platform.python_version().split('.'))",
  ["platform.freedesktop_os_release"] = "nearest: open('/etc/os-release').read() (the text, no dictionary)",
  ["os.fork"] = RUN, ["os.posix_spawn"] = RUN, ["os.execv"] = EXEC, ["os.execvp"] = EXEC, ["os.execve"] = EXEC,
  ["os.execl"] = EXEC, ["os.execlp"] = EXEC,
  ["os.kill"] = KILL, ["os.waitpid"] = "for a process P of subprocess.Popen, nearest: P.wait() (the exit status alone)",
  ["os.sched_getaffinity"] = "nearest: range(os.cpu_count()) (all processors, also those the process may not use)",
  ["os.fsync"] = "nearest: subprocess.run(['sync', FILE], check=True) (the name of the file, no descriptor)",
  ["os.getgid"] = "use: int(subprocess.check_output(['id', '-g']))",
  ["os.getlogin"] = "use: getpass.getuser()", ["os.getloadavg"] = "use: open('/proc/loadavg').read().split()[:3]",
  ["os.getenvb"] = "use: os.fsencode(os.getenv(NAME))",
  ["sys.excepthook"] = "put the main function in try: and except Exception:, write there what the hook wrote, then sys.exit(1)",
  ["sys.stdlib_module_names"] = "use: importlib.util.find_spec(NAME)",
  ["sys.hexversion"] = "use: sys.version_info", ["sys.exception"] = "use: sys.exc_info()[1]",
  ["sys.dont_write_bytecode"] = "it is what happens anyway, no bytecode is written: leave it out",
  ["time.clock_gettime"] = "use: time.time() or time.monotonic()",
  ["time.clock_gettime_ns"] = "use: time.time_ns() or time.monotonic_ns()",
  ["traceback.print_stack"] = "in an except clause, use: traceback.print_exc()",
  ["traceback.format_tb"] = "nearest: traceback.format_exc() (with the error itself)",
  ["traceback.print_tb"] = "nearest: traceback.print_exc() (with the error itself)",
  ["traceback.format_exception_only"] = "use: f'{type(E).__name__}: {E}'",
  ["traceback.TracebackException"] = "nearest: traceback.format_exc() (with the error itself)",
  ["contextlib.chdir"] = "use: OLD = os.getcwd(); os.chdir(DIR) and os.chdir(OLD)",
  ["ast.NodeVisitor"] = "nearest: for NODE in ast.walk(TREE): (all nodes, none left out)",
  ["abc.abstractproperty"] = "write @property, and @abc.abstractmethod below it",
  ["asyncio.Runner"] = "use: asyncio.run(MAIN())",
  ["asyncio.TaskGroup"] = "nearest: await asyncio.gather(TASK1, TASK2) (when one fails, the others are not cancelled)",
  ["asyncio.create_subprocess_exec"] = "nearest: await asyncio.to_thread(subprocess.run, [PROGRAM, ARGUMENT]) (gives the result when the program has ended)",
  ["asyncio.create_subprocess_shell"] = "nearest: await asyncio.to_thread(subprocess.run, COMMAND, shell=True) (gives the result when it has ended)",
  ["mimetypes.guess_extension"] = "write the extension out",
  ["http.HTTPStatus"] = "for one status, write its number, as in 200 for OK", ["http.HTTPMethod"] = "for one method, write its name, as in 'GET' for GET",
  ["resource.getrusage"] = "nearest: time.process_time() (the processor time alone)",
  ["resource.getpagesize"] = "use: int(subprocess.check_output(['getconf', 'PAGESIZE']))",
  ["secrets.SystemRandom"] = "use: random.SystemRandom",
  ["shutil.chown"] = "use: os.chown(FILE, UID, GID)",
  ["signal.alarm"] = "use: signal.setitimer(signal.ITIMER_REAL, SECONDS)",
  ["socket.gethostbyname"] = "use: subprocess.check_output(['getent', 'ahostsv4', HOST], text=True).split()[0]",
  ["socket.htons"] = "use: struct.unpack('=H', struct.pack('!H', NUMBER))[0]",
  ["socket.htonl"] = "use: struct.unpack('=I', struct.pack('!I', NUMBER))[0]",
  ["importlib.invalidate_caches"] = "it changes nothing here: leave it out",
  ["urllib.request.urlretrieve"] = "use: DATA = urllib.request.urlopen(URL).read(); open(FILE, 'wb').write(DATA)",
  ["zoneinfo.available_timezones"] = "use: os.walk('/usr/share/zoneinfo')",
  ["gc.freeze"] = "without it: the garbage collector looks at all objects",
  -- methods, options of python, python -m
  ["ZipFile.infolist"] = "for the names, use: namelist()", ["ZipFile.getinfo"] = "for the names, use: namelist()",
  ["ZipFile.extract"] = "for a file, use: DATA = ZIP.read(NAME); open(FILE, 'wb').write(DATA)",
  ["option -I"] = "nearest: -E (without the PYTHON variables; the directory of the script is still searched for modules)",
  ["option -B"] = "it is what happens anyway, no bytecode is written: leave it out",
  ["option -S"] = "it is what happens anyway: leave it out", ["option -V"] = "use: --version",
  ["option -O"] = "without it: assert statements are checked, and __debug__ is True",
  ["option -W"] = "without it: warnings are shown as usual",
  ["-m timeit"] = "nearest: time dialectsh-python -c CODE (one run, with the start of Python)",
  ["-m json"] = "use: -m json.tool",
  ["-m py_compile"] = "use: -c \"import ast; ast.parse(open('FILE').read())\"",
  ["-m compileall"] = "use: -c \"import ast; ast.parse(open('FILE').read())\"",
  ["-m base64"] = "use: base64 FILE or base64 -d FILE",
  ["-m tarfile"] = "use: tar -cf ARCHIVE FILE, tar -xf ARCHIVE or tar -tf ARCHIVE",
  ["-m zipfile"] = "use: zip ARCHIVE FILE (a new ARCHIVE), unzip ARCHIVE or unzip -l ARCHIVE",
  ["-m quopri"] = "use: -c \"import binascii,sys; sys.stdout.buffer.write(binascii.b2a_qp(sys.stdin.buffer.read()))\"",
  ["-m platform"] = "use: uname -a", ["-m tabnanny"] = "use: -c \"import ast; ast.parse(open('FILE').read())\"",
  -- not in CPython either
  like = {
    {"^[%w_.]+%.__file__$", "the modules are inside the program; for its path, use: sys.executable"},
    {"^option %-[PdRt]$", false},
    {"^requests$", REQUEST, true}, {"^httpx$", REQUEST, true}, {"^aiohttp$", REQUEST, true}, {"^urllib3$", REQUEST, true},
    {"^yaml$", YAML, true}, {"^tomli$", TOML, true}, {"^toml$", TOML, true}, {"^simplejson$", "nearest: json (dumps(), loads() and their usual options)", true},
    {"^ujson$", "nearest: json (dumps(), loads() and their usual options)", true}, {"^imp$", "use: importlib", "CPython 3.12 removed it"},
    {"^distutils$", "nearest: shutil and subprocess (copy files, run commands; no setup())", "CPython 3.12 removed it"},
    {"^%-m pytest$", "nearest: -m unittest (for tests in classes of unittest.TestCase)", true},
    {"^pytest$", "nearest: unittest (for tests in classes of unittest.TestCase)", true},
    {"^numpy$", SCIENCE, true}, {"^pandas$", SCIENCE, true}, {"^scipy$", SCIENCE, true},
    {"^dateutil$", "for dates of ISO 8601, use: datetime.datetime.fromisoformat(TEXT)", true}, {"^pytz$", "use: zoneinfo.ZoneInfo(NAME)", true},
    {"^matplotlib$", false, true}, {"^PIL$", false, true}, {"^cv2$", false, true}, {"^sklearn$", false, true},
    {"^torch$", false, true}, {"^bs4$", "nearest: html.parser.HTMLParser (a class with a method for each kind of tag)", true},
    {"^lxml$", "for XML, use: xml.etree.ElementTree", true}, {"^click$", "nearest: argparse (a parser and its calls, no decorators)", true},
    {"^jinja2$", "nearest: string.Template (names alone, no loops)", true}, {"^flask$", "nearest: http.server (no routes, no templates)", true},
    {"^rich$", "nearest: print() (plain text)", true}, {"^tqdm$", "nearest: print() (no progress bar)", true},
    {"^setuptools$", false, true}, {"^pip$", false, "dialectsh-python has no pip, and cannot install packages"},
    {"^%-m pip$", "with the modules of the standard library that are here, write the program without the package",
      "dialectsh-python has no pip, and cannot install packages"},
    {"^%-m venv$", "leave it out: there is one set of modules", "dialectsh-python cannot install packages"}
  },
  -- modules without a replacement; what is not a module of CPython on Linux is not in the list
  none = "known name|bdb|cmd|code|codeop|colorsys|curses|ensurepip|ftplib|imaplib|mailbox|modulefinder|netrc|nturl2path|opcode|pdb|"
    .. "plistlib|poplib|pstats|pty|pyclbr|pydoc_data|rlcompleter|smtplib|stringprep|symtable|syslog|termios|"
    .. "token|tokenize|trace|tracemalloc|tty|tkinter|turtle|turtledemo|wave|webbrowser|xmlrpc|zipapp|urllib.robotparser"
}
local names = {
  abc = "abstractclassmethod abstractproperty abstractstaticmethod",
  ast = "AugLoad AugStore ExtSlice FunctionType Index NodeTransformer NodeVisitor Param PyCF_ALLOW_TOP_LEVEL_AWAIT "
    .. "PyCF_OPTIMIZED_AST PyCF_TYPE_COMMENTS Suite TypeIgnore copy_location fix_missing_locations get_docstring "
    .. "get_source_segment increment_lineno type_ignore unparse",
  asyncio = "AbstractChildWatcher AbstractEventLoopPolicy AbstractServer Barrier BaseEventLoop BaseProtocol "
    .. "BaseTransport BoundedSemaphore BrokenBarrierError BufferedProtocol Condition DatagramProtocol DatagramTransport "
    .. "DefaultEventLoopPolicy FastChildWatcher IncompleteReadError LifoQueue LimitOverrunError MultiLoopChildWatcher "
    .. "PidfdChildWatcher PriorityQueue Protocol QueueShutDown ReadTransport Runner SafeChildWatcher SelectorEventLoop "
    .. "SendfileNotAvailableError Server StreamReader StreamReaderProtocol StreamWriter SubprocessProtocol "
    .. "SubprocessTransport TaskGroup ThreadedChildWatcher TimerHandle Transport WriteTransport all_tasks "
    .. "create_eager_task_factory create_subprocess_exec create_subprocess_shell eager_task_factory get_child_watcher "
    .. "open_connection open_unix_connection run_coroutine_threadsafe set_child_watcher shield start_server "
    .. "start_unix_server timeout_at wrap_future",
  builtins = "breakpoint copyright credits help license",
  codecs = "backslashreplace_errors ignore_errors lookup_error register_error replace_errors strict_errors "
    .. "xmlcharrefreplace_errors",
  ["concurrent.futures"] = "BrokenExecutor Executor InvalidStateError",
  configparser = "ConverterMapping MAX_INTERPOLATION_DEPTH",
  contextlib = "AsyncExitStack ContextDecorator aclosing asynccontextmanager chdir",
  ctypes = "ArgumentError BigEndianStructure BigEndianUnion LibraryLoader LittleEndianStructure LittleEndianUnion PyDLL "
    .. "SetPointerType Structure Union addressof alignment byref c_bool c_buffer c_byte c_char_p c_double c_float "
    .. "c_int16 c_int32 c_int64 c_int8 c_long c_longdouble c_longlong c_short c_size_t c_ssize_t c_time_t c_ubyte "
    .. "c_uint c_uint16 c_uint32 c_uint64 c_uint8 c_ulong c_ulonglong c_ushort c_void_p c_voidp c_wchar c_wchar_p cast "
    .. "cdll create_unicode_buffer get_errno memmove memset pointer py_object pydll pythonapi resize set_errno "
    .. "string_at wstring_at",
  dis = "Bytecode EXTENDED_ARG HAVE_ARGUMENT cmp_op code_info dis disassemble disco distb findlabels findlinestarts "
    .. "hasarg hascompare hasconst hasexc hasfree hasjabs hasjrel hasjump haslocal hasname opmap opname show_code "
    .. "stack_effect",
  doctest = "DebugRunner DocTestFailure DocTestParser DocTestRunner Example OutputChecker UnexpectedException debug "
    .. "debug_src register_optionflag run_docstring_examples script_from_examples set_unittest_reportflags testfile "
    .. "testsource",
  ["email.utils"] = "collapse_rfc2231_value decode_params decode_rfc2231 encode_rfc2231 getaddresses mktime_tz "
    .. "parsedate parsedate_tz unquote",
  gc = "callbacks freeze garbage get_count get_debug get_freeze_count get_referents get_referrers get_stats "
    .. "get_threshold is_finalized is_tracked set_debug set_threshold unfreeze",
  gettext = "Catalog GNUTranslations NullTranslations bindtextdomain dgettext dngettext dnpgettext dpgettext npgettext "
    .. "pgettext textdomain translation",
  hashlib = "pbkdf2_hmac",
  http = "HTTPMethod HTTPStatus",
  ["http.client"] = "ImproperConnectionState",
  ["http.cookiejar"] = "LWPCookieJar",
  ["http.cookies"] = "BaseCookie",
  ["http.server"] = "CGIHTTPRequestHandler",
  importlib = "invalidate_caches",
  ["importlib.metadata"] = "DistributionFinder PackageMetadata files packages_distributions",
  ["importlib.resources"] = "Anchor Package ResourceReader contents is_resource open_binary open_text path read_binary "
    .. "read_text",
  ["importlib.util"] = "LazyLoader Loader MAGIC_NUMBER cache_from_source decode_source module_from_spec resolve_name "
    .. "source_from_cache source_hash spec_from_file_location spec_from_loader",
  io = "BlockingIOError BufferedRWPair IncrementalNewlineDecoder open_code text_encoding",
  linecache = "checkcache lazycache",
  locale = "currency getdefaultlocale normalize str",
  logging = "getLoggerClass lastResort setLoggerClass",
  ["logging.handlers"] = "BaseRotatingHandler HTTPHandler NTEventLogHandler SMTPHandler SocketHandler "
    .. "WatchedFileHandler",
  mimetypes = "MimeTypes add_type common_types encodings_map guess_all_extensions guess_extension guess_file_type init "
    .. "inited knownfiles read_mime_types suffix_map types_map",
  os = "abort chroot confstr confstr_names copy_file_range ctermid dup2 environb eventfd eventfd_read eventfd_write "
    .. "execl execle execlp execlpe execv execve execvp execvpe fchdir fchmod fchown fdatasync fork forkpty fpathconf "
    .. "fstatvfs fsync ftruncate fwalk get_blocking getenvb getgid getgrouplist getloadavg getlogin getpgid getpgrp "
    .. "getpriority getrandom getresgid getresuid getsid getxattr grantpt initgroups kill killpg listxattr lockf "
    .. "login_tty memfd_create nice openpty pathconf pathconf_names pidfd_open pipe2 posix_fadvise posix_fallocate "
    .. "posix_openpt posix_spawn posix_spawnp pread preadv ptsname pwrite pwritev readv register_at_fork removexattr "
    .. "renames sched_get_priority_max sched_get_priority_min sched_getaffinity sched_getparam sched_getscheduler "
    .. "sched_param sched_rr_get_interval sched_setaffinity sched_setparam sched_setscheduler sched_yield sendfile "
    .. "set_blocking setegid seteuid setgid setgroups setns setpgid setpgrp setpriority setregid setresgid setresuid "
    .. "setreuid setsid setuid setxattr spawnl spawnle spawnlp spawnlpe spawnv spawnve spawnvp spawnvpe splice statvfs "
    .. "statvfs_result sync sysconf sysconf_names tcgetpgrp tcsetpgrp timerfd_create timerfd_gettime timerfd_gettime_ns "
    .. "timerfd_settime timerfd_settime_ns ttyname unlockpt unshare wait wait3 wait4 waitid waitid_result waitpid "
    .. "waitstatus_to_exitcode writev",
  pickle = "FALSE TRUE",
  pickletools = "dis optimize",
  pkgutil = "find_loader get_importer get_loader iter_importers read_code",
  platform = "AndroidVer IOSVersionInfo android_ver architecture freedesktop_os_release ios_ver java_ver mac_ver "
    .. "machine node platform processor python_branch python_build python_compiler python_revision python_version_tuple "
    .. "release system system_alias uname uname_result version win32_edition win32_ver",
  queue = "ShutDown",
  resource = "RUSAGE_CHILDREN RUSAGE_SELF RUSAGE_THREAD getpagesize getrusage prlimit struct_rusage",
  secrets = "SystemRandom",
  select = "epoll",
  shutil = "ExecError chown",
  signal = "Handlers Sigmasks Signals alarm pause pidfd_send_signal pthread_kill pthread_sigmask set_wakeup_fd "
    .. "siginterrupt sigpending sigtimedwait sigwait sigwaitinfo strsignal struct_siginfo valid_signals",
  socket = "AF_DECnet AddressFamily SocketKind close dup fromfd gethostbyaddr gethostbyname gethostbyname_ex "
    .. "getnameinfo getprotobyname getservbyname getservbyport has_dualstack_ipv6 htonl htons if_indextoname "
    .. "if_nameindex if_nametoindex inet_ntoa inet_ntop inet_pton ntohl ntohs recv_fds send_fds sethostname",
  socketserver = "ForkingMixIn ForkingTCPServer ForkingUDPServer ForkingUnixDatagramServer ForkingUnixStreamServer",
  sys = "abiflags activate_stack_trampoline addaudithook api_version base_exec_prefix base_prefix breakpointhook "
    .. "builtin_module_names call_tracing copyright deactivate_stack_trampoline dont_write_bytecode excepthook "
    .. "exception exec_prefix get_asyncgen_hooks get_coroutine_origin_tracking_depth getallocatedblocks getdlopenflags "
    .. "getprofile getrefcount getunicodeinternedsize hexversion is_finalizing is_stack_trampoline_active meta_path "
    .. "orig_argv path_hooks path_importer_cache platlibdir prefix pycache_prefix set_asyncgen_hooks "
    .. "set_coroutine_origin_tracking_depth setdlopenflags setprofile stdlib_module_names thread_info unraisablehook",
  sysconfig = "get_config_h_filename get_makefile_filename parse_config_h",
  threading = "ExceptHookArgs TIMEOUT_MAX ThreadError getprofile gettrace setprofile_all_threads settrace_all_threads "
    .. "stack_size",
  time = "clock_getres clock_gettime clock_gettime_ns clock_settime clock_settime_ns pthread_getcpuclockid tzset",
  traceback = "StackSummary TracebackException clear_frames extract_stack format_exception_only format_list "
    .. "format_stack format_tb print_last print_stack print_tb walk_stack walk_tb",
  types = "CapsuleType EllipsisType get_original_bases",
  ["urllib.error"] = "ContentTooShortError",
  ["urllib.request"] = "AbstractBasicAuthHandler AbstractDigestAuthHandler CacheFTPHandler DataHandler FTPHandler "
    .. "FancyURLopener FileHandler HTTPBasicAuthHandler HTTPDefaultErrorHandler HTTPDigestAuthHandler HTTPPasswordMgr "
    .. "HTTPPasswordMgrWithDefaultRealm HTTPPasswordMgrWithPriorAuth ProxyBasicAuthHandler ProxyDigestAuthHandler "
    .. "URLopener UnknownHandler url2pathname urlcleanup urlretrieve",
  warnings = "deprecated formatwarning showwarning",
  weakref = "WeakMethod",
  ["xml.etree.ElementTree"] = "C14NWriterTarget",
  zipfile = "BadZipfile LargeZipFile Path PyZipFile ZIP_BZIP2 ZIP_LZMA ZipInfo",
  zoneinfo = "available_timezones"
}
M.known = {}
for module, list in pairs(names) do
  for name in list:gmatch("%S+") do M.known[module .. "." .. name] = true end
end
return M
