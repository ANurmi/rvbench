# SPDX-License-Identifier: Apache-2.0
"""Drive the ACT4 framework: test generation, UDB pruning and self-checking ELF builds.

ACT4 runs in its own uv environment, in the checkout ``paths.act4_dir()`` returns
(RVBENCH_ACT4_DIR, or the pinned revision fetched into the cache). rvbench talks to it
only through ``act4_shim.py``, executed by that environment's interpreter. Generated
test sources go to a cache directory, never into the ACT4 checkout, so a shared
read-only checkout works.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

from . import paths, tools
from .log import info

SHIM = Path(__file__).resolve().parent / "act4_shim.py"

# ACT4's .python-version asks for 3.15, but its locked pyjson5 has no 3.15 wheel and would be
# compiled from source. UV_PYTHON in the environment takes precedence over this default.
DEFAULT_PYTHON = "3.14"


class Act4Error(RuntimeError):
    pass


def _uv_run(args: list[str], *, capture: bool = False) -> subprocess.CompletedProcess[str]:
    act4 = paths.act4_dir()
    cmd = [tools.uv(), "run", "--quiet", "--frozen", "--project", str(act4), *args]
    env = {**os.environ, "UV_PYTHON": os.environ.get("UV_PYTHON") or DEFAULT_PYTHON}
    return subprocess.run(cmd, cwd=act4, env=env, text=True, capture_output=capture, check=False)


def prune_udb(udb_yaml: Path) -> list[str]:
    """Remove parameters UDB considers out of scope; return their names. Raises on invalid configs."""
    res = _uv_run(["python", str(SHIM), "prune", str(udb_yaml)], capture=True)
    try:
        report = json.loads(res.stdout.strip().splitlines()[-1])
    except (IndexError, json.JSONDecodeError):
        raise Act4Error(f"UDB check crashed:\n{res.stdout}\n{res.stderr}") from None
    if not report["ok"]:
        msg = "\n  ".join(report["errors"])
        raise Act4Error(
            f"UDB rejected {udb_yaml}:\n  {msg}\nSet the missing values under 'params:' in the DUT manifest."
        )
    return report["dropped"]


def default_cache_dir() -> Path:
    """Shared across work directories and projects: one copy of generated tests per ACT4 revision."""
    env = os.environ.get("RVBENCH_CACHE_DIR")
    if env:
        return Path(env).resolve()
    return Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "rvbench"


def _is_vector(suite: str) -> bool:
    return suite == "V" or suite.startswith("Zv")


def ensure_tests(cache_dir: Path, jobs: int, *, vector: bool = False) -> Path:
    """Assemble the ACT4 test tree for this ACT4 revision and return its path.

    Suites checked into ACT4 are symlinked from the ACT4 checkout. Only the rest (most
    privileged suites, and vector suites when ``vector`` is set) is generated with
    ACT4's testgen, once, into the shared cache. Nothing is written to the ACT4 checkout.
    """
    act4 = paths.act4_dir()
    tests = cache_dir / f"act4-tests-{paths.act4_revision()}"
    _link_checked_in(act4 / "tests", tests)
    _generate(tests, "base", exclude_vector=True, jobs=jobs)
    if vector:
        _generate(tests, "vector", exclude_vector=False, jobs=jobs)
    return tests


def _link_checked_in(src: Path, tests: Path) -> None:
    tests.mkdir(parents=True, exist_ok=True)
    _link(src / "env", tests / "env")
    # Link files, not directories: ACT4 discovers tests with rglob, which does not enter
    # symlinked directories.
    for group in sorted(p for p in src.iterdir() if p.is_dir() and p.name != "env"):
        for suite in sorted(p for p in group.iterdir() if p.is_dir()):
            dst = tests / group.name / suite.name
            dst.mkdir(parents=True, exist_ok=True)
            for f in suite.iterdir():
                if f.is_file():
                    _link(f, dst / f.name)


def _link(target: Path, link: Path) -> None:
    """Point link at target, replacing a link left from another ACT4 location (moved checkout)."""
    if link.is_symlink():
        if Path(os.readlink(link)) == target:
            return
        link.unlink()
    elif link.exists():
        return  # a generated file, not a link
    os.symlink(target, link)


def _generate(tests: Path, what: str, *, exclude_vector: bool, jobs: int) -> None:
    stamp = tests / f".rvbench-generated-{what}"
    if stamp.exists():
        return
    act4 = paths.act4_dir()
    checked_in = {p.name for g in (act4 / "tests").iterdir() if g.is_dir() for p in g.iterdir() if p.is_dir()}
    vector = {p.stem for p in (act4 / "testplans").glob("*.csv") if _is_vector(p.stem)}
    exclude = checked_in | (vector if exclude_vector else set())
    info(f"Generating ACT4 {what} test sources into {tests} (once per ACT4 revision)")
    tmp = tests.parent / f".{tests.name}.{what}.partial"
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True)
    args = ["testgen", str(act4 / "testplans"), "-o", str(tmp), "--jobs", str(jobs),
            "--exclude", ",".join(sorted(exclude))]
    if not exclude_vector:
        args += ["--extensions", ",".join(sorted(vector))]
    if _uv_run(args).returncode != 0:
        raise Act4Error("ACT4 testgen failed (see output above)")
    for group in tmp.iterdir():
        for suite in group.iterdir():
            dst = tests / group.name / suite.name
            if dst.exists():
                continue  # checked-in suite already linked
            dst.parent.mkdir(parents=True, exist_ok=True)
            suite.rename(dst)
    shutil.rmtree(tmp, ignore_errors=True)
    stamp.write_text(paths.act4_revision() + "\n")


def build_elfs(
    test_config: Path,
    workdir: Path,
    tests_dir: Path,
    *,
    embedded: bool,
    select: set[str] | None = None,
    extensions: str = "",
    exclude: str = "",
    jobs: int = 0,
    debug: bool = False,
    clean_intermediates: bool = False,
) -> Path:
    """Build self-checking ELFs; return the directory that holds them."""
    act4 = paths.act4_dir()
    args = [
        str(test_config),
        "--test-dir", str(tests_dir),
        "--coverpoint-dir", str(act4 / "coverpoints"),
        "--workdir", str(workdir),
        "--jobs", str(jobs),
        "--keep-going",
    ]
    if extensions:
        args += ["--extensions", extensions]
    if exclude:
        args += ["--exclude", exclude]
    if debug:
        args.append("--debug")
    if clean_intermediates:
        args.append("--clean-intermediates")
    import yaml

    name = yaml.safe_load(test_config.read_text())["name"]
    elf_dir = workdir / name / "elfs"
    # ACT4 never removes ELFs of tests it no longer selects; start clean so the ELF directory is
    # exactly this selection. Signatures stay cached in build/, so this only costs a relink.
    shutil.rmtree(elf_dir, ignore_errors=True)
    shim = ["python", str(SHIM), "act"] + (["--embedded"] if embedded else [])
    if select is not None:
        shim += ["--select", ",".join(sorted(select))]
    shim += ["--", *args]
    res = _uv_run(shim)
    if res.returncode != 0:
        raise Act4Error("ACT4 ELF build failed (see output above)")
    return elf_dir
