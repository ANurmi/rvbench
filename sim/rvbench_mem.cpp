// SPDX-License-Identifier: Apache-2.0
#include "rvbench_mem.h"

#include <cstdio>
#include <cstring>

namespace rvbench {

namespace {
constexpr uint64_t kMsip = 0x0000;
constexpr uint64_t kMtimecmp = 0x4000;
constexpr uint64_t kMtime = 0xBFF8;
constexpr uint64_t kHost = 0x01000000;
constexpr uint64_t kHalt = kHost + 0x0;
constexpr uint64_t kPutc = kHost + 0x4;
constexpr uint64_t kIrqSet = kHost + 0x8;
constexpr uint64_t kIrqClr = kHost + 0xC;

uint32_t merge(uint32_t old, uint32_t data, uint32_t strb) {
  uint32_t mask = 0;
  for (int i = 0; i < 4; ++i)
    if (strb & (1u << i)) mask |= 0xFFu << (8 * i);
  return (old & ~mask) | (data & mask);
}
}  // namespace

uint8_t SparseMemory::read8(uint64_t addr) const {
  auto it = pages_.find(addr >> kPageBits);
  return it == pages_.end() ? 0 : (*it->second)[addr & (kPageSize - 1)];
}

void SparseMemory::write8(uint64_t addr, uint8_t value) {
  auto& page = pages_[addr >> kPageBits];
  if (!page) {
    if (value == 0) {
      pages_.erase(addr >> kPageBits);
      return;
    }
    page = std::make_unique<Page>();
    page->fill(0);
  }
  (*page)[addr & (kPageSize - 1)] = value;
}

void SparseMemory::load(uint64_t addr, const uint8_t* data, uint64_t len) {
  uint64_t off = 0;
  while (off < len) {
    uint64_t a = addr + off;
    uint64_t chunk = std::min<uint64_t>(kPageSize - (a & (kPageSize - 1)), len - off);
    bool zero = true;
    for (uint64_t i = 0; i < chunk && zero; ++i) zero = data[off + i] == 0;
    if (!zero || pages_.count(a >> kPageBits))
      for (uint64_t i = 0; i < chunk; ++i) write8(a + i, data[off + i]);
    off += chunk;
  }
}

uint64_t Platform::read(uint64_t addr, unsigned nbytes) {
  uint64_t v = 0;
  if (bus_error(addr)) return 0;
  if (is_mmio(addr)) {
    for (unsigned w = 0; w < nbytes; w += 4) v |= uint64_t(mmio_read32(addr + w)) << (8 * w);
    return v;
  }
  for (unsigned i = 0; i < nbytes; ++i) v |= uint64_t(mem.read8(addr + i)) << (8 * i);
  return v;
}

void Platform::write(uint64_t addr, uint64_t data, uint32_t strb, unsigned nbytes) {
  if (bus_error(addr)) return;
  if (is_mmio(addr)) {
    for (unsigned w = 0; w < nbytes; w += 4) {
      uint32_t s = (strb >> w) & 0xF;
      if (s) mmio_write32(addr + w, uint32_t(data >> (8 * w)), s);
    }
    return;
  }
  for (unsigned i = 0; i < nbytes; ++i)
    if (strb & (1u << i)) mem.write8(addr + i, uint8_t(data >> (8 * i)));
}

uint64_t Platform::atomic(uint64_t addr, uint64_t data, uint32_t strb, unsigned nbytes, unsigned atop) {
  uint64_t old = read(addr, nbytes);
  if (!strb) return old;
  unsigned lo = __builtin_ctz(strb), width = __builtin_popcount(strb);  // operand bytes
  unsigned bits = 8 * width;
  uint64_t mask = bits == 64 ? ~0ull : (1ull << bits) - 1;
  uint64_t a = (old >> (8 * lo)) & mask, b = (data >> (8 * lo)) & mask;
  auto sext = [&](uint64_t v) { return bits == 64 ? int64_t(v) : int64_t(v << (64 - bits)) >> (64 - bits); };
  uint64_t r;
  if ((atop & 0x30) == 0x30) {
    r = b;  // AtomicSwap (AtomicCompare is not used by RISC-V AMOs)
  } else {
    switch (atop & 0x7) {
      case 0: r = a + b; break;                            // ADD
      case 1: r = a & ~b; break;                           // CLR
      case 2: r = a ^ b; break;                            // EOR
      case 3: r = a | b; break;                            // SET
      case 4: r = sext(a) > sext(b) ? a : b; break;        // SMAX
      case 5: r = sext(a) < sext(b) ? a : b; break;        // SMIN
      case 6: r = a > b ? a : b; break;                    // UMAX
      default: r = a < b ? a : b; break;                   // UMIN
    }
  }
  write(addr, (r & mask) << (8 * lo), strb, nbytes);
  return old;
}

uint32_t Platform::irq() const {
  uint32_t v = ext_irq;
  if (msip & 1) v |= 1u << 3;
  if (mtime >= mtimecmp) v |= 1u << 7;
  return v;
}

uint32_t Platform::mmio_read32(uint64_t addr) {
  switch (addr - io_base) {
    case kMsip: return msip;
    case kMtimecmp: return uint32_t(mtimecmp);
    case kMtimecmp + 4: return uint32_t(mtimecmp >> 32);
    case kMtime: return uint32_t(mtime);
    case kMtime + 4: return uint32_t(mtime >> 32);
    case kIrqSet: return ext_irq;
    default: return 0;
  }
}

void Platform::mmio_write32(uint64_t addr, uint32_t data, uint32_t strb) {
  switch (addr - io_base) {
    case kMsip: msip = merge(msip, data, strb) & 1; break;
    case kMtimecmp: mtimecmp = (mtimecmp & ~0xFFFFFFFFull) | merge(uint32_t(mtimecmp), data, strb); break;
    case kMtimecmp + 4:
      mtimecmp = (mtimecmp & 0xFFFFFFFFull) | (uint64_t(merge(uint32_t(mtimecmp >> 32), data, strb)) << 32);
      break;
    case kMtime: mtime = (mtime & ~0xFFFFFFFFull) | merge(uint32_t(mtime), data, strb); break;
    case kMtime + 4:
      mtime = (mtime & 0xFFFFFFFFull) | (uint64_t(merge(uint32_t(mtime >> 32), data, strb)) << 32);
      break;
    case kHalt:
      if (!halted) {
        halted = true;
        halt_value = data;
      }
      break;
    case kPutc: {
      char c = char(data & 0xFF);
      console.push_back(c);
      if (echo_console) std::fputc(c, stdout);
      break;
    }
    case kIrqSet: ext_irq |= data; break;
    case kIrqClr: ext_irq &= ~data; break;
    default: break;
  }
}

Platform& platform() {
  static Platform p;
  return p;
}

}  // namespace rvbench

