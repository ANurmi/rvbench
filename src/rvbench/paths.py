# SPDX-License-Identifier: Apache-2.0
"""Locations inside the rvbench checkout and of the ACT4 submodule."""

from __future__ import annotations

import os
import subprocess
from functools import cache
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
HW_DIR = REPO / "hw"
SIM_DIR = REPO / "sim"
TEMPLATES = Path(__file__).resolve().parent / "templates"


def act4_dir() -> Path:
    """The riscv-arch-test (ACT4) checkout; override with RVBENCH_ACT4_DIR."""
    d = Path(os.environ.get("RVBENCH_ACT4_DIR", REPO / "submodules" / "riscv-arch-test")).resolve()
    if not (d / "framework" / "src" / "act").is_dir():
        raise FileNotFoundError(
            f"ACT4 not found at {d}. Run 'git submodule update --init' in {REPO} or set RVBENCH_ACT4_DIR."
        )
    return d


@cache
def act4_revision() -> str:
    d = act4_dir()
    try:
        out = subprocess.run(
            ["git", "-c", f"safe.directory={d}", "-C", str(d), "rev-parse", "HEAD"],
            capture_output=True, text=True, check=True,
        )
        rev = out.stdout.strip()
        dirty = subprocess.run(
            ["git", "-c", f"safe.directory={d}", "-C", str(d), "status", "--porcelain", "--untracked-files=no"],
            capture_output=True, text=True, check=True,
        ).stdout.strip()
        return rev[:12] + ("-dirty" if dirty else "")
    except (subprocess.CalledProcessError, FileNotFoundError):
        return "unknown"
