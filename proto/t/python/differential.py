# SPDX-License-Identifier: MIT
"""Compare trusted Python fixtures on CPython 3.13 and the dialectsh python frontend."""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import json
import os
import re
from pathlib import Path
import signal
import subprocess
import sys
import tempfile


FIXTURES = Path(__file__).resolve().parent
DIALECT = FIXTURES.parents[1] / "build" / "dialectsh"
MARKER = b"DSHPY_EXCEPTION "

# Read the class from the exception itself so nested classes, chaining and
# multiline messages are independent of traceback formatting.
REFERENCE = r"""
import sys
from pathlib import Path

path = sys.argv.pop(1)
sys.argv[0] = path
sys.path.insert(0, str(Path(path).resolve().parent))
def report(cls, exc, tb):
    sys.stderr.write("DSHPY_EXCEPTION " + cls.__name__ + "\n")
    while tb is not None:
        code = tb.tb_frame.f_code
        if code.co_filename == path:
            sys.stderr.write(f"{tb.tb_lineno} {code.co_name}\n")
        tb = tb.tb_next
sys.excepthook = report
# a fresh module's namespace, as a script gets one (__doc__, __package__, __spec__ ...)
sys.modules["__main__"] = type(sys)("__main__")
namespace = vars(sys.modules["__main__"])
namespace["__file__"] = path
exec(compile(Path(path).read_bytes(), path, "exec"), namespace)
"""


@dataclass(frozen=True)
class Case:
    name: str
    path: Path


@dataclass(frozen=True)
class Process:
    status: int | None
    stdout: bytes = b""
    stderr: bytes = b""
    problem: str = ""
    timed_out: bool = False


def invoke(command, timeout):
    try:
        process = subprocess.Popen(
            command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, start_new_session=True,
        )
    except OSError as err:
        return Process(None, problem=f"could not start process ({err})")

    with process:
        try:
            stdout, stderr = process.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            stdout, stderr = process.communicate()
            return Process(process.returncode, stdout, stderr, f"timed out after {timeout:g}s", True)
    return Process(process.returncode, stdout, stderr)


def exception(result, reference=False):
    """Return the exception name and all Python (line, function) pairs."""
    if result.status != 1 or not result.stderr.endswith(b"\n"):
        return None
    lines = result.stderr[:-1].split(b"\n")
    if reference:
        if not lines[0].startswith(MARKER):
            return None
        name = lines[0][len(MARKER):]
        pattern = rb"(\d+) (.+)"
        trace = lines[1:]
    else:
        header = b"Traceback (most recent call last):"
        if lines[0] != header or len(lines) < 3:
            return None
        # The CPython hook reports only the final exception. Take the last
        # header that is followed by frames and an exception line, so a
        # message that itself contains a traceback header is not mistaken
        # for one. Displayed source lines (indented) are skipped.
        found = None
        i = 0
        while i < len(lines):
            if lines[i] != header:
                i += 1
                continue
            j, frames = i + 1, []
            while j < len(lines):
                match = re.fullmatch(rb'  File ".*", line (\d+), in (.+)', lines[j])
                if not match:
                    break
                frames.append(match.groups())
                j += 1
                while j < len(lines) and lines[j].startswith(b"    "):
                    j += 1
            if frames and j < len(lines):
                found = (lines[j].partition(b":")[0], frames)
            i = j + 1 if frames else i + 1
        if found is None:
            return None
        name, frames = found
        parts = name.decode("utf-8", errors="replace").split(".")
        if not all(part.isidentifier() or part == "<locals>" for part in parts):
            return None
        name = name.rsplit(b".", 1)[-1]
        if not name.decode("utf-8", errors="replace").isidentifier():
            return None
        return name, frames
    if not name.decode("utf-8", errors="replace").isidentifier():
        return None
    frames = []
    for line in trace:
        match = re.fullmatch(pattern, line)
        if not match:
            return None
        frames.append(match.groups())
    return name, frames


def describe_bytes(stream):
    if len(stream) <= 320:
        return repr(stream)
    return f"{stream[:160]!r} ... {stream[-160:]!r} ({len(stream)} bytes total)"


def describe(result):
    streams = f"stdout={describe_bytes(result.stdout)}, stderr={describe_bytes(result.stderr)}"
    outcome = f"exit={result.status}, {streams}"
    return f"{result.problem}, {outcome}" if result.problem else outcome


def compare(reference, target):
    if target.timed_out:
        return "timeout", describe(target)
    if target.status and target.stderr.startswith(b"outside probe: "):
        return "runtime_unsupported", describe(target)
    if target.status == 2:
        return "unsupported", describe(target)
    if target.problem or (target.status != 0 and exception(target) is None):
        return "runtime_crash", describe(target)
    if (reference.status, reference.stdout, exception(reference, True)) != (
        target.status, target.stdout, exception(target)
    ) or (target.status == 0 and target.stderr):
        return "mismatch", f"CPython {describe(reference)}\ndialectsh {describe(target)}"
    return "pass", ""


