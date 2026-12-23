# SPDX-License-Identifier: Apache-2.0
"""DUT manifest: the one file a CPU project writes to plug into rvbench.

All relative paths in a manifest are resolved against the manifest's own
directory, and ``${VAR}`` references are expanded from ``-D VAR=...`` on the
command line first, then the environment. This keeps the DUT sources fully
independent of where rvbench is checked out.
"""

from __future__ import annotations

import glob
import os
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml

BUSES = ("obi", "axi4lite", "axi4")
_VAR_RE = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)")


class ManifestError(ValueError):
    pass


def expand_vars(text: str, variables: dict[str, str], where: str) -> str:
    def sub(m: re.Match[str]) -> str:
        name = m.group(1) or m.group(2)
        if name in variables:
            return variables[name]
        if name in os.environ:
            return os.environ[name]
        raise ManifestError(f"{where}: variable ${{{name}}} is not set (pass -D {name}=... or export it)")

    return _VAR_RE.sub(sub, text)


@dataclass
class Rtl:
    top: str
    bus: str
    instr_port: bool  # separate instruction interface (instr_*); false: the core fetches through data_*
    addr_width: int
    data_width: int
    id_width: int
    axi_atomics: bool  # AXI4 wrapper has aw_lock/aw_atop/ar_lock (AXI5 atomics, exclusive access)
    files: list[Path]
    include_dirs: list[Path]
    defines: dict[str, str]
    verilator_flags: list[str]


@dataclass
class Memory:
    ram_base: int
    ram_size: int
    reset_vector: int
    io_base: int  # CLINT at io_base, host block at io_base + 0x0100_0000


@dataclass
class Manifest:
    path: Path
    name: str
    isa: str
    modes: list[str]
    sm_version: str
    rtl: Rtl
    memory: Memory
    params: dict[str, Any]
    sail: dict[str, Any]
    macros: dict[str, str]
    rvmodel_extra: Path | None
    timeout_cycles: int
    timeout_seconds: int
    timer_divider: int  # clock cycles per mtime tick
    access_faults: list[str]  # subset of load/store/fetch the DUT reports from bus errors
    include_priv_tests: bool
    exclude: list[str] = field(default_factory=list)

    @property
    def root(self) -> Path:
        return self.path.parent

    @property
    def clint_base(self) -> int:
        return self.memory.io_base

    @property
    def host_base(self) -> int:
        return self.memory.io_base + 0x0100_0000


def parse_filelist(path: Path, variables: dict[str, str], _chain: tuple[Path, ...] = ()
                   ) -> tuple[list[Path], list[Path], dict[str, str]]:
    """Parse a Verilog .f file: files, +incdir+, +define+ and nested -f/-F files.

    ${VAR} references are expanded; relative paths resolve against the directory of the
    filelist that contains them (for both -f and -F, so filelists work from any cwd).
    """
    if path in _chain:
        raise ManifestError(f"{path}: filelist includes itself")
    if not path.is_file():
        raise ManifestError(f"filelist not found: {path}")
    files: list[Path] = []
    incdirs: list[Path] = []
    defines: dict[str, str] = {}
    base = path.parent
    for lineno, raw in enumerate(path.read_text().splitlines(), 1):
        line = raw.split("//", 1)[0].split("#", 1)[0].strip()
        if not line:
            continue
        toks = expand_vars(line, variables, f"{path}:{lineno}").split()
        i = 0
        while i < len(toks):
            tok = toks[i]
            if tok.startswith("+incdir+"):
                incdirs += [_resolve(base, d) for d in tok[len("+incdir+") :].split("+") if d]
            elif tok.startswith("+define+"):
                for d in tok[len("+define+") :].split("+"):
                    k, _, v = d.partition("=")
                    defines[k] = v
            elif tok in ("-f", "-F"):
                if i + 1 >= len(toks):
                    raise ManifestError(f"{path}:{lineno}: {tok} needs a file name")
                i += 1
                f, inc, d = parse_filelist(_resolve(base, toks[i]), variables, (*_chain, path))
                files += f
                incdirs += inc
                defines.update(d)
            elif tok.startswith("-"):
                raise ManifestError(f"{path}:{lineno}: unsupported filelist option {tok!r}")
            else:
                files.append(_resolve(base, tok))
            i += 1
    return files, incdirs, defines


def _resolve(base: Path, p: str) -> Path:
    q = Path(os.path.expanduser(p))
    return (q if q.is_absolute() else base / q).resolve()


