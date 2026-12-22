# SPDX-License-Identifier: Apache-2.0
"""Locations of rvbench's bundled HDL/C++ sources and of the ACT4 checkout."""

from __future__ import annotations

import os
import subprocess
from functools import cache
from pathlib import Path

PKG = Path(__file__).resolve().parent
HW_DIR = PKG / "hw"
SIM_DIR = PKG / "sim"
TEMPLATES = PKG / "templates"

# The ACT4 commit rvbench is validated against (bump together with scripts/install-tools.sh).
ACT4_URL = "https://github.com/riscv-non-isa/riscv-arch-test"
ACT4_REV = "47f115fd33a99277eee7beb6bcf4386b71f719e8"


def _is_act4(d: Path) -> bool:
    return (d / "framework" / "src" / "act").is_dir()


def _fetch_act4(d: Path) -> None:
    """Shallow-fetch the pinned ACT4 commit into d (atomically, so an interrupted fetch is retried)."""
    from .log import info

    info(f"Fetching ACT4 {ACT4_REV[:12]} into {d} (once)")
    tmp = d.with_name(d.name + ".partial")
    if tmp.exists():
        import shutil

        shutil.rmtree(tmp)
    tmp.mkdir(parents=True)

    def git(*args: str) -> None:
        subprocess.run(["git", "-C", str(tmp), *args], check=True)

    git("init", "-q")
    git("remote", "add", "origin", ACT4_URL)
    git("fetch", "-q", "--depth", "1", "origin", ACT4_REV)
    git("checkout", "-q", "FETCH_HEAD")
    tmp.rename(d)


def act4_dir() -> Path:
    """The riscv-arch-test (ACT4) checkout.

    RVBENCH_ACT4_DIR selects an existing checkout; otherwise the pinned ACT4_REV is fetched
    once into the rvbench cache directory.
    """
    env = os.environ.get("RVBENCH_ACT4_DIR")
    if env:
        d = Path(env).resolve()
        if not _is_act4(d):
            raise FileNotFoundError(f"RVBENCH_ACT4_DIR={d} is not a riscv-arch-test (ACT4) checkout.")
        return d
    from .act4 import default_cache_dir

    d = default_cache_dir() / f"act4-src-{ACT4_REV[:12]}"
    if not _is_act4(d):
        _fetch_act4(d)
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
