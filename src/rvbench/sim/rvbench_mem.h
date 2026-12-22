// SPDX-License-Identifier: Apache-2.0
// Associative (sparse) memory and the testbench MMIO devices.
//
// Memory is a hash map of 4 KiB pages allocated on first write; unwritten
// addresses read as zero. Images with large mostly-empty regions (such as the
// ACT4 JAL/JALR tests that exercise +-1 MiB jumps) cost only the pages they touch.
//
// Any address outside RAM and the IO window answers with a bus error.
//
// MMIO map (io_base defaults to 0x0200_0000; keep in sync with src/rvbench/configgen.py):
//   io_base + 0x0000      CLINT msip
//   io_base + 0x4000      CLINT mtimecmp (64-bit)
//   io_base + 0xBFF8      CLINT mtime    (64-bit, +1 per clock)
//   io_base + 0x0100_0000 host HALT    write 1 = pass, (code<<1)|1 = fail
//   io_base + 0x0100_0004 host PUTC    write a character to the console
//   io_base + 0x0100_0008 host IRQ_SET write mask: set irq_i bits
//   io_base + 0x0100_000C host IRQ_CLR write mask: clear irq_i bits
#pragma once

#include <array>
#include <cstdint>
#include <memory>
#include <string>
#include <unordered_map>

namespace rvbench {

class SparseMemory {
 public:
  static constexpr uint64_t kPageBits = 12;
  static constexpr uint64_t kPageSize = 1ull << kPageBits;

  uint8_t read8(uint64_t addr) const;
  void write8(uint64_t addr, uint8_t value);
  // Copy a block in; all-zero pages are skipped (memory reads zero by default).
  void load(uint64_t addr, const uint8_t* data, uint64_t len);
  size_t pages() const { return pages_.size(); }

 private:
  using Page = std::array<uint8_t, kPageSize>;
  std::unordered_map<uint64_t, std::unique_ptr<Page>> pages_;
};

struct Platform {
  SparseMemory mem;
  uint64_t io_base = 0x02000000;
  uint64_t ram_base = 0x80000000;
  uint64_t ram_size = 0x10000000;
  uint64_t mtime = 0;
  uint64_t mtimecmp = ~0ull;
  uint32_t msip = 0;
  uint32_t ext_irq = 0;  // bits driven by IRQ_SET / IRQ_CLR
  unsigned stall_pct = 0;

  bool halted = false;
  uint32_t halt_value = 0;
  std::string console;
  bool echo_console = true;
  bool trace_bus = false;  // log every bus access to stderr
  uint64_t reservation = 0;
  bool reservation_valid = false;

  uint64_t read(uint64_t addr, unsigned nbytes);
  void write(uint64_t addr, uint64_t data, uint32_t strb, unsigned nbytes);
  uint32_t irq() const;
  // AXI5 atomic (awatop) on the strobed bytes of an nbytes-wide word; returns the old word.
  uint64_t atomic(uint64_t addr, uint64_t data, uint32_t strb, unsigned nbytes, unsigned atop);
  // Exclusive accesses (AXI lock): one reservation, as for a single hart. Like Sail's default
  // (invalidate_on_same_hart_store = false), ordinary stores do not clear it.
  void reserve(uint64_t addr) { reservation = addr; reservation_valid = true; }
  bool check_reservation(uint64_t addr) {
    bool ok = reservation_valid && reservation == addr;
    reservation_valid = false;
    return ok;
  }
  // Accesses outside RAM and the IO window get a bus error (access fault tests).
  bool bus_error(uint64_t addr) const { return !is_mmio(addr) && addr - ram_base >= ram_size; }
  void tick() { ++mtime; }

 private:
  bool is_mmio(uint64_t addr) const { return addr - io_base < 0x02000000; }
  uint32_t mmio_read32(uint64_t addr);
  void mmio_write32(uint64_t addr, uint32_t data, uint32_t strb);
};

// The single platform instance used by the DPI functions.
Platform& platform();

}  // namespace rvbench