def _int(v: Any, key: str) -> int:
    if isinstance(v, int):
        return v
    try:
        return int(str(v).replace("_", ""), 0)
    except ValueError:
        raise ManifestError(f"{key}: expected an integer, got {v!r}") from None


def _expand_tree(obj: Any, variables: dict[str, str], where: str) -> Any:
    if isinstance(obj, str):
        return expand_vars(obj, variables, where)
    if isinstance(obj, list):
        return [_expand_tree(x, variables, where) for x in obj]
    if isinstance(obj, dict):
        return {k: _expand_tree(v, variables, where) for k, v in obj.items()}
    return obj


KNOWN_KEYS = {"extends", "name", "isa", "modes", "sm_version", "vars", "rtl", "memory", "params", "sail", "macros",
              "rvmodel_extra", "timeout_cycles", "timeout_seconds", "timer_divider", "access_faults",
              "include_priv_tests", "exclude"}


def _absolutize(entry: str, base: Path) -> str:
    """Make a relative path absolute against the file that wrote it; leave ${VAR}/absolute paths alone."""
    if entry.startswith(("$", "/", "~")):
        return entry
    return str(base / entry)


def _merge(parent: dict[str, Any], child: dict[str, Any]) -> dict[str, Any]:
    """Child overrides parent; nested mappings merge, lists and scalars replace."""
    out = dict(parent)
    for k, v in child.items():
        out[k] = _merge(out[k], v) if isinstance(v, dict) and isinstance(out.get(k), dict) else v
    return out


def _load_raw(path: Path, chain: tuple[Path, ...]) -> dict[str, Any]:
    """Read a manifest and the chain of manifests it extends, with every path made absolute."""
    if path in chain:
        raise ManifestError(f"{path}: circular 'extends'")
    if not path.is_file():
        raise ManifestError(f"DUT manifest not found: {path}")
    try:
        raw = yaml.safe_load(path.read_text()) or {}
    except yaml.YAMLError as e:
        raise ManifestError(f"{path}: invalid YAML: {e}") from None
    if not isinstance(raw, dict):
        raise ManifestError(f"{path}: expected a mapping at top level")
    unknown = set(raw) - KNOWN_KEYS
    if unknown:
        raise ManifestError(f"{path}: unknown keys {sorted(unknown)}")
    base = path.parent
    rtl = raw.get("rtl") or {}
    for key in ("files", "filelists", "include_dirs"):
        if key in rtl:
            rtl[key] = [_absolutize(str(e), base) for e in rtl[key]]
    if raw.get("rvmodel_extra"):
        raw["rvmodel_extra"] = _absolutize(str(raw["rvmodel_extra"]), base)
    parent_ref = raw.pop("extends", None)
    if parent_ref is None:
        return raw
    parent_path = Path(os.path.expanduser(str(parent_ref)))
    parent_path = (parent_path if parent_path.is_absolute() else base / parent_path).resolve()
    return _merge(_load_raw(parent_path, (*chain, path)), raw)


