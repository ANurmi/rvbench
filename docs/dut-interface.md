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

All bus signals are packed arrays with one element per master port
(`[N-1:0]`, `N = rtl.ports`). Widths come from the manifest: `AW = rtl.addr_width`,
`DW = rtl.data_width` (32 or 64), `IDW = rtl.id_width`. Port 0 is usually instruction
fetch and port 1 data, but every port sees the same memory map.

### `bus: obi`

`obi_req_o`, `obi_gnt_i`, `obi_addr_o[AW]`, `obi_we_o`, `obi_be_o[DW/8]`,
`obi_wdata_o[DW]`, `obi_rvalid_i`, `obi_rdata_i[DW]`, `obi_err_i`.

The slave grants in the same cycle (unless stalled) and answers every granted
request in the next cycle, in order, so any number of outstanding requests works.

### `bus: axi4lite`

`axil_{aw,w,ar}valid_o`, `axil_{aw,w,ar}ready_i`, `axil_awaddr_o`, `axil_awprot_o`,
`axil_wdata_o`, `axil_wstrb_o`, `axil_bvalid_i`, `axil_bready_o`, `axil_bresp_i`,
`axil_araddr_o`, `axil_arprot_o`, `axil_rvalid_i`, `axil_rready_o`, `axil_rdata_i`,
`axil_rresp_i`.

### `bus: axi4`

AXI4-Lite's signals with prefix `axi_`, minus `prot`, plus `axi_awid_o`,
`axi_awlen_o`, `axi_awsize_o`, `axi_awburst_o`, `axi_wlast_o`, `axi_bid_i`,
`axi_arid_o`, `axi_arlen_o`, `axi_arsize_o`, `axi_arburst_o`, `axi_rid_i`,
`axi_rlast_i`. FIXED, INCR and WRAP bursts and narrow transfers are supported; one
read and one write burst are in flight at a time.

With `rtl.axi_atomics: true` the wrapper also has `axi_awlock_o`, `axi_awatop_o[6]`
and `axi_arlock_o`:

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
