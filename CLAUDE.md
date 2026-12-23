# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

rvbench runs the RISC-V ACT4 architectural tests (riscv-arch-test, `act4` branch) on an
arbitrary CPU simulated with Verilator. User docs: `README.md`,
`docs/dut-interface.md`, `docs/manifest.md`.

## Commands

```bash
source ~/eda/rvbench-env.sh               # Verilator, riscv-none-elf-gcc, sail_riscv_sim (scripts/install-tools.sh)
uv run pytest                             # unit tests (no tools needed)
uv run pytest tests/test_isa.py::test_rv32emc
uv run ruff check src tests               # lint (120 columns)
./rvbench run --dut examples/cv32e40p/rvbench.yaml -D CV32E40P_DIR=/path/to/cv32e40p --tests I
./rvbench sim --dut ... --waves path/to/test.elf
<workdir>/sim/<name>-<hash>/Vrvbench_tb --elf x.elf --trace-bus   # raw simulator, logs bus accesses
```

End-to-end validation: run the three `examples/` DUTs (cv32e40p on all three buses with
`--stall 30`, ibex and ibex-rv32e, cva6) and expect every test to pass. Use a fresh workdir
or check `results/*/summary.txt` counts against `act4/*/test_list.md`.

## Architecture

Two Python environments. rvbench's own (`src/rvbench`, managed with uv) never imports ACT4.
ACT4 runs in its own uv project; rvbench reaches it only through `src/rvbench/act4_shim.py`,
executed with `uv run --project <act4>`. The shim may import only the stdlib and ACT4's
dependencies.

ACT4 is not vendored. `paths.act4_dir()` uses `RVBENCH_ACT4_DIR` if set, otherwise
shallow-fetches the pinned `paths.ACT4_REV` once into `<cache>/act4-src-<rev>` (via a
`.partial` dir, renamed when complete). The cache is `RVBENCH_CACHE_DIR`, else
`$XDG_CACHE_HOME/rvbench` (`~/.cache/rvbench`). rvbench's HDL and C++ ship inside the
package (`src/rvbench/hw`, `src/rvbench/sim`, `src/rvbench/templates`) so a `uv add` install works.

Flow (`cli.py` `Session`):
1. `manifest.py` loads the DUT manifest: `extends` merge, path absolutizing per file,
   `${VAR}` expansion (-D, then `vars:`, then env), Verilog filelists with nested `-f/-F`.
2. `configgen.py` generates the ACT4 config from the **manifest's** `isa` + `modes` + `params`.
   UDB defaults are deliberately a superset; `act4.prune_udb` (shim `prune`) lets the
   riscv-unified-db drop out-of-scope params via `check()` conflicts. `sail.json` is ACT4's
   `sail-rv{32,64}-max` with extensions/memory/params mapped on, then manifest `sail:` dotted overrides.
3. `act4.ensure_tests` builds a test tree in `<cache>/act4-tests-<rev>`: checked-in
   suites are **file** symlinks into the ACT4 checkout (ACT4's rglob does not enter symlinked
   dirs); the rest is generated with testgen. Nothing is written into the ACT4 checkout.
4. `act4.build_elfs` clears `elfs/` (ACT4 never deletes deselected ELFs), then runs ACT4's `act`
   through the shim. `--isa` is a *selection* (shim `--select`), never a config change: a
   narrower config would make tests expect traps for CSRs the DUT has.
5. `simbuild.py` builds `src/rvbench/hw/*.sv` + DUT + `src/rvbench/sim/*.cpp` with Verilator,
   cached by a hash of all inputs.
6. `runner.py` runs ELFs in parallel; pass needs halt code 1 and no `RVCP-SUMMARY: TEST FAILED`.
   Two limits per test: cycles (in the simulator) and wall clock (runner: SIGTERM, then SIGKILL).
   Output per test is capped (head+tail): a trapping DUT can print gigabytes.

Testbench: `src/rvbench/hw/rvbench_tb.sv` picks the bus by define (`RVBENCH_BUS_OBI/AXI4LITE/AXI4`);
the wrapper has a read-only `instr_*` and a `data_*` interface (only `data_*` with
`rtl.instr_port: false`), each with its own slave; port names are the protocol's signal names,
with an underscore after the AXI channel (`data_ar_valid_o`).
Slaves call DPI functions in `src/rvbench/sim/rvbench_mem.cpp` (sparse 4 KiB-page memory,
CLINT, host block, bus errors outside RAM/IO, AXI atomics and the reservation).

## Things that must stay in sync

- Host block offsets and the IO window: `configgen.py` (`HOST_*`, `IO_SIZE`), `sim/rvbench_mem.{h,cpp}`,
  `docs/dut-interface.md`.
- Simulator options: `sim/rvbench_main.cpp` and `runner.platform_args`.
- New manifest keys: `KNOWN_KEYS` in `manifest.py`, `Manifest`, `docs/manifest.md`.
- Bumping ACT4: `ACT4_REV` in `paths.py`, and the pinned Sail version in
  `scripts/install-tools.sh` must match `SAIL_VERSION` in ACT4's `Dockerfile` at that revision.

## Gotchas

- RV32E: UDB has no `E`; the shim adds it and keeps only `meta.e_ext` tests, and
  `rvmodel_macros.h` defines `E_SUPPORTED` from the compiler's `__riscv_e`.
- Reset is asserted with a real negedge after time 0; cores with gated clocks (Ibex) need it.
- Sail needs memory regions in ascending order and PMP counts of 0/16/64.
- A test cache built when ACT4 lived elsewhere (e.g. the former `submodules/riscv-arch-test`)
  keeps dangling links for files the new checkout lacks, and its `.rvbench-generated-*` stamp
  stops regeneration: ACT4 then fails with "No such file". Delete `<cache>/act4-tests-<rev>`.
- The repository is owned by another user; git needs `-c safe.directory=<path>`.
