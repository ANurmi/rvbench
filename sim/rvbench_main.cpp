// SPDX-License-Identifier: Apache-2.0
// rvbench simulation driver.
//
//   Vrvbench_tb --elf test.elf [--timeout CYCLES] [--trace waves.fst] [--io-base ADDR]
//               [--ram-base ADDR] [--ram-size BYTES] [--stall PERCENT] [--mtime-div N]
//               [--trace-bus] [--quiet] [+verilator+seed+N ...]
//
// Exit status: 0 pass, 1 fail (HALT with fail code), 2 timeout, 3 setup error.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <stdexcept>
#include <string>

#include "Vrvbench_tb.h"
#include "rvbench_elf.h"
#include "rvbench_mem.h"
#include "verilated.h"
#if VM_TRACE_FST
#include "verilated_fst_c.h"
#endif

namespace {
struct Options {
  std::string elf;
  std::string trace;
  uint64_t timeout = 2000000;
  uint64_t io_base = 0x02000000;
  uint64_t ram_base = 0x80000000;
  uint64_t ram_size = 0x10000000;
  unsigned stall = 0;
  unsigned mtime_div = 1;
  bool quiet = false;
  bool trace_bus = false;
};

[[noreturn]] void usage(const char* msg) {
  std::fprintf(stderr, "rvbench: %s\nusage: Vrvbench_tb --elf FILE [--timeout N] [--trace FILE.fst] "
                       "[--io-base ADDR] [--ram-base ADDR] [--ram-size N] [--stall PCT] [--mtime-div N] [--trace-bus] [--quiet]\n", msg);
  std::exit(3);
}

Options parse(int argc, char** argv) {
  Options o;
  for (int i = 1; i < argc; ++i) {
    std::string a = argv[i];
    auto value = [&]() -> std::string {
      if (i + 1 >= argc) usage(("missing value for " + a).c_str());
      return argv[++i];
    };
    if (a == "--elf") o.elf = value();
    else if (a == "--trace") o.trace = value();
    else if (a == "--timeout") o.timeout = std::strtoull(value().c_str(), nullptr, 0);
    else if (a == "--io-base") o.io_base = std::strtoull(value().c_str(), nullptr, 0);
    else if (a == "--ram-base") o.ram_base = std::strtoull(value().c_str(), nullptr, 0);
    else if (a == "--ram-size") o.ram_size = std::strtoull(value().c_str(), nullptr, 0);
    else if (a == "--stall") o.stall = unsigned(std::strtoul(value().c_str(), nullptr, 0));
    else if (a == "--mtime-div") o.mtime_div = unsigned(std::strtoul(value().c_str(), nullptr, 0));
    else if (a == "--quiet") o.quiet = true;
    else if (a == "--trace-bus") o.trace_bus = true;
    else if (a[0] == '+') continue;  // Verilator plusargs
    else usage(("unknown option " + a).c_str());
  }
  if (o.elf.empty()) usage("--elf is required");
  if (o.mtime_div == 0) o.mtime_div = 1;
  return o;
}
}  // namespace

int main(int argc, char** argv) {
  Options opt = parse(argc, argv);
  auto ctx = std::make_unique<VerilatedContext>();
  ctx->commandArgs(argc, argv);
  auto& plat = rvbench::platform();
  plat.io_base = opt.io_base;
  plat.ram_base = opt.ram_base;
  plat.ram_size = opt.ram_size;
  plat.stall_pct = opt.stall > 100 ? 100 : opt.stall;
  plat.echo_console = !opt.quiet;
  plat.trace_bus = opt.trace_bus;

  try {
    rvbench::load_elf(opt.elf, plat.mem);
  } catch (const std::exception& e) {
    std::fprintf(stderr, "rvbench: %s\n", e.what());
    return 3;
  }

  auto top = std::make_unique<Vrvbench_tb>(ctx.get());
#if VM_TRACE_FST
  std::unique_ptr<VerilatedFstC> tfp;
  if (!opt.trace.empty()) {
    ctx->traceEverOn(true);
    tfp = std::make_unique<VerilatedFstC>();
    top->trace(tfp.get(), 99);
    tfp->open(opt.trace.c_str());
  }
#else
  if (!opt.trace.empty()) std::fprintf(stderr, "rvbench: built without tracing; rebuild with --waves\n");
#endif

  auto step = [&](int clk) {
    top->clk_i = clk;
    top->eval();
#if VM_TRACE_FST
    if (tfp) tfp->dump(ctx->time());
#endif
    ctx->timeInc(1);
  };

  // Start with reset released and then assert it, so asynchronous resets see a real negedge
  // (DUTs with gated clocks may not get a clock edge during reset).
  top->rst_ni = 1;
  step(0);
  top->rst_ni = 0;
  for (int i = 0; i < 10; ++i) {
    step(0);
    step(1);
  }
  step(0);
  top->rst_ni = 1;

  uint64_t cycle = 0;
  int drain = -1;  // cycles to run after HALT so pending bus writes and console output settle
  while (!ctx->gotFinish() && cycle < opt.timeout) {
    step(0);
    step(1);
    if (++cycle % opt.mtime_div == 0) plat.tick();
    if (plat.halted) {
      if (drain < 0) drain = 8;
      if (drain-- == 0) break;
    }
  }
  top->final();
#if VM_TRACE_FST
  if (tfp) tfp->close();
#endif
  std::fflush(stdout);

  if (!plat.halted) {
    std::fprintf(stderr, "rvbench: TIMEOUT after %llu cycles (%s)\n", (unsigned long long)cycle, opt.elf.c_str());
    return 2;
  }
  bool pass = plat.halt_value == 1;
  std::fprintf(stderr, "rvbench: %s after %llu cycles, halt value 0x%x, %zu memory pages\n", pass ? "PASS" : "FAIL",
               (unsigned long long)cycle, plat.halt_value, plat.mem.pages());
  return pass ? 0 : 1;
}
