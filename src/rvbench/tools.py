# SPDX-License-Identifier: Apache-2.0
"""Find external executables (RISC-V GCC, Sail, Verilator, uv)."""

from __future__ import annotations

import os
import shutil

GCC_PREFIXES = ("riscv64-unknown-elf-", "riscv-none-elf-", "riscv32-unknown-elf-")


class ToolError(RuntimeError):
    pass


def _need(name: str, hint: str) -> str:
    path = shutil.which(name)
    if not path:
        raise ToolError(f"'{name}' not found on PATH. {hint}")
    return path


HINT = "Install with scripts/install-tools.sh and source <EDA_ROOT>/rvbench-env.sh."


def toolchain(gcc: str | None = None) -> dict[str, str]:
    gcc = gcc or os.environ.get("RVBENCH_GCC")
    if gcc:
        gcc_path = _need(gcc, HINT)
        prefix = gcc_path[: -len("gcc")]
        objdump = prefix + "objdump"
    else:
        for pfx in GCC_PREFIXES:
            if shutil.which(pfx + "gcc"):
                gcc_path = shutil.which(pfx + "gcc") or ""
                objdump = shutil.which(pfx + "objdump") or ""
                break
        else:
            raise ToolError(f"no RISC-V GCC found (tried {', '.join(p + 'gcc' for p in GCC_PREFIXES)}). {HINT}")
    return {"gcc": gcc_path, "objdump": objdump, "sail": _need("sail_riscv_sim", HINT)}


def verilator() -> str:
    return _need(os.environ.get("RVBENCH_VERILATOR", "verilator"), HINT)


def uv() -> str:
    return _need("uv", "See https://docs.astral.sh/uv/ to install uv.")
