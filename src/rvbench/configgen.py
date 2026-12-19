# SPDX-License-Identifier: Apache-2.0
"""Generate a complete ACT4 DUT configuration from an ISA string and a DUT manifest.

Outputs (in one directory):
  test_config.yaml   ACT4 framework config
  <name>.yaml        UDB architecture configuration
  sail.json          Sail reference-model configuration
  link.ld            linker script for rvbench's memory map
  rvmodel_macros.h   RVMODEL_* macros targeting rvbench's testbench MMIO

The UDB parameters default to a plain, standards-conforming M-mode hart; every
value can be overridden from the manifest's ``params`` section. The Sail config
is derived from ACT4's own ``sail-rv{32,64}-max`` config, with extensions,
memory map and the parameters below mapped onto it. Anything not mapped can be
set with dotted paths in the manifest's ``sail`` section.
"""

from __future__ import annotations

import copy
import json
import re
import shutil
from collections.abc import Callable
from pathlib import Path
from typing import Any

import yaml

from . import paths
from .isa import Isa, version_of
from .manifest import Manifest

# Offsets inside the host block (Manifest.host_base). Keep in sync with sim/rvbench_mmio.h.
HOST_HALT = 0x00
HOST_PUTC = 0x04
HOST_IRQ_SET = 0x08
HOST_IRQ_CLR = 0x0C
# Sail's own interrupt generator, used only by signature runs on Sail.
SAIL_SIG_OFFSET = 0x0180_0000
IO_SIZE = 0x0200_0000

MISA_LETTERS = ("A", "B", "C", "D", "F", "H", "M", "Q", "S", "U", "V")


# --------------------------------------------------------------------------- UDB


def mode_extensions(man: Manifest) -> set[str]:
    """Extensions implied by the privilege modes in the manifest."""
    exts: set[str] = set()
    if "M" in man.modes:
        exts |= {"Sm", "Zicsr"}  # machine mode cannot exist without CSRs
    if "U" in man.modes:
        exts.add("U")
    if "S" in man.modes:
        exts |= {"S", "U"}
    return exts


def udb_extensions(isa: Isa, man: Manifest) -> list[str]:
    exts = set(isa.extensions) | mode_extensions(man)
    return sorted(exts, key=lambda e: (len(e) > 1, e))


