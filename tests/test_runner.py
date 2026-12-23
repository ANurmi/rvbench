# SPDX-License-Identifier: Apache-2.0
import sys
import time
from pathlib import Path

import pytest

from rvbench import runner
from rvbench.cli import build_parser


def run(code: str, cwd: Path, timeout: float) -> tuple[int, str, float]:
    t0 = time.monotonic()
    rc, out = runner._run_capped([sys.executable, "-u", "-c", code], timeout, cwd)
    return rc, out, time.monotonic() - t0


def test_exit_status_and_output(tmp_path: Path):
    rc, out, _ = run("print('hello'); raise SystemExit(1)", tmp_path, 30)
    assert (rc, out) == (1, "hello\n")


def test_silent_hang_is_stopped(tmp_path: Path):
    rc, out, seconds = run("import time; print('start'); time.sleep(60)", tmp_path, 1)
    assert rc == 2 and seconds < 10
    assert out.startswith("start") and "TIMEOUT after 1 s" in out


def test_hang_ignoring_sigterm_is_killed(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setattr(runner, "KILL_GRACE", 0.5)
    code = "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(60)"
    rc, _, seconds = run(code, tmp_path, 1)
    assert rc == 2 and seconds < 10


def test_endless_output_is_stopped_and_capped(tmp_path: Path):
    rc, out, seconds = run("while True: print('x' * 1000)", tmp_path, 1)
    assert rc == 2 and seconds < 10
    assert len(out) < 2 * (runner.OUTPUT_HEAD + runner.OUTPUT_TAIL)


def test_waves_and_wall_timeout_options():
    args = build_parser().parse_args(["run", "--dut", "x.yaml"])
    assert args.waves is False and args.wall_timeout is None
    args = build_parser().parse_args(["run", "--dut", "x.yaml", "--waves", "--wall-timeout", "5"])
    assert args.waves is True and args.wall_timeout == 5
    with pytest.raises(SystemExit):
        build_parser().parse_args(["run", "--dut", "x.yaml", "--wall-timeout", "0"])
