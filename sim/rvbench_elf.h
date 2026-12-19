// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <cstdint>
#include <string>

#include "rvbench_mem.h"

namespace rvbench {

// Load all PT_LOAD segments of a little-endian RISC-V ELF32/ELF64 file at their
// physical addresses. Returns the entry point; throws std::runtime_error on error.
uint64_t load_elf(const std::string& path, SparseMemory& mem);

}  // namespace rvbench