def default_params(isa: Isa, man: Manifest, exts: set[str]) -> dict[str, Any]:
    xlen = isa.xlen
    p: dict[str, Any] = {
        "MXLEN": xlen,
        "PHYS_ADDR_WIDTH": xlen if xlen == 32 else 56,
        "NON_STANDARD_EXTENSION_IMPLEMENTED": False,
        "MISALIGNED_LDST": False,
        "MISALIGNED_LDST_EXCEPTION_PRIORITY": "high",
        "MISALIGNED_MAX_ATOMICITY_GRANULE_SIZE": 0,
        "MISALIGNED_SPLIT_STRATEGY": "custom",
    }
    if "Sm" in exts:
        p |= {
            "MISA_CSR_IMPLEMENTED": True,
            "M_MODE_ENDIANNESS": "little",
            "TRAP_ON_ECALL_FROM_M": True,
            "TRAP_ON_EBREAK": True,
            "TRAP_ON_UNIMPLEMENTED_INSTRUCTION": True,
            "TRAP_ON_RESERVED_INSTRUCTION": True,
            "TRAP_ON_UNIMPLEMENTED_CSR": True,
            "TRAP_ON_ILLEGAL_WLRL": False,
            "REPORT_VA_IN_MTVAL_ON_BREAKPOINT": False,
            "REPORT_VA_IN_MTVAL_ON_LOAD_MISALIGNED": False,
            "REPORT_VA_IN_MTVAL_ON_STORE_AMO_MISALIGNED": False,
            "REPORT_VA_IN_MTVAL_ON_INSTRUCTION_MISALIGNED": False,
            "REPORT_VA_IN_MTVAL_ON_LOAD_ACCESS_FAULT": False,
            "REPORT_VA_IN_MTVAL_ON_STORE_AMO_ACCESS_FAULT": False,
            "REPORT_VA_IN_MTVAL_ON_INSTRUCTION_ACCESS_FAULT": False,
            "REPORT_ENCODING_IN_MTVAL_ON_ILLEGAL_INSTRUCTION": False,
            "MTVAL_WIDTH": xlen,
            "ARCH_ID_VALUE": 0,
            "IMP_ID_VALUE": 0,
            "VENDOR_ID_BANK": 0,
            "VENDOR_ID_OFFSET": 0,
            "MARCHID_IMPLEMENTED": False,
            "MIMPID_IMPLEMENTED": False,
            "MTVEC_MODES": [0, 1],
            "MTVEC_ACCESS": "rw",
            "MTVEC_ILLEGAL_WRITE_BEHAVIOR": "retain",
            "MTVEC_BASE_ALIGNMENT_DIRECT": 4,
            "MTVEC_BASE_ALIGNMENT_VECTORED": 64,
            "MEI_INTR_IMPL": True,
            "MSI_INTR_IMPL": True,
            "MTI_INTR_IMPL": True,
            "WFI_FINITE": False,
            "PRECISE_SYNCHRONOUS_EXCEPTIONS": True,
            "PMA_GRANULARITY": 2,
            "NUM_PMP_ENTRIES": 0,
            "MCOUNTINHIBIT_IMPLEMENTED": False,
            "HPM_EVENTS": [],
            "HPM_COUNTER_EN": [False] * 32,
            "MCOUNTENABLE_EN": [False] * 32,
            "WFI_U_MODE": False,
            "CONFIG_PTR_ADDRESS": 0,
        }
        for letter in MISA_LETTERS:
            if letter in exts:
                p[f"MUTABLE_MISA_{letter}"] = False
    if "U" in exts:
        p |= {"U_MODE_ENDIANNESS": "little", "TRAP_ON_ECALL_FROM_U": True, "UXLEN": [xlen]}
    if "S" in exts:
        p |= {"S_MODE_ENDIANNESS": "little", "TRAP_ON_ECALL_FROM_S": True, "SXLEN": [xlen]}
    if "Zicntr" in exts:
        p["TIME_CSR_IMPLEMENTED"] = False
    if "Zaamo" in exts or "Zalrsc" in exts:
        p |= {
            "MISALIGNED_AMO": False,
            "LRSC_RESERVATION_STRATEGY": "reserve exactly enough to cover the access",
            "LRSC_FAIL_ON_VA_SYNONYM": False,
            "LRSC_MISALIGNED_BEHAVIOR": "always raise access fault",
            "LRSC_FAIL_ON_NON_EXACT_LRSC": False,
        }
    if "F" in exts:
        p |= {"HW_MSTATUS_FS_DIRTY_UPDATE": "precise", "MSTATUS_FS_LEGAL_VALUES": [0, 1, 2, 3]}
    if "V" in exts:
        p |= {"HW_MSTATUS_VS_DIRTY_UPDATE": "precise", "MSTATUS_VS_LEGAL_VALUES": [0, 1, 2, 3]}
    return p


def _drop_inapplicable(p: dict[str, Any]) -> None:
    """UDB rejects parameters whose defining condition is false; remove those after overrides."""
    if not p.get("MARCHID_IMPLEMENTED", True):
        p.pop("ARCH_ID_VALUE", None)
    if not p.get("MIMPID_IMPLEMENTED", True):
        p.pop("IMP_ID_VALUE", None)
    modes = p.get("MTVEC_MODES", [0, 1])
    if 0 not in modes or p.get("MTVEC_ACCESS") == "ro":
        p.pop("MTVEC_BASE_ALIGNMENT_DIRECT", None)
    if 1 not in modes or p.get("MTVEC_ACCESS") == "ro":
        p.pop("MTVEC_BASE_ALIGNMENT_VECTORED", None)
    if not p.get("MCOUNTINHIBIT_IMPLEMENTED", True):
        p.pop("COUNTINHIBIT_EN", None)


def udb_config(isa: Isa, man: Manifest) -> dict[str, Any]:
    exts = udb_extensions(isa, man)
    params = default_params(isa, man, set(exts))
    params.update(man.params)
    params = {k: v for k, v in params.items() if v is not None}  # null in the manifest removes a default
    _drop_inapplicable(params)
    versions = {"Sm": man.sm_version}
    return {
        "$schema": "config_schema.json#",
        "kind": "architecture configuration",
        "type": "fully configured",
        "name": f"{man.name}_{isa.tag}",
        "description": f"rvbench-generated configuration for {man.name} ({isa.text}, modes {''.join(man.modes)})",
        "implemented_extensions": [{"name": e, "version": f"= {versions.get(e, version_of(e))}"} for e in exts],
        "params": params,
    }


