// SPDX-License-Identifier: Apache-2.0
// Memory and MMIO live in C++ (sim/rvbench_mem.cpp): a sparse, associative memory
// plus the CLINT and host block. The bus slaves only translate protocols to these calls.
package rvbench_dpi_pkg;
  // Read nbytes (4 or 8) from an address aligned to nbytes.
  import "DPI-C" function longint unsigned rvbench_read(input longint unsigned addr, input int unsigned nbytes);
  // Write the strobed bytes of data (nbytes wide) to an address aligned to nbytes.
  import "DPI-C" function void rvbench_write(input longint unsigned addr, input longint unsigned data,
                                             input int unsigned strb, input int unsigned nbytes);
  // 1 if the address is outside RAM and the IO window: the slave answers with a bus error.
  import "DPI-C" function bit rvbench_error(input longint unsigned addr);
  // AXI5 atomics and exclusives (used when RVBENCH_AXI_ATOMICS is defined).
  import "DPI-C" function longint unsigned rvbench_atomic(input longint unsigned addr, input longint unsigned data,
                                                          input int unsigned strb, input int unsigned nbytes,
                                                          input int unsigned atop);
  import "DPI-C" function void rvbench_reserve(input longint unsigned addr);
  import "DPI-C" function bit rvbench_check_reservation(input longint unsigned addr);
  // Interrupt lines in mip bit positions (3 MSIP, 7 MTIP, 9 SEIP, 11 MEIP).
  import "DPI-C" function int unsigned rvbench_irq();
  // Percentage (0-100) of cycles a slave withholds ready/grant, from +rvbench_stall=N.
  import "DPI-C" function int unsigned rvbench_stall();
endpackage