// ---------------------------------------------------------------- DPI exports
extern "C" {
uint64_t rvbench_read(uint64_t addr, uint32_t nbytes) {
  auto& p = rvbench::platform();
  uint64_t v = p.read(addr, nbytes);
  if (p.trace_bus)
    std::fprintf(stderr, "[bus] R %016llx -> %016llx%s\n", (unsigned long long)addr, (unsigned long long)v,
                 p.bus_error(addr) ? " ERR" : "");
  return v;
}
void rvbench_write(uint64_t addr, uint64_t data, uint32_t strb, uint32_t nbytes) {
  auto& p = rvbench::platform();
  if (p.trace_bus)
    std::fprintf(stderr, "[bus] W %016llx <- %016llx strb %02x%s\n", (unsigned long long)addr,
                 (unsigned long long)data, strb, p.bus_error(addr) ? " ERR" : "");
  p.write(addr, data, strb, nbytes);
}
uint32_t rvbench_irq() { return rvbench::platform().irq(); }
uint8_t rvbench_error(uint64_t addr) { return rvbench::platform().bus_error(addr); }
uint64_t rvbench_atomic(uint64_t addr, uint64_t data, uint32_t strb, uint32_t nbytes, uint32_t atop) {
  auto& p = rvbench::platform();
  if (p.trace_bus)
    std::fprintf(stderr, "[bus] A %016llx <- %016llx strb %02x atop %02x\n", (unsigned long long)addr,
                 (unsigned long long)data, strb, atop);
  return p.atomic(addr, data, strb, nbytes, atop);
}
void rvbench_reserve(uint64_t addr) { rvbench::platform().reserve(addr); }
uint8_t rvbench_check_reservation(uint64_t addr) { return rvbench::platform().check_reservation(addr); }
uint32_t rvbench_stall() { return rvbench::platform().stall_pct; }
}