# -------------------------------------------------------------------------- Sail


def load_jsonc(path: Path) -> Any:
    """Load JSON with // comments and trailing commas (the format of ACT4's sail.json files)."""
    text = path.read_text()
    text = re.sub(r'("(?:[^"\\]|\\.)*")|//[^\n]*', lambda m: m.group(1) or "", text)
    text = re.sub(r",(\s*[}\]])", r"\1", text)
    return json.loads(text)


def _bits(n_bits: int, value: int) -> dict[str, Any]:
    return {"len": n_bits, "value": hex(value)}


def _mask(bools: list[bool]) -> int:
    return sum(1 << i for i, b in enumerate(bools) if b)


def _region(base: int, size: int, main: bool, misaligned: str | None, amo: str | None = "AccessFault",
            lrsc: str = "AccessFault") -> dict[str, Any]:
    ls = {"None": None} if misaligned is None else {"Some": misaligned}
    return {
        "base": _bits(64, base),
        "size": _bits(64, size),
        "attributes": {
            "mem_type": "MainMemory" if main else "IOMemory",
            "cacheable": main,
            "coherent": True,
            "executable": main,
            "readable": True,
            "writable": True,
            "read_idempotent": main,
            "write_idempotent": main,
            "misaligned_exceptions": {
                "load_store": ls,
                "vector": ls,
                "amo": amo or "AccessFault",
                "lrsc": lrsc,
            },
            "atomic_support": "AMOCASQ" if main else "AMONone",
            "misaligned_atomicity_granule_size_exp": 0,
            "vector_misaligned_atomicity_granule_size_exp": 0,
            "reservability": "RsrvEventual" if main else "RsrvNone",
            "supports_cbo_zero": main,
            "supports_pte_read": main,
            "supports_pte_write": main,
        },
        "include_in_device_tree": main,
    }


def set_dotted(tree: dict[str, Any], dotted: str, value: Any) -> None:
    keys = dotted.split(".")
    node = tree
    for k in keys[:-1]:
        if k not in node or not isinstance(node[k], dict):
            raise KeyError(f"sail override {dotted!r}: no object at {k!r}")
        node = node[k]
    node[keys[-1]] = value


