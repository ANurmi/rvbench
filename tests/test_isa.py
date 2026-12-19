# SPDX-License-Identifier: Apache-2.0
import pytest

from rvbench.isa import IsaError, parse_isa


def test_rv32emc():
    isa = parse_isa("rv32emc")
    assert isa.xlen == 32
    assert isa.embedded
    assert isa.extensions == {"I", "M", "Zmmul", "C", "Zca"}


def test_g_expands_and_c_implies_zcf_zcd_on_rv32():
    isa = parse_isa("rv32gc")
    assert {"I", "M", "A", "F", "D", "Zicsr", "Zifencei", "Zaamo", "Zalrsc", "Zca", "Zcf", "Zcd"} <= isa.extensions


def test_rv64_c_with_d_has_no_zcf():
    isa = parse_isa("rv64imafdc")
    assert "Zcd" in isa.extensions
    assert "Zcf" not in isa.extensions


def test_b_and_multi_letter():
    isa = parse_isa("RV32IMCB_Zicsr_zbc_Sv32")
    assert {"B", "Zba", "Zbb", "Zbs", "Zbc", "Zicsr", "Sv32"} <= isa.extensions


@pytest.mark.parametrize("bad", ["rv32", "rv16i", "rv32xi", "rv32imu", "rv32i_qfoo", "rv64ed"])
def test_invalid(bad):
    with pytest.raises(IsaError):
        parse_isa(bad)


def test_tag_is_short_for_long_isas():
    short = parse_isa("rv32imc")
    long_ = parse_isa("rv64imafdcb_zbc_zbkb_zbkc_zbkx_zkne_zknd_zknh_zcb_zicbom_zicond")
    assert short.tag == "rv32imc"
    assert len(long_.tag) <= 32 and long_.tag.startswith("rv64imafdcb")
