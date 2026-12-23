# SPDX-License-Identifier: Apache-2.0
"""Run self-checking ELFs on the Verilator model in parallel and collect results."""

from __future__ import annotations

import os
import selectors
import shutil
import subprocess
import time
import xml.etree.ElementTree as ET
from collections import deque
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from pathlib import Path

from .log import info
from .manifest import Manifest

PASS_MARK = "RVCP-SUMMARY: TEST PASSED"
FAIL_MARK = "RVCP-SUMMARY: TEST FAILED"
EXIT_STATUS = {0: "PASS", 1: "FAIL", 2: "TIMEOUT", 3: "ERROR"}


@dataclass
class Result:
    name: str
    elf: Path
    status: str  # PASS, FAIL, TIMEOUT, ERROR
    seconds: float
    log: Path
    detail: str = ""


def test_name(elf: Path, elf_root: Path) -> str:
    return str(elf.relative_to(elf_root).with_suffix(""))


def platform_args(man: Manifest) -> list[str]:
    """Simulator options that describe the platform (must match the generated ACT4 config)."""
    return ["--io-base", hex(man.memory.io_base), "--ram-base", hex(man.memory.ram_base),
            "--ram-size", hex(man.memory.ram_size), "--mtime-div", str(man.timer_divider)]


OUTPUT_HEAD = 256 * 1024  # bytes of simulator output kept from the start ...
OUTPUT_TAIL = 64 * 1024   # ... and from the end; a DUT stuck in a trap loop can print gigabytes
KILL_GRACE = 15.0  # seconds a simulator gets after SIGTERM to finish its waveform file


def _run_capped(cmd: list[str], wall_timeout: float, cwd: Path) -> tuple[int, str]:
    """Run cmd, keeping only the head and tail of its combined output.

    After wall_timeout seconds the process gets SIGTERM (the simulator then closes its waveform
    file and exits), and SIGKILL if it is still running KILL_GRACE seconds later.
    """
    head = bytearray()
    tail: deque[bytes] = deque()
    tail_len = dropped = 0
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, cwd=cwd, bufsize=0)
    assert proc.stdout is not None
    fd = proc.stdout.fileno()
    deadline = time.monotonic() + wall_timeout
    timed_out = False
    sel = selectors.DefaultSelector()
    sel.register(fd, selectors.EVENT_READ)
    while True:
        # Wait with a timeout: a hung simulator usually prints nothing, so a plain read would block.
        ready = sel.select(max(0.0, deadline - time.monotonic()))
        if time.monotonic() >= deadline:
            if timed_out:
                proc.kill()
                break
            timed_out = True
            proc.terminate()
            deadline = time.monotonic() + KILL_GRACE
        if not ready:
            continue
        chunk = os.read(fd, 65536)
        if not chunk:
            break
        if len(head) < OUTPUT_HEAD:
            take = OUTPUT_HEAD - len(head)
            head += chunk[:take]
            chunk = chunk[take:]
        if chunk:
            tail.append(chunk)
            tail_len += len(chunk)
            while tail_len - len(tail[0]) >= OUTPUT_TAIL:
                dropped += len(tail[0])
                tail_len -= len(tail.popleft())
    sel.close()
    proc.stdout.close()
    rc = proc.wait()
    text = head.decode(errors="replace")
    if dropped:
        text += f"\n... [{dropped} bytes of output omitted] ...\n"
    text += b"".join(tail).decode(errors="replace")
    if timed_out:
        return 2, text + f"\nrvbench: TIMEOUT after {wall_timeout:g} s of wall-clock time\n"
    return rc, text


def run_one(exe: Path, elf: Path, elf_root: Path, log_dir: Path, *, timeout_cycles: int, timeout_seconds: float,
            platform: list[str], stall: int = 0, trace_dir: Path | None = None) -> Result:
    name = test_name(elf, elf_root)
    log = log_dir / f"{name}.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    cmd = [str(exe), "--elf", str(elf), "--timeout", str(timeout_cycles), *platform]
    if stall:
        cmd += ["--stall", str(stall)]
    if trace_dir is not None:
        trace = trace_dir / f"{name}.fst"
        trace.parent.mkdir(parents=True, exist_ok=True)
        cmd += ["--trace", str(trace)]
    # Each simulation runs in its own directory: DUTs may write files to the cwd (CVA6 writes
    # an instruction trace). Kept for failing tests, removed for passing ones.
    work = log.with_suffix(".d")
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    t0 = time.monotonic()
    rc, out = _run_capped(cmd, wall_timeout=timeout_seconds, cwd=work)
    seconds = time.monotonic() - t0
    log.write_text(" ".join(cmd) + "\n\n" + out)
    status = EXIT_STATUS.get(rc, "ERROR")
    # The halt code is authoritative; the console summary must agree with it.
    if status == "PASS" and FAIL_MARK in out:
        status = "FAIL"
    if status == "PASS" or not any(work.iterdir()):
        shutil.rmtree(work, ignore_errors=True)
    detail = ""
    if status != "PASS":
        lines = [ln for ln in out.splitlines() if ln.strip()]
        detail = next((ln for ln in lines if "FAIL" in ln or "mismatch" in ln.lower()), lines[-1] if lines else "")
    return Result(name, elf, status, seconds, log, detail.strip())


def run_all(exe: Path, elf_root: Path, out_dir: Path, *, jobs: int, timeout_cycles: int, timeout_seconds: float,
            platform: list[str], stall: int = 0, waves: bool = False, select: list[str] | None = None) -> list[Result]:
    elfs = sorted(elf_root.rglob("*.elf"))
    if select:
        elfs = [e for e in elfs if any(s in test_name(e, elf_root) for s in select)]
    if not elfs:
        info(f"no ELFs to run under {elf_root}")
        return []
    jobs = jobs or os.cpu_count() or 1
    info(f"Running {len(elfs)} tests on {jobs} workers")
    log_dir = out_dir / "logs"
    trace_dir = out_dir / "waves" if waves else None
    results: list[Result] = []
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        futures = [pool.submit(run_one, exe, e, elf_root, log_dir, timeout_cycles=timeout_cycles,
                               timeout_seconds=timeout_seconds, platform=platform, stall=stall,
                               trace_dir=trace_dir) for e in elfs]
        for done, fut in enumerate(as_completed(futures), 1):
            r = fut.result()
            results.append(r)
            if r.status != "PASS":
                info(f"[{done}/{len(elfs)}] {r.status:7} {r.name}  ({r.log})")
    results.sort(key=lambda r: r.name)
    write_reports(results, out_dir)
    return results


def write_reports(results: list[Result], out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    width = max((len(r.name) for r in results), default=10)
    lines = [f"{r.status:7} {r.name:<{width}} {r.seconds:7.2f}s  {r.detail}".rstrip() for r in results]
    (out_dir / "summary.txt").write_text("\n".join(lines) + "\n")

    suite = ET.Element("testsuite", name="rvbench", tests=str(len(results)),
                       failures=str(sum(r.status != "PASS" for r in results)))
    for r in results:
        case = ET.SubElement(suite, "testcase", classname=str(Path(r.name).parent).replace("/", "."),
                             name=Path(r.name).name, time=f"{r.seconds:.3f}")
        if r.status != "PASS":
            ET.SubElement(case, "failure", message=r.status).text = f"{r.detail}\nlog: {r.log}"
    ET.ElementTree(suite).write(out_dir / "junit.xml", encoding="unicode", xml_declaration=True)