def run_case(case, options):
    # CPython loses a race of its own now and then (a socket a test server has closed): it is asked up to three times.
    # dialectsh gets one try
    for _ in range(3):
        reference = invoke(
            [sys.executable, "-I", "-B", "-X", "utf8", "-c", REFERENCE, case.path], options.timeout,
        )
        failed = reference.problem or (reference.status != 0 or reference.stderr) and exception(reference, True) is None
        if reference.timed_out or not failed:
            break
    backend = "cpython"
    if reference.timed_out:
        status, message = "timeout", describe(reference)
    elif failed:
        status, message = "reference_error", describe(reference)
    else:
        backend = "dialect"
        target = invoke([options.dialect, "--dialect", "python", case.path], options.timeout)
        status, message = compare(reference, target)
    return {"case": case.name, "backend": backend, "status": status, "message": message}


def fixtures(temporary, options):
    if options.paths:
        for path in options.paths:
            if not path.is_file():
                raise ValueError(f"fixture is not a file ({path})")
            yield Case(str(path), path.resolve())
    else:
        disabled = options.dialect.resolve().with_name("no-pyext").is_file()
        extensions = FIXTURES.parents[1] / "lib/rt/python/ext"
        for folder in ("language", "edge", "mod", "mpy38", "scripts"):
            for path in sorted((FIXTURES / folder).glob("*.py")):
                if disabled and folder == "mod" and (extensions / (path.stem.split("_")[0] + ".lua")).is_file():
                    continue
                if not path.name.startswith("_"):
                    yield Case(f"{folder}/{path.name}", path)

    if options.generated:
        from generated_cases import cases

        for name, source in cases(options.generated, options.seed):
            path = temporary / f"{name}.py"
            path.write_text(source, encoding="utf-8")
            yield Case(f"generated/{name}", path)


def report(options, results, unique):
    statuses = dict(sorted(Counter(result["status"] for result in results).items()))
    if options.json:
        print(json.dumps({
            "python": sys.version.split()[0],
            "cases": len(results),
            "unique_sources": unique,
            "generated": options.generated,
            "seed": options.seed,
            "statuses": statuses,
            "results": results,
        }, indent=2))
    else:
        for result in results:
            if os.environ.get("CASE_LINES"):  # set by t/check.sh --full: a line for every case
                print("ok" if result["status"] == "pass" else "bad", result["case"])
            if not (options.quiet and result["status"] == "pass"):
                print(f"{result['status'].upper()} {result['case']} [{result['backend']}]")
                if result["message"]:
                    print(result["message"])
        totals = ", ".join(f"{count} {status}" for status, count in statuses.items())
        print(f"{len(results)} cases ({unique} unique sources), {totals}")
    return int(any(status != "pass" for status in statuses))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="*", help="trusted fixture files in place of discovery")
    parser.add_argument("--dialect", type=Path, default=DIALECT, help="dialectsh executable or built proto directory")
    parser.add_argument("--jobs", type=int, default=min(4, os.cpu_count() or 1))
    parser.add_argument("--timeout", type=float, default=15, help="seconds allowed per process")
    parser.add_argument("--generated", type=int, default=0, metavar="N", help="add N generated fixtures")
    parser.add_argument("--seed", type=int, default=0, help="random seed for generated fixtures")
    parser.add_argument("--quiet", action="store_true", help="hide passes in text output")
    parser.add_argument("--json", action="store_true", help="emit the summary and diagnostics as JSON")
    options = parser.parse_args()
    if sys.implementation.name != "cpython" or sys.version_info[:2] != (3, 13):
        parser.error("run this harness with CPython 3.13")
    if not 1 <= options.jobs <= 32:
        parser.error("--jobs must be between 1 and 32")
    if not 0 < options.timeout < float("inf"):
        parser.error("--timeout must be positive and finite")
    if options.generated < 0:
        parser.error("--generated must be nonnegative")
    options.dialect = options.dialect.absolute()
    if options.dialect.is_dir():
        options.dialect = options.dialect / "build" / "dialectsh"
    if not options.dialect.is_file() or not os.access(options.dialect, os.X_OK):
        parser.error(f"dialectsh executable unavailable ({options.dialect})")

    with tempfile.TemporaryDirectory(prefix="dshpy-differential-") as work:
        try:
            selected = list(fixtures(Path(work), options))
            unique = len({case.path.read_bytes() for case in selected})
        except (OSError, ValueError) as err:
            parser.error(str(err))
        if not selected:
            parser.error("no trusted fixture files found")
        with ThreadPoolExecutor(max_workers=options.jobs) as pool:
            results = list(pool.map(lambda case: run_case(case, options), selected))

    return report(options, results, unique)


if __name__ == "__main__":
    sys.exit(main())