def sail_config(isa: Isa, man: Manifest, udb: dict[str, Any]) -> dict[str, Any]:
    base_file = paths.act4_dir() / "config" / "sail" / f"sail-rv{isa.xlen}-max" / "sail.json"
    cfg = copy.deepcopy(load_jsonc(base_file))
    exts = {e["name"] for e in udb["implemented_extensions"]}
    p = udb["params"]
    xlen = isa.xlen

    b = cfg["base"]
    b["xlen"] = xlen
    b["E"] = isa.embedded
    b["misa"]["implemented"] = bool(p.get("MISA_CSR_IMPLEMENTED", True))
    b["misa"]["has_non_standard_extensions"] = bool(p.get("NON_STANDARD_EXTENSION_IMPLEMENTED", False))
    sm = next((e["version"] for e in udb["implemented_extensions"] if e["name"] == "Sm"), "= 1.12.0")
    minor = sm.split(".")[1] if "." in sm else "12"
    b["privileged_isa_version"] = f"Privileged_ISA_1_{minor}"

    modes = p.get("MTVEC_MODES", [0, 1])
    b["mtvec"]["direct"]["supported"] = 0 in modes
    b["mtvec"]["vectored"]["supported"] = 1 in modes
    b["mtvec"]["direct"]["base_alignment"] = max(2, int(p.get("MTVEC_BASE_ALIGNMENT_DIRECT", 4)).bit_length() - 1)
    b["mtvec"]["vectored"]["base_alignment"] = max(
        2, int(p.get("MTVEC_BASE_ALIGNMENT_VECTORED", 64)).bit_length() - 1
    )
    has_s = "S" in exts
    smodes = p.get("STVEC_MODES", [0, 1])
    b["stvec"]["direct"]["supported"] = has_s and 0 in smodes
    b["stvec"]["vectored"]["supported"] = has_s and 1 in smodes
    b["stvec"]["vectored"]["base_alignment"] = max(
        2, int(p.get("STVEC_BASE_ALIGNMENT_VECTORED", 4)).bit_length() - 1
    )
    b["vstvec"]["direct"]["supported"] = "H" in exts
    b["vstvec"]["vectored"]["supported"] = "H" in exts

    report = {
        "illegal_instruction": "REPORT_ENCODING_IN_MTVAL_ON_ILLEGAL_INSTRUCTION",
        "software_breakpoint": "REPORT_VA_IN_MTVAL_ON_BREAKPOINT",
        "hardware_breakpoint": "REPORT_VA_IN_MTVAL_ON_BREAKPOINT",
        "load_address_misaligned": "REPORT_VA_IN_MTVAL_ON_LOAD_MISALIGNED",
        "samo_address_misaligned": "REPORT_VA_IN_MTVAL_ON_STORE_AMO_MISALIGNED",
        "fetch_address_misaligned": "REPORT_VA_IN_MTVAL_ON_INSTRUCTION_MISALIGNED",
        "load_access_fault": "REPORT_VA_IN_MTVAL_ON_LOAD_ACCESS_FAULT",
        "samo_access_fault": "REPORT_VA_IN_MTVAL_ON_STORE_AMO_ACCESS_FAULT",
        "fetch_access_fault": "REPORT_VA_IN_MTVAL_ON_INSTRUCTION_ACCESS_FAULT",
        "load_page_fault": "REPORT_VA_IN_MTVAL_ON_LOAD_PAGE_FAULT",
        "samo_page_fault": "REPORT_VA_IN_MTVAL_ON_STORE_AMO_PAGE_FAULT",
        "fetch_page_fault": "REPORT_VA_IN_MTVAL_ON_INSTRUCTION_PAGE_FAULT",
    }
    for key in b["xtval_nonzero"]:
        if key != "reserved_exceptions":
            b["xtval_nonzero"][key] = bool(p.get(report.get(key, ""), False)) if key in report else False

    hpm_en = list(p.get("HPM_COUNTER_EN", [False] * 32))
    b["writable_hpm_counters"] = _bits(32, _mask(hpm_en))
    b["hpmcounter_width_bits"] = int(p.get("HPM_COUNTER3_WIDTH", 64))
    b["hpmevent_width_bits"] = 32 if xlen == 32 else 56
    inhibit = p.get("COUNTINHIBIT_EN")
    b["mcountinhibit"]["supported"] = bool(p.get("MCOUNTINHIBIT_IMPLEMENTED", False))
    b["mcountinhibit"]["writable_bits"] = _bits(32, _mask(inhibit) & ~0x2 if inhibit else 0)
    b["mcounteren_writable_bits"] = _bits(32, _mask(p.get("MCOUNTENABLE_EN", [])) if "U" in exts else 0)
    b["scounteren_writable_bits"] = _bits(32, 0xFFFF_FFFF if has_s else 0)
    b["hcounteren_writable_bits"] = _bits(32, 0xFFFF_FFFF if "H" in exts else 0)
    if not has_s:
        b["medeleg"]["delegatable_bits"] = _bits(64, 0)
        b["mideleg"]["delegatable_bits"] = {"len": "xlen", "value": "0x0"}
    fp = "F" in exts
    b["mstatus"]["fs_legal_states"] = "ExtContext_FourState" if fp else "ExtContext_Off"
    b["mstatus"]["vs_legal_states"] = "ExtContext_FourState" if "V" in exts else "ExtContext_Off"

    # Extensions: everything off, then enable what the hart implements.
    for name, node in cfg["extensions"].items():
        if not isinstance(node, dict):
            continue
        if "supported" in node:
            node["supported"] = name in exts
        if "mutable_misa" in node:
            node["mutable_misa"] = bool(p.get(f"MUTABLE_MISA_{name}", False)) and name in exts
        if name == "V":
            node["support_level"] = "Full" if "V" in exts else "Disabled"
        if name == "Stateen":
            for sub in ("Smstateen", "Ssstateen"):
                node[sub]["supported"] = sub in exts
        if name == "S":
            for irq in node.get("interrupts", {}).values():
                irq["supported"] = has_s
        if name == "Sdtrig" and "Sdtrig" not in exts:
            node["num_triggers"] = 0
            node["triggers"] = []
    if "Zicntr" not in exts and "Zicntr" in cfg["extensions"]:
        cfg["extensions"]["Zicntr"]["supported"] = False

    mem = cfg["memory"]
    mem["physaddr_bits"] = int(p.get("PHYS_ADDR_WIDTH", 32 if xlen == 32 else 56))
    n_pmp = int(p.get("NUM_PMP_ENTRIES", 0))
    # Sail implements 0, 16 or 64 PMP CSRs; the hart's own entries are the usable ones.
    mem["pmp"]["count"] = 0 if n_pmp == 0 else (16 if n_pmp <= 16 else 64)
    mem["pmp"]["usable_count"] = int(p.get("NUM_USABLE_PMP_ENTRIES", n_pmp))
    mem["pmp"]["grain"] = max(0, int(p.get("PMP_GRANULARITY", 2)) - 2)  # UDB: log2(bytes); Sail: G
    mem["pmp"]["tor_supported"] = bool(p.get("PMP_TOR_SUPPORTED", True))
    mem["pmp"]["na4_supported"] = bool(p.get("PMP_NA4_SUPPORTED", True))
    mem["pmp"]["napot_supported"] = bool(p.get("PMP_NAPOT_SUPPORTED", True))
    misaligned = None if p.get("MISALIGNED_LDST", False) else "AlignmentException"
    ls = {"None": None} if misaligned is None else {"Some": misaligned}
    mem["misaligned"]["exceptions"]["load_store"] = ls
    mem["misaligned"]["exceptions"]["vector"] = ls
    amo_exc = "AlignmentException" if not p.get("MISALIGNED_AMO", False) else None
    lrsc_exc = {"always raise misaligned exception": "AlignmentException",
                "always raise access fault": "AccessFault"}.get(p.get("LRSC_MISALIGNED_BEHAVIOR", ""), "AccessFault")
    mem["misaligned"]["exceptions"]["amo"] = {"None": None} if amo_exc is None else {"Some": amo_exc}
    mem["misaligned"]["exceptions"]["lrsc"] = {"Some": lrsc_exc}
    regions = [
        _region(man.memory.ram_base, man.memory.ram_size, True, misaligned, amo_exc, lrsc_exc),
        _region(man.memory.io_base, IO_SIZE, False, misaligned, amo_exc, lrsc_exc),
    ]
    mem["regions"] = sorted(regions, key=lambda r: int(r["base"]["value"], 16))  # Sail requires ascending order

    plat = cfg["platform"]
    plat["vendorid"] = (int(p.get("VENDOR_ID_BANK", 0)) << 7) | int(p.get("VENDOR_ID_OFFSET", 0))
    plat["archid"] = int(p.get("ARCH_ID_VALUE", 0))
    plat["impid"] = int(p.get("IMP_ID_VALUE", 0))
    plat["clint"] = {"supported": True, "base": man.clint_base, "size": 0xC0000}
    plat["simple_interrupt_generator"] = {"supported": True, "base": man.memory.io_base + SAIL_SIG_OFFSET}
    mi = plat["interrupts"]["machine"]
    mi["software"]["supported"] = bool(p.get("MSI_INTR_IMPL", True))
    mi["external"]["supported"] = bool(p.get("MEI_INTR_IMPL", True))
    mi["timer"]["supported"] = bool(p.get("MTI_INTR_IMPL", True))
    plat["wfi_available_to_user_mode"] = bool(p.get("WFI_U_MODE", False))
    plat["event_selectors"] = []
    if "CACHE_BLOCK_SIZE" in p:
        plat["cache_block_size_exp"] = int(p["CACHE_BLOCK_SIZE"]).bit_length() - 1

    for dotted, value in man.sail.items():
        set_dotted(cfg, dotted, value)
    return cfg


