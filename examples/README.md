# Example DUT integrations

Each directory holds what a CPU project would add: a wrapper (`*_rvbench.sv`) and a
manifest (`rvbench.yaml`). The CPU sources stay in their own checkout, passed with `-D`.

| Example | Core / ISA | Bus | Manifest(s) |
| ------- | ---------- | --- | ----------- |
| `cv32e40p/` | OpenHW CV32E40P, RV32IMC, M-mode | OBI instr + data; AXI4-Lite and AXI4 through `obi2axi.sv` | `rvbench.yaml`, `rvbench-axi4lite.yaml`, `rvbench-axi4.yaml` |
| `ibex/` | lowRISC Ibex (e9f5534), RV32IMC + B + Zbc/Zbk* + Zcb, M+U, 16 PMP | OBI instr + data | `rvbench.yaml` |
| `ibex/` | Ibex as RV32E + B + Zcb, M-mode | OBI instr + data | `rvbench-rv32e.yaml` (try `--isa rv32emc`) |
| `cva6/` | OpenHW CVA6 `fpga_linux_cv64a6`, RV64GC + B + Zbc/Zbk*/Zkn* + Zcb/Zicbom/Zicond, M+S+U, Sv39, 8 PMP | AXI4 data only (shared fetch), 64-bit, AXI5 atomics | `rvbench.yaml` |

```bash
rvbench run --dut examples/cv32e40p/rvbench.yaml -D CV32E40P_DIR=/path/to/cv32e40p
rvbench run --dut examples/ibex/rvbench.yaml     -D IBEX_DIR=/path/to/ibex
rvbench run --dut examples/ibex/rvbench-rv32e.yaml -D IBEX_DIR=/path/to/ibex --isa rv32emc
rvbench run --dut examples/cva6/rvbench.yaml     -D CVA6_DIR=/path/to/cva6
```

Notes per core:

- **CV32E40P**: the core's own `cv32e40p_manifest.flist` is used as is (`vars:` provides
  its `DESIGN_RTL_DIR`).
- **Ibex**: `ibex.f` was exported once from FuseSoC (`lowrisc:ibex:ibex_simple_system`) and
  trimmed to the core. Ibex boots at `boot_addr + 0x80`, so `reset_vector` is
  `ram_base + 0x80`. `menvcfg.FIOM` is read-only zero (a `sail:` override).
- **CVA6**: uses CVA6's `core/Flist.cva6` (nested `-F`) and needs CVA6's submodule patches
  (`./cook.py git-dependencies`). The wrapper ties CVXIF to "no coprocessor" with all
  ready signals high; tying it to zero hangs the core on illegal instructions.

## Validation (rvbench at its first version, ACT4 47f115f, Verilator 5.054, xPack GCC 15.2, Sail 0.17.1)

| Run | Tests | Result |
| --- | ----: | ------ |
| CV32E40P on OBI, AXI4-Lite, AXI4, each with `--stall 30` | 141 | all pass |
| Ibex `rvbench.yaml` | 281 | all pass |
| Ibex `rvbench-rv32e.yaml` / with `--isa rv32emc` | 117 / 77 | all pass |
| CVA6 cv64a6 (F/D 200, PMP 81, Sv 51, Interrupts 47, Zaamo/Zalrsc 22, ...) | 689 | all pass |

A deliberately broken CV32E40P wrapper (data bit 31 forced to 0) fails and times out as expected.
