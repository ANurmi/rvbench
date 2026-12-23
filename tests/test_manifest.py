# SPDX-License-Identifier: Apache-2.0
import textwrap
from pathlib import Path

import pytest

from rvbench.manifest import ManifestError, load_manifest, parse_filelist


def write(path: Path, text: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(textwrap.dedent(text))
    return path


@pytest.fixture
def dut(tmp_path: Path) -> Path:
    """A DUT whose sources live far away from the manifest, reached through a variable."""
    rtl = tmp_path / "elsewhere" / "core"
    write(rtl / "rtl" / "core.sv", "module core; endmodule\n")
    write(rtl / "rtl" / "pkg.sv", "package p; endpackage\n")
    write(rtl / "core.f", "+incdir+${CORE_RTL}/include\n${CORE_RTL}/pkg.sv\n-F nested.f\n")
    write(rtl / "nested.f", "rtl/core.sv  // relative to this filelist\nrtl/pkg.sv\n")
    write(tmp_path / "project" / "verif" / "wrap.sv", "module wrap; endmodule\n")
    return write(tmp_path / "project" / "verif" / "dut.yaml", """\
        name: demo
        isa: rv32imc
        vars:
          CORE_RTL: ${CORE_DIR}/rtl
        rtl:
          top: wrap
          bus: obi
          filelists:
            - ${CORE_DIR}/core.f
          files: [wrap.sv]
        """)


def test_paths_resolve_from_anywhere(dut: Path, tmp_path: Path, monkeypatch):
    monkeypatch.chdir(tmp_path)  # unrelated cwd
    man = load_manifest(dut, {"CORE_DIR": str(tmp_path / "elsewhere" / "core")})
    names = [f.name for f in man.rtl.files]
    assert names == ["pkg.sv", "core.sv", "wrap.sv"]  # nested duplicate of pkg.sv removed
    assert man.rtl.include_dirs[0] == tmp_path / "elsewhere" / "core" / "rtl" / "include"


def test_missing_variable_is_reported(dut: Path):
    with pytest.raises(ManifestError, match="CORE_DIR"):
        load_manifest(dut, {})


def test_extends_merges_and_keeps_parent_relative_paths(dut: Path, tmp_path: Path):
    variant = write(tmp_path / "other" / "variant.yaml", f"""\
        extends: {dut}
        name: demo-axi
        rtl:
          bus: axi4
        """)
    man = load_manifest(variant, {"CORE_DIR": str(tmp_path / "elsewhere" / "core")})
    assert man.name == "demo-axi"
    assert man.rtl.bus == "axi4"
    assert man.rtl.top == "wrap"
    assert (tmp_path / "project" / "verif" / "wrap.sv") in man.rtl.files


def test_unknown_key_rejected(tmp_path: Path):
    m = write(tmp_path / "m.yaml", "name: x\nisa: rv32i\nrtl: {top: t, bus: obi}\nbogus: 1\n")
    with pytest.raises(ManifestError, match="bogus"):
        load_manifest(m)


def test_instr_port(tmp_path: Path):
    write(tmp_path / "w.sv", "module w; endmodule\n")
    m = write(tmp_path / "m.yaml", "name: x\nisa: rv32i\nrtl: {top: w, bus: obi, files: [w.sv]}\n")
    assert load_manifest(m).rtl.instr_port
    m = write(tmp_path / "m.yaml", "name: x\nisa: rv32i\nrtl: {top: w, bus: obi, files: [w.sv], instr_port: false}\n")
    assert not load_manifest(m).rtl.instr_port
    m = write(tmp_path / "m.yaml", "name: x\nisa: rv32i\nrtl: {top: w, bus: obi, files: [w.sv], ports: 2}\n")
    with pytest.raises(ManifestError, match="instr_port"):
        load_manifest(m)


def test_filelist_cycle(tmp_path: Path):
    write(tmp_path / "a.f", "-f b.f\n")
    write(tmp_path / "b.f", "-f a.f\n")
    with pytest.raises(ManifestError, match="includes itself"):
        parse_filelist(tmp_path / "a.f", {})


def test_timeout_seconds(dut: Path):
    defines = {"CORE_DIR": str(dut.parents[2] / "elsewhere" / "core")}
    assert load_manifest(dut, defines).timeout_seconds == 3600
    text = dut.read_text()
    dut.write_text(text + "\ntimeout_seconds: 60\n")
    assert load_manifest(dut, defines).timeout_seconds == 60
    dut.write_text(text + "\ntimeout_seconds: 0\n")
    with pytest.raises(ManifestError, match="timeout_seconds"):
        load_manifest(dut, defines)
