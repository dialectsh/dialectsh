# SPDX-License-Identifier: MIT
import sys, os

def read(path):
    with open(path) as f:
        return f.read()

stat = read("/proc/stat").splitlines()
cpus = sum(line.startswith("cpu") for line in stat) - 1
boot = int(next(line.split()[1] for line in stat if line.startswith("btime ")))
total = int(read("/proc/meminfo").split()[1]) * 1024
pid = os.getpid()
if sys.implementation.name == "dialectsh":
    import psutil as ps
    p = ps.Process()
    print(ps.cpu_count() == cpus, ps.boot_time() == boot, ps.virtual_memory().total == total)
    print(ps.pid_exists(pid), pid in ps.pids(), p.pid == pid, p.ppid() == os.getppid())
    print(p.cwd() == os.getcwd(), p.exe() == os.readlink("/proc/self/exe"))
    assert p.name() == read("/proc/self/comm").strip()
    assert p.memory_info().rss > 0
    assert p.cpu_times().user >= 0 and p.num_threads() > 0
    assert p.create_time() >= boot and p.memory_percent() >= 0
    assert p.as_dict(["pid", "ppid"]) == {"pid": pid, "ppid": os.getppid()}
    assert any(q.info["pid"] == pid for q in ps.process_iter(attrs=["pid"]))
    assert len(ps.cpu_times(percpu=[1])) == cpus
    assert 0 <= ps.cpu_percent(percpu=[]) <= 100
    assert ps.swap_memory().total >= 0 and ps.disk_usage("/").total > 0
    assert ps.disk_partitions(all=True) and isinstance(ps.disk_io_counters(True), dict)
    assert "lo" in ps.net_if_addrs() and "lo" in ps.net_io_counters(True)
    assert isinstance(p.environ(), dict) and isinstance(p.open_files(), list)
    assert isinstance(p.connections(), list) and isinstance(ps.users(), list)
    try:
        p.wait(timeout=0)
        assert False
    except ps.TimeoutExpired as e:
        assert e.pid == pid
    try:
        ps.Process(2147483647)
        assert False
    except ps.NoSuchProcess as e:
        assert e.pid == 2147483647
else:
    print(cpus == os.cpu_count(), boot > 0, total == os.sysconf("SC_PHYS_PAGES") * os.sysconf("SC_PAGE_SIZE"))
    print(os.path.exists("/proc/"+str(pid)), str(pid) in os.listdir("/proc"),
          pid == int(os.readlink("/proc/self")), int(read("/proc/self/stat").split()[3]) == os.getppid())
    print(os.getcwd() == os.readlink("/proc/self/cwd"), sys.executable == os.readlink("/proc/self/exe")
          or os.path.samefile(sys.executable, "/proc/self/exe"))

if sys.implementation.name == "dialectsh":
    import subprocess
    child = subprocess.Popen(["/bin/sleep", "3"])
    proc = ps.Process(child.pid)
    try:
        assert proc.parent().pid == pid
        assert child.pid in [c.pid for c in p.children()]
        try:
            proc.terminate(unexpected=True)
            assert False
        except TypeError:
            assert proc.is_running()
    finally:
        proc.terminate()
        assert proc.wait(2) == -15
