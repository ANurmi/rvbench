# DUT interface and testbench platform

A CPU joins rvbench through a thin **wrapper module** that exposes one of three
standard bus contracts. rvbench supplies everything else: the testbench top
(`hw/rvbench_tb.sv`), protocol slaves, an associative memory, a CLINT, a host block
for halt/console/interrupts, the ELF loader and the run loop (all of it in `hw/` and
`sim/`).

## Common ports

| Port          | Dir | Width   | Meaning                                                        |
| ------------- | --- | ------- | -------------------------------------------------------------- |
| `clk_i`       | in  | 1       | clock                                                          |
| `rst_ni`      | in  | 1       | active-low reset, asserted for 10 cycles (with a real negedge) |
| `boot_addr_i` | in  | `AW`    | the manifest's `memory.reset_vector`                           |
| `irq_i`       | in  | 32      | interrupts in `mip` positions: 3 MSIP, 7 MTIP, 9 SEIP, 11 MEIP |

Use `boot_addr_i` or ignore it if the reset vector is hard-wired (then set
`memory.reset_vector` to match). Map `irq_i` bits onto the core's interrupt inputs.

## Bus ports

The wrapper has two master interfaces, each served by its own slave on the same
memory map:

- an **instruction interface**, prefix `instr_`: read-only, used for instruction fetch;
- a **data interface**, prefix `data_`: loads, stores and atomics.

A core with one bus shared by fetch and data (like CVA6) sets `rtl.instr_port: false`
and has only the data interface. Both interfaces use the protocol of `rtl.bus`.
Widths come from the manifest: `AW = rtl.addr_width`, `DW = rtl.data_width` (32 or
64), `IDW = rtl.id_width`. Every signal is a plain vector of the width given.

### `bus: obi`

| Instruction (`instr_`)                    | Data (`data_`)                                         |
| ----------------------------------------- | ------------------------------------------------------ |
| `req_o`, `gnt_i`, `addr_o[AW]`            | `req_o`, `gnt_i`, `addr_o[AW]`, `we_o`, `be_o[DW/8]`, `wdata_o[DW]` |
| `rvalid_i`, `rdata_i[DW]`, `err_i`        | `rvalid_i`, `rdata_i[DW]`, `err_i`                     |

These are the names of Ibex's and CV32E40P's own ports, so their wrappers connect them
by name. The slave grants in the same cycle (unless stalled) and answers every granted
request in the next cycle, in order, so any number of outstanding requests works.

### `bus: axi4lite`

| Instruction (`instr_`)                                  | Data (`data_`)                                       |
| ------------------------------------------------------- | ---------------------------------------------------- |
|                                                         | `awvalid_o`, `awready_i`, `awaddr_o`, `awprot_o`     |
|                                                         | `wvalid_o`, `wready_i`, `wdata_o`, `wstrb_o`         |
|                                                         | `bvalid_i`, `bready_o`, `bresp_i`                    |
| `arvalid_o`, `arready_i`, `araddr_o`, `arprot_o`        | `arvalid_o`, `arready_i`, `araddr_o`, `arprot_o`     |
| `rvalid_i`, `rready_o`, `rdata_i`, `rresp_i`            | `rvalid_i`, `rready_o`, `rdata_i`, `rresp_i`         |

### `bus: axi4`

AXI4-Lite's signals minus `prot`, plus `awid_o`, `awlen_o`, `awsize_o`, `awburst_o`,
`wlast_o`, `bid_i`, `arid_o`, `arlen_o`, `arsize_o`, `arburst_o`, `rid_i`, `rlast_i`
(the instruction interface again has only the AR and R ones). FIXED, INCR and WRAP
bursts and narrow transfers are supported; one read and one write burst are in flight
at a time per interface.

With `rtl.axi_atomics: true` the data interface also has `data_awlock_o`,
`data_awatop_o[6]` and `data_arlock_o`:

- AXI5 AtomicStore, AtomicLoad (ADD, CLR, EOR, SET, SMAX, SMIN, UMAX, UMIN) and
  AtomicSwap, single beat. AtomicLoad and AtomicSwap return the old value as one R
  beat with the AW ID.
- Exclusive read sets the reservation and answers `EXOKAY`; exclusive write is
  performed and answered `EXOKAY` only if it matches, otherwise answered `OKAY`. As
  in Sail's default, ordinary stores do not clear the reservation.

### Errors and stalls

Accesses outside RAM and the IO window answer with OBI `err` / AXI `SLVERR`.
Declare `access_faults: [load, store, fetch]` in the manifest for the kinds the core
turns into access-fault exceptions, and ACT4's access-fault tests run.

`rvbench run --stall N` makes every slave withhold grant/ready on N % of cycles.

## Platform

| Region / register                | Address                         |
| -------------------------------- | ------------------------------- |
| RAM (associative, sparse)        | `memory.ram_base`, `ram_size`   |
| CLINT `msip`                     | `io_base + 0x0000`              |
| CLINT `mtimecmp` (64-bit)        | `io_base + 0x4000`              |
| CLINT `mtime` (64-bit)           | `io_base + 0xBFF8`              |
| host `HALT` (1 pass, `(c<<1)\|1` fail) | `io_base + 0x0100_0000`   |
| host `PUTC`                      | `io_base + 0x0100_0004`         |
| host `IRQ_SET` / `IRQ_CLR` (mask of `irq_i` bits) | `io_base + 0x0100_0008` / `+0x0C` |

`io_base` defaults to `0x0200_0000`; the IO window is 32 MiB. `mtime` advances once
every `timer_divider` clocks (default 16). The generated `rvmodel_macros.h`, linker
script and `sail.json` all use these addresses.

RAM is a hash map of 4 KiB pages: unwritten memory reads as zero and all-zero pages
of an ELF are not stored, so large, mostly empty images (the ACT4 JAL/JALR tests)
cost nothing, and `ram_size` can be generous.

## Simulator

`rvbench build` prints the path of the simulator, which can also be run directly:

```
Vrvbench_tb --elf FILE [--timeout CYCLES] [--trace FILE.fst] [--io-base A]
            [--ram-base A] [--ram-size N] [--mtime-div N] [--stall PCT] [--trace-bus] [--quiet]
```

Exit status 0 = pass, 1 = fail, 2 = timeout, 3 = setup error. `--trace` needs a build
with `--waves`. `--trace-bus` logs every bus access, which is the quickest way to see
what a new core does after reset.