# ----------------------------------------------------------- linker and macros


def render(template: str, **values: Any) -> str:
    text = (paths.TEMPLATES / template).read_text()
    for k, v in values.items():
        text = text.replace("@" + k + "@", str(v))
    leftover = re.findall(r"@[A-Z_]+@", text)
    if leftover:
        raise RuntimeError(f"{template}: unreplaced placeholders {sorted(set(leftover))}")
    return text


def rvmodel_macros(isa: Isa, man: Manifest, exts: set[str]) -> str:
    host = man.host_base
    clint = man.clint_base
    defaults = {
        "RVMODEL_TIMER_INT_SOON_DELAY": "500",
        "RVMODEL_INTERRUPT_LATENCY": "10",
    }
    defaults.update(man.macros)
    fault_addr = hex(man.memory.ram_base + man.memory.ram_size)  # first address past RAM: bus error
    for kind in man.access_faults:
        defaults.setdefault(f"RVMODEL_ACCESS_FAULT_ADDRESS_{kind.upper()}", fault_addr)
    tunables = "\n".join(f"#define {k} {v}" for k, v in defaults.items())
    extra = f'#include "{man.rvmodel_extra}"' if man.rvmodel_extra else ""
    return render(
        "rvmodel_macros.h.in",
        NAME=man.name,
        ISA=isa.text,
        STANDARD_SM="#define STANDARD_SM_SUPPORTED" if "Sm" in exts else "// no standard machine mode",
        HOST_HALT=hex(host + HOST_HALT),
        HOST_PUTC=hex(host + HOST_PUTC),
        HOST_IRQ_SET=hex(host + HOST_IRQ_SET),
        HOST_IRQ_CLR=hex(host + HOST_IRQ_CLR),
        MSIP=hex(clint),
        MTIMECMP=hex(clint + 0x4000),
        MTIME=hex(clint + 0xBFF8),
        TUNABLES=tunables,
        EXTRA=extra,
    )


