# DUT manifest reference

The manifest is a YAML file in the CPU project. Relative paths are relative to the
file that contains them. `${VAR}` is looked up in `-D VAR=value`, then in `vars:`,
then in the environment; `${RVBENCH_DUT_DIR}` is the manifest's directory.

```yaml
extends: base.yaml            # optional: merge over another manifest (mappings merge, lists replace)
name: mycpu                   # used in output paths
isa: rv32imc_zicsr_zifencei   # everything the hart implements; generates the ACT4 configuration
modes: [M]                    # privilege modes, subset of [M, S, U]; M adds Sm and Zicsr
sm_version: "1.12.0"          # machine-mode spec version (1.11.0, 1.12.0, 1.13.0)

vars:                         # derived variables, e.g. for a vendor filelist
  DESIGN_RTL_DIR: ${CPU_DIR}/rtl

rtl:
  top: mycpu_rvbench          # wrapper module, see dut-interface.md
  bus: obi                    # obi | axi4lite | axi4
  instr_port: true            # instr_* interface besides data_*; false: one shared bus (data_*)
  addr_width: 32              # AW
  data_width: 32              # DW: 32 or 64
  id_width: 4                 # IDW (axi4)
  axi_atomics: false          # axi4: wrapper has aw_lock/aw_atop/ar_lock
  filelists: [${CPU_DIR}/rtl.f]   # .f files: +incdir+, +define+, -f/-F nesting
  files: [mycpu_rvbench.sv]       # extra files, globs allowed
  include_dirs: []
  defines: {MY_DEFINE: 1}
  verilator_flags: [-Wno-lint]

memory:
  ram_base: 0x80000000
  ram_size: 0x10000000
  reset_vector: 0x80000000    # must be inside RAM; also boot_addr_i
  io_base: 0x02000000         # CLINT and host block (32 MiB window)

access_faults: [load, store]  # kinds of bus error the core turns into access faults
timer_divider: 16             # clocks per mtime tick
timeout_cycles: 2000000       # per test
timeout_seconds: 3600         # real time per test, stops a hung simulation
include_priv_tests: true
exclude: [Sv_Zicbom_sv39]     # ACT4 suites/test groups to always skip

params:                       # UDB parameters; override rvbench's defaults, null removes one
  MISALIGNED_LDST: true
  MTVEC_MODES: [1]

sail:                         # Sail settings with no UDB parameter, as dotted paths into sail.json
  base.writable_fiom: false

macros:                       # extra/overriding RVMODEL_* defines
  RVMODEL_TIMER_INT_SOON_DELAY: "1000"
rvmodel_extra: extra.h        # optional header included at the end of rvmodel_macros.h
```

## How the configuration is made

- **Extensions** come from `isa` (with the implications of the spec: `c` adds `Zca`,
  `m` adds `Zmmul`, `b` adds `Zba Zbb Zbs`, ...) and `modes`.
- **UDB parameters** start from rvbench's defaults for a plain conforming hart
  (`src/rvbench/configgen.py`), then `params:` is applied. The defaults are a superset:
  the riscv-unified-db itself removes the ones that do not apply to the extensions.
  When UDB still needs a value, the error names the parameter.
- **sail.json** starts from ACT4's `sail-rv{32,64}-max` config; extensions, memory
  map, trap-value reporting, `mtvec`/`stvec`, counters, PMP and misaligned behaviour
  are derived from the UDB parameters, then `sail:` is applied.

To start a new core, copy one of `examples/`, list the extensions in `isa`, and fill
`params:` from the core's manual. ACT4's `config/cores/` has verified parameter sets
for many open cores.

## `--isa`

`rvbench run --isa rv32emc` runs only the tests whose extensions are in `rv32emc`
(plus the machine-mode suites of `modes`; skip those with `--exclude Sm`). The
configuration always describes the whole DUT (`isa`), so the tests expect the DUT's
real behaviour. `--isa` must be a subset of `isa`.