def load_manifest(path: str | Path, variables: dict[str, str] | None = None) -> Manifest:
    path = Path(path).resolve()
    if not path.is_file():
        raise ManifestError(f"DUT manifest not found: {path}")
    variables = {"RVBENCH_DUT_DIR": str(path.parent), **(variables or {})}
    raw = _load_raw(path, ())
    # 'vars' define derived variables, in order, before anything else is expanded.
    for k, v in (raw.get("vars") or {}).items():
        variables.setdefault(str(k), expand_vars(str(v), variables, f"{path}: vars.{k}"))
    # 'params' and 'sail' are passed through verbatim; everything else gets ${VAR} expansion.
    data = {k: (v if k in ("params", "sail") else _expand_tree(v, variables, str(path))) for k, v in raw.items()}
    base = path.parent

    for key in ("name", "isa", "rtl"):
        if key not in data:
            raise ManifestError(f"{path}: missing required key '{key}'")
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", data["name"]):
        raise ManifestError(f"{path}: name must be filesystem-safe, got {data['name']!r}")

    r = data["rtl"]
    if "ports" in r:
        raise ManifestError(f"{path}: rtl.ports was replaced by rtl.instr_port (true: instr_* and data_* "
                            "interfaces, false: data_* only); see docs/dut-interface.md")
    for key in ("top", "bus"):
        if key not in r:
            raise ManifestError(f"{path}: rtl.{key} is required")
    if r["bus"] not in BUSES:
        raise ManifestError(f"{path}: rtl.bus must be one of {BUSES}, got {r['bus']!r}")

    files: list[Path] = []
    incdirs: list[Path] = [_resolve(base, d) for d in r.get("include_dirs", [])]
    defines: dict[str, str] = {}
    for fl in r.get("filelists", []):
        f, i, d = parse_filelist(_resolve(base, fl), variables)
        files += f
        incdirs += i
        defines.update(d)
    for pattern in r.get("files", []):
        full = str(_resolve(base, pattern)) if not Path(pattern).is_absolute() else pattern
        matches = sorted(glob.glob(full, recursive=True))
        if not matches and not glob.has_magic(full):
            raise ManifestError(f"{path}: rtl.files entry does not exist: {full}")
        files += [Path(m).resolve() for m in matches]
    defines.update({str(k): "" if v is None else str(v) for k, v in (r.get("defines") or {}).items()})
    files = list(dict.fromkeys(files))  # nested filelists may list a file twice
    missing = [f for f in files if not f.is_file()]
    if missing:
        raise ManifestError(f"{path}: RTL files not found:\n  " + "\n  ".join(map(str, missing[:10])))
    if not files:
        raise ManifestError(f"{path}: no RTL files given (rtl.files / rtl.filelists)")

    rtl = Rtl(
        top=r["top"],
        bus=r["bus"],
        instr_port=bool(r.get("instr_port", True)),
        addr_width=_int(r.get("addr_width", 32), "rtl.addr_width"),
        data_width=_int(r.get("data_width", 32), "rtl.data_width"),
        id_width=_int(r.get("id_width", 4), "rtl.id_width"),
        axi_atomics=bool(r.get("axi_atomics", False)),
        files=files,
        include_dirs=incdirs,
        defines=defines,
        verilator_flags=[str(x) for x in r.get("verilator_flags", [])],
    )
    if rtl.axi_atomics and rtl.bus != "axi4":
        raise ManifestError(f"{path}: rtl.axi_atomics needs rtl.bus: axi4")
    if rtl.data_width not in (32, 64):
        raise ManifestError(f"{path}: rtl.data_width must be 32 or 64")

    m = data.get("memory") or {}
    ram_base = _int(m.get("ram_base", 0x8000_0000), "memory.ram_base")
    memory = Memory(
        ram_base=ram_base,
        ram_size=_int(m.get("ram_size", 0x1000_0000), "memory.ram_size"),
        reset_vector=_int(m.get("reset_vector", ram_base), "memory.reset_vector"),
        io_base=_int(m.get("io_base", 0x0200_0000), "memory.io_base"),
    )
    if not memory.ram_base <= memory.reset_vector < memory.ram_base + memory.ram_size:
        raise ManifestError(f"{path}: memory.reset_vector must lie inside RAM")
    io_end = memory.io_base + 0x0200_0000
    if memory.io_base < memory.ram_base + memory.ram_size and memory.ram_base < io_end:
        raise ManifestError(f"{path}: the IO window [io_base, io_base+32MiB) overlaps RAM")

    faults = [str(x).lower() for x in data.get("access_faults", [])]
    if not set(faults) <= {"load", "store", "fetch"}:
        raise ManifestError(f"{path}: access_faults must be a subset of [load, store, fetch]")
    modes = [str(x).upper() for x in data.get("modes", ["M"])]
    if not set(modes) <= {"M", "S", "U"}:
        raise ManifestError(f"{path}: modes must be a subset of [M, S, U]")

    extra = data.get("rvmodel_extra")
    timeout_seconds = _int(data.get("timeout_seconds", 3600), "timeout_seconds")
    if timeout_seconds <= 0:
        raise ManifestError(f"{path}: timeout_seconds must be greater than 0")
    return Manifest(
        path=path,
        name=data["name"],
        isa=str(data["isa"]),
        modes=modes,
        sm_version=str(data.get("sm_version", "1.12.0")),
        rtl=rtl,
        memory=memory,
        params=data.get("params") or {},
        sail=data.get("sail") or {},
        macros={str(k): str(v) for k, v in (data.get("macros") or {}).items()},
        rvmodel_extra=_resolve(base, extra) if extra else None,
        timeout_cycles=_int(data.get("timeout_cycles", 2_000_000), "timeout_cycles"),
        timeout_seconds=timeout_seconds,
        access_faults=faults,
        timer_divider=max(1, _int(data.get("timer_divider", 16), "timer_divider")),
        include_priv_tests=bool(data.get("include_priv_tests", True)),
        exclude=[str(x) for x in data.get("exclude", [])],
    )