def generate(
    isa: Isa,
    man: Manifest,
    outdir: Path,
    toolchain: dict[str, str],
    prune: Callable[[Path], list[str]] | None = None,
) -> Path:
    """Write the configuration and return the path of test_config.yaml.

    ``prune`` (normally act4.prune_udb) edits a UDB yaml in place, removing parameters
    that do not apply to the configuration. The defaults above are deliberately a
    superset, so the riscv-unified-db, not rvbench, decides what applies.
    """
    outdir.mkdir(parents=True, exist_ok=True)
    udb = udb_config(isa, man)
    exts = {e["name"] for e in udb["implemented_extensions"]}
    udb_name = f"{man.name}.yaml"

    udb_text = "# Generated by rvbench. Do not edit.\n---\n" + yaml.safe_dump(
        udb, sort_keys=False, default_flow_style=None, width=120
    )
    if prune is not None:
        raw = outdir / f".{man.name}.unpruned.yaml"
        raw.write_text(udb_text)
        prune(raw)
        udb = yaml.safe_load(raw.read_text())
        udb_text = raw.read_text()
        raw.unlink()
    _write_if_changed(outdir / udb_name, udb_text)
    _write_if_changed(outdir / "sail.json", json.dumps(sail_config(isa, man, udb), indent=2) + "\n")
    _write_if_changed(outdir / "link.ld", render(
        "link.ld.in",
        RAM_ORIGIN=hex(man.memory.ram_base),
        RAM_LENGTH=hex(man.memory.ram_size),
        TEST_BASE=hex(man.memory.reset_vector),
    ))
    _write_if_changed(outdir / "rvmodel_macros.h", rvmodel_macros(isa, man, exts))
    test_config = {
        "name": f"{man.name}-{isa.tag}",
        "compiler_exe": toolchain["gcc"],
        "objdump_exe": toolchain["objdump"],
        "ref_model_exe": toolchain["sail"],
        "udb_config": udb_name,
        "linker_script": "link.ld",
        "dut_include_dir": ".",
        "include_priv_tests": man.include_priv_tests and "Sm" in exts,
    }
    _write_if_changed(outdir / "test_config.yaml", yaml.safe_dump(test_config, sort_keys=False))
    return outdir / "test_config.yaml"


def _write_if_changed(path: Path, text: str) -> None:
    """Keep mtimes stable so ACT4's build cache is not invalidated needlessly."""
    if path.exists() and path.read_text() == text:
        return
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(text)
    shutil.move(tmp, path)
