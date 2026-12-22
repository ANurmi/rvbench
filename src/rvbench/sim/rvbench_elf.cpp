// SPDX-License-Identifier: Apache-2.0
#include "rvbench_elf.h"

#include <elf.h>

#include <fstream>
#include <iterator>
#include <stdexcept>
#include <vector>

namespace rvbench {

namespace {
template <typename Ehdr, typename Phdr>
uint64_t load(const std::vector<uint8_t>& f, const std::string& path, SparseMemory& mem) {
  if (f.size() < sizeof(Ehdr)) throw std::runtime_error(path + ": truncated ELF header");
  const auto* eh = reinterpret_cast<const Ehdr*>(f.data());
  if (eh->e_machine != EM_RISCV) throw std::runtime_error(path + ": not a RISC-V ELF");
  for (unsigned i = 0; i < eh->e_phnum; ++i) {
    uint64_t off = eh->e_phoff + uint64_t(i) * eh->e_phentsize;
    if (off + sizeof(Phdr) > f.size()) throw std::runtime_error(path + ": truncated program header");
    const auto* ph = reinterpret_cast<const Phdr*>(f.data() + off);
    if (ph->p_type != PT_LOAD || ph->p_filesz == 0) continue;
    if (ph->p_offset + ph->p_filesz > f.size()) throw std::runtime_error(path + ": segment beyond EOF");
    mem.load(ph->p_paddr, f.data() + ph->p_offset, ph->p_filesz);
    // p_memsz > p_filesz (.bss) needs nothing: unwritten memory reads as zero.
  }
  return eh->e_entry;
}
}  // namespace

uint64_t load_elf(const std::string& path, SparseMemory& mem) {
  std::ifstream in(path, std::ios::binary);
  if (!in) throw std::runtime_error("cannot open " + path);
  std::vector<uint8_t> f((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
  if (f.size() < EI_NIDENT || f[EI_MAG0] != ELFMAG0 || f[EI_MAG1] != ELFMAG1 || f[EI_MAG2] != ELFMAG2 ||
      f[EI_MAG3] != ELFMAG3)
    throw std::runtime_error(path + ": not an ELF file");
  if (f[EI_DATA] != ELFDATA2LSB) throw std::runtime_error(path + ": big-endian ELF not supported");
  if (f[EI_CLASS] == ELFCLASS32) return load<Elf32_Ehdr, Elf32_Phdr>(f, path, mem);
  if (f[EI_CLASS] == ELFCLASS64) return load<Elf64_Ehdr, Elf64_Phdr>(f, path, mem);
  throw std::runtime_error(path + ": unknown ELF class");
}

}  // namespace rvbench
