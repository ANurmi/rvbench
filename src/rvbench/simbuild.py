# SPDX-License-Identifier: Apache-2.0
"""Build the Verilator model: rvbench testbench + the DUT wrapper from the manifest.

Builds are cached by a hash of every input (file contents, defines, flags and
the Verilator version), so a CPU project can call rvbench repeatedly and only
pay for a rebuild when its RTL changes.
"""

from __future__ import annotations

import hashlib
import os
import re
import shutil
import subprocess
from pathlib import Path

from . import paths, tools
from .log import info
from .manifest import Manifest

HW_FILES = ["rvbench_dpi_pkg.sv", "rvbench_obi_slave.sv", "rvbench_axi4lite_slave.sv", "rvbench_axi4_slave.sv",
            "rvbench_tb.sv"]
SIM_FILES = ["rvbench_main.cpp", "rvbench_mem.cpp", "rvbench_elf.cpp"]
SIM_HEADERS = ["rvbench_mem.h", "rvbench_elf.h"]
BINARY = "Vrvbench_tb"


class SimBuildError(RuntimeError):
    pass


def verilator_command(man: Manifest, mdir: Path, *, waves: bool, jobs: int) -> list[str]:
    r = man.rtl
    defines = {
        "RVBENCH_DUT": r.top,
        f"RVBENCH_BUS_{r.bus.upper()}": "1",
        "RVBENCH_AW": str(r.addr_width),
        "RVBENCH_DW": str(r.data_width),
        "RVBENCH_IDW": str(r.id_width),
        "RVBENCH_BOOT_ADDR": f"{r.addr_width}'h{man.memory.reset_vector:x}",
        **({"RVBENCH_INSTR_PORT": ""} if r.instr_port else {}),
        **({"RVBENCH_AXI_ATOMICS": ""} if r.axi_atomics else {}),
        **r.defines,
    }
    cmd = [
        tools.verilator(), "--cc", "--exe", "--build", "-j", str(jobs or os.cpu_count() or 1),
        "--top-module", "rvbench_tb", "-Mdir", str(mdir), "-o", BINARY,
        "-Wno-fatal", "-Wno-DECLFILENAME", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM", "-Wno-PINCONNECTEMPTY",
        "-O3", "--x-assign", "fast", "--x-initial", "fast",
        "-CFLAGS", f"-O2 -I{paths.SIM_DIR}",
    ]
    if waves:
        cmd += ["--trace-fst", "--trace-structs"]
    cmd += [f"+define+{k}={v}" if v != "" else f"+define+{k}" for k, v in defines.items()]
    cmd += [f"+incdir+{d}" for d in [paths.HW_DIR, *r.include_dirs]]
    cmd += r.verilator_flags
    cmd += [str(paths.HW_DIR / f) for f in HW_FILES[:-1]]  # packages and slaves before the DUT
    cmd += [str(f) for f in r.files]
    cmd += [str(paths.HW_DIR / HW_FILES[-1])]
    cmd += [str(paths.SIM_DIR / f) for f in SIM_FILES]
    return cmd


def _fingerprint(man: Manifest, cmd: list[str]) -> str:
    h = hashlib.sha256()
    ver = subprocess.run([tools.verilator(), "--version"], capture_output=True, text=True).stdout
    h.update(ver.encode())
    h.update("\0".join(cmd[1:]).encode())  # flags, defines and file paths
    inputs = [paths.HW_DIR / f for f in HW_FILES] + [paths.SIM_DIR / f for f in SIM_FILES + SIM_HEADERS]
    inputs += man.rtl.files
    for d in man.rtl.include_dirs:  # headers can live in include dirs only
        if d.is_dir():
            inputs += sorted(p for p in d.iterdir() if p.suffix in (".sv", ".svh", ".v", ".vh"))
    for f in inputs:
        h.update(str(f).encode())
        h.update(f.read_bytes())
    return h.hexdigest()[:16]


def build(man: Manifest, build_root: Path, *, waves: bool = False, jobs: int = 0) -> Path:
    """Build (or reuse) the simulator; return the executable path."""
    probe = verilator_command(man, Path("MDIR"), waves=waves, jobs=0)
    key = _fingerprint(man, [c for c in probe if not c.startswith("-j")])
    mdir = build_root / f"{man.name}-{'waves-' if waves else ''}{key}"
    exe = mdir / BINARY
    if exe.exists():
        return exe
    mdir.mkdir(parents=True, exist_ok=True)
    cmd = verilator_command(man, mdir, waves=waves, jobs=jobs)
    (mdir / "verilator.cmd").write_text(" \\\n  ".join(cmd) + "\n")
    info(f"Building Verilator model for {man.name} in {mdir}")
    log = mdir / "build.log"
    with log.open("w") as fh:
        res = subprocess.run(cmd, stdout=fh, stderr=subprocess.STDOUT, check=False)
    if res.returncode != 0 or not exe.exists():
        tail = "\n".join(log.read_text().splitlines()[-40:])
        raise SimBuildError(f"Verilator build failed (full log: {log}):\n{tail}")
    _prune_old_builds(build_root, mdir)
    return exe


def _prune_old_builds(build_root: Path, keep: Path) -> None:
    """Delete earlier builds of the same DUT and trace setting; each one is hundreds of MB."""
    pattern = re.compile(re.escape(keep.name[:-16]) + r"[0-9a-f]{16}")
    for d in build_root.iterdir():
        if d != keep and d.is_dir() and pattern.fullmatch(d.name):
            shutil.rmtree(d, ignore_errors=True)
