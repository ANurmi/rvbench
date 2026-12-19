# SPDX-License-Identifier: Apache-2.0
"""Config generation without the ACT4 environment (UDB pruning is exercised end to end)."""

from pathlib import Path

import pytest
import yaml

from rvbench import configgen
from rvbench.isa import parse_isa
from rvbench.manifest import load_manifest

TOOLS = {"gcc": "riscv-none-elf-gcc", "objdump": "riscv-none-elf-objdump", "sail": "sail_riscv_sim"}


@pytest.fixture
def man(tmp_path: Path):
    (tmp_path / "w.sv").write_text("module w; endmodule\n")
    (tmp_path / "m.yaml").write_text(
        "name: demo\nisa: rv64imac_zicsr\nmodes: [M, U]\naccess_faults: [load]\n"
        "rtl: {top: w, bus: axi4, files: [w.sv]}\n"
        "params: {NUM_PMP_ENTRIES: 8}\n"
        "sail: {base.writable_fiom: false}\n"
    )
    return load_manifest(tmp_path / "m.yaml")


def test_generate_writes_consistent_files(man, tmp_path: Path):
    isa = parse_isa(man.isa)
    tc = configgen.generate(isa, man, tmp_path / "cfg", TOOLS)
    cfg = yaml.safe_load(tc.read_text())
    assert cfg["udb_config"] == "demo.yaml" and cfg["include_priv_tests"] is True

    udb = yaml.safe_load((tmp_path / "cfg" / "demo.yaml").read_text())
    exts = {e["name"] for e in udb["implemented_extensions"]}
    assert {"Sm", "U", "Zicsr", "A", "Zaamo", "Zalrsc", "Zca"} <= exts
    assert udb["params"]["MXLEN"] == 64

    sail = configgen.load_jsonc(tmp_path / "cfg" / "sail.json")
    assert sail["base"]["xlen"] == 64 and sail["base"]["writable_fiom"] is False
    assert sail["extensions"]["U"]["supported"] and not sail["extensions"]["S"]["supported"]
    assert sail["memory"]["pmp"] == {**sail["memory"]["pmp"], "count": 16, "usable_count": 8}
    bases = [int(r["base"]["value"], 16) for r in sail["memory"]["regions"]]
    assert bases == sorted(bases)

    macros = (tmp_path / "cfg" / "rvmodel_macros.h").read_text()
    assert "#define RVMODEL_ACCESS_FAULT_ADDRESS_LOAD 0x90000000" in macros
    assert "#define STANDARD_SM_SUPPORTED" in macros
    assert "RAM_LENGTH = 0x10000000;" in (tmp_path / "cfg" / "link.ld").read_text()


def test_regenerating_keeps_mtimes(man, tmp_path: Path):
    isa = parse_isa(man.isa)
    configgen.generate(isa, man, tmp_path / "cfg", TOOLS)
    before = {p: p.stat().st_mtime_ns for p in (tmp_path / "cfg").iterdir()}
    configgen.generate(isa, man, tmp_path / "cfg", TOOLS)
    assert before == {p: p.stat().st_mtime_ns for p in (tmp_path / "cfg").iterdir()}
