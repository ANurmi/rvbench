# rvbench

Run the [RISC-V ACT4 architectural tests](https://github.com/riscv-non-isa/riscv-arch-test)
on any CPU with Verilator. A CPU project writes one small wrapper and one YAML
manifest; rvbench generates the ACT4 configuration from the ISA string, builds the
self-checking ELFs, builds a Verilator testbench around the core and runs the tests
in parallel.

```
path/to/rvbench/rvbench run --dut verif/rvbench.yaml --isa rv32emc
```

- **Any location.** The DUT sources, the manifest, the working directory and rvbench
  can all be in different places; paths are resolved relative to the files that
  name them, and `${VAR}`s come from `-D` or the environment.
- **Configuration from the ISA string.** The UDB configuration, `sail.json`, linker
  script and `rvmodel_macros.h` are generated; the core's parameters go in the
  manifest (`params:`).
- **OBI, AXI4-Lite or AXI4** (with optional AXI5 atomics) on one or more ports;
  RV32/RV64, RV32E, 32/64-bit buses.
- **Associative memory**: sparse pages, so huge mostly-empty images cost nothing.

Validated with CV32E40P (RV32IMC, on OBI, AXI4-Lite and AXI4), Ibex (RV32IMC + B +
Zbk*, PMP, U-mode; and RV32E) and CVA6 (RV64GC + B, S/U-mode, Sv39, AXI4 with
atomics): see `examples/`.

## Setup

```bash
git clone --recurse-submodules <rvbench-url>      # or: git submodule update --init
EDA_ROOT=$HOME/eda scripts/install-tools.sh        # Verilator, riscv-none-elf-gcc, Sail
source $HOME/eda/rvbench-env.sh                    # every shell (absolute paths, shareable)
```

Also needed: `uv`, `git`, `make`, and a C++ compiler for Verilator. The first run
creates the ACT4 Python environment and generates the test sources that ACT4 does
not ship into `~/.cache/rvbench` (`RVBENCH_CACHE_DIR` to change), once per ACT4
revision.

## Using it from a CPU project

1. Add rvbench as a submodule (or point at a shared checkout).
2. Write a wrapper exposing rvbench's port contract (`docs/dut-interface.md`).
3. Write a manifest (`docs/manifest.md`); start from an `examples/*/rvbench.yaml`.
4. Run:

```bash
rvbench run   --dut verif/rvbench.yaml -D CPU_DIR=$PWD    # everything the DUT implements
rvbench run   --dut verif/rvbench.yaml --isa rv32i_zicsr  # a subset of the DUT's ISA
rvbench run   --dut verif/rvbench.yaml --tests I-add,M    # ACT4 suites or test groups
rvbench sim   --dut verif/rvbench.yaml --waves path/to/test.elf   # one test, FST waves
rvbench config|elfs|build --dut ...                       # individual steps
```

Results go to `./rvbench-work/<name>/<isa>/results/<selection>/`: `summary.txt`,
`junit.xml` and one log per test. The exit status is 0 only if every test passed.
Useful options: `-j N`, `--stall PCT` (random bus back-pressure), `--timeout CYCLES`,
`--debug` (ACT4 objdumps and Sail traces), `--clean-intermediates`, `--workdir DIR`.

## How it works

```
manifest + --isa ─► configgen ─► UDB yaml, sail.json, link.ld, rvmodel_macros.h
                                    │
ACT4 (submodule, own uv env) ◄──────┘  test selection, Sail signatures ─► self-checking ELFs
                                                                              │
manifest rtl ─► Verilator: hw/rvbench_tb.sv + wrapper + sim/*.cpp ─► Vrvbench_tb ─► run each ELF
```

Each test prints `RVCP-SUMMARY: TEST PASSED/FAILED` through the host block and halts
with a pass/fail code; rvbench uses both.

## Known limitations

- The riscv-unified-db has no `E` extension. For RV32E/RV64E, rvbench selects ACT4's
  `rv32e`/`rv64e` suites itself; ACT4 has no privileged tests for E cores.
- AXI4: one read and one write burst in flight; atomics are single-beat.
- One hart.
