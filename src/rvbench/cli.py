# SPDX-License-Identifier: Apache-2.0
"""rvbench command line.

  rvbench run    --dut DUT.yaml [--isa rv32emc]   config + ELFs + Verilator build + run
  rvbench config --dut DUT.yaml [--isa ...]       generate the ACT4 configuration only
  rvbench elfs   --dut DUT.yaml [--isa ...]       generate configuration and self-checking ELFs
  rvbench build  --dut DUT.yaml                   build the Verilator model only
  rvbench sim    --dut DUT.yaml ELF...            run specific ELFs (e.g. with --waves)
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from . import act4, configgen, runner, simbuild, tools
from .isa import Isa, IsaError, parse_isa
from .log import info
from .manifest import Manifest, ManifestError, load_manifest


def _common(p: argparse.ArgumentParser, *, isa: bool = True) -> None:
    p.add_argument("--dut", required=True, type=Path, help="DUT manifest (YAML)")
    p.add_argument("-D", dest="defines", action="append", default=[], metavar="VAR=VALUE",
                   help="set a ${VAR} used in the manifest (repeatable)")
    p.add_argument("--workdir", type=Path, default=Path(os.environ.get("RVBENCH_WORKDIR", "rvbench-work")),
                   help="output directory (default: ./rvbench-work or $RVBENCH_WORKDIR)")
    p.add_argument("-j", "--jobs", type=int, default=0, help="parallel jobs (default: all CPUs)")
    if isa:
        p.add_argument("--isa", help="ISA to test, e.g. rv32emc (default: the manifest's isa)")
        p.add_argument("--gcc", help="RISC-V gcc to use (default: first of riscv64-unknown-elf-gcc, "
                                     "riscv-none-elf-gcc, riscv32-unknown-elf-gcc on PATH)")


def _selection(p: argparse.ArgumentParser) -> None:
    p.add_argument("--tests", default="", help="comma-separated ACT4 suites or test groups, e.g. I,M or I-add")
    p.add_argument("--exclude", default="", help="comma-separated suites or test groups to skip")
    p.add_argument("--debug", action="store_true", help="ask ACT4 for objdumps, Sail traces and trap reports")
    p.add_argument("--clean-intermediates", action="store_true",
                   help="delete ACT4's intermediate build files after building (saves disk, loses the cache)")


def _seconds(text: str) -> int:
    value = int(text)
    if value <= 0:
        raise argparse.ArgumentTypeError("must be greater than 0")
    return value


def _sim_opts(p: argparse.ArgumentParser) -> None:
    p.add_argument("--waves", action="store_true", help="build with FST tracing and dump waves per test")
    p.add_argument("--timeout", type=int, help="cycle limit per test (default: manifest timeout_cycles)")
    p.add_argument("--wall-timeout", type=_seconds, metavar="SECONDS",
                   help="real-time limit per test, stops a hung simulation (default: manifest timeout_seconds)")
    p.add_argument("--stall", type=int, default=0, help="percent of cycles the bus slaves stall (0-100)")


def build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(prog="rvbench", description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("run", help="generate, build and run the compliance tests")
    _common(p)
    _selection(p)
    _sim_opts(p)
    p = sub.add_parser("config", help="generate the ACT4 configuration only")
    _common(p)
    p = sub.add_parser("elfs", help="generate the configuration and self-checking ELFs")
    _common(p)
    _selection(p)
    p = sub.add_parser("build", help="build the Verilator model only")
    _common(p, isa=False)
    p.add_argument("--waves", action="store_true", help="build with FST tracing")
    p = sub.add_parser("sim", help="run given ELF files on the Verilator model")
    _common(p, isa=False)
    _sim_opts(p)
    p.add_argument("elfs", nargs="+", type=Path)
    return ap


class Session:
    """Paths and parsed inputs shared by all commands."""

    def __init__(self, args: argparse.Namespace):
        variables = {}
        for d in args.defines:
            k, sep, v = d.partition("=")
            if not sep:
                raise ManifestError(f"-D expects VAR=VALUE, got {d!r}")
            variables[k] = v
        self.man: Manifest = load_manifest(args.dut, variables)
        self.args = args
        self.workdir = args.workdir.resolve()
        self.jobs = args.jobs or os.cpu_count() or 1
        # The DUT's ISA (manifest) generates the ACT4 configuration: it states what the hart
        # implements, so tests expect exactly the DUT's behaviour. --isa only selects tests.
        self.dut_isa: Isa = parse_isa(self.man.isa)
        self.sel_isa: Isa = self.dut_isa
        if getattr(args, "isa", None):
            self.sel_isa = parse_isa(args.isa)
            check_selection(self.sel_isa, self.dut_isa)

    @property
    def run_dir(self) -> Path:
        return self.workdir / self.man.name / self.dut_isa.tag

    @property
    def results_dir(self) -> Path:
        return self.run_dir / "results" / self.sel_isa.tag

    def config(self) -> Path:
        tc = configgen.generate(self.dut_isa, self.man, self.run_dir / "config", tools.toolchain(self.args.gcc),
                                prune=act4.prune_udb)
        info(f"ACT4 configuration: {tc.parent}")
        return tc

    def elfs(self, test_config: Path) -> Path:
        vector = any(e == "V" or e.startswith("Zve") for e in self.dut_isa.extensions)
        tests = act4.ensure_tests(act4.default_cache_dir(), self.jobs, vector=vector)
        exclude = ",".join(filter(None, [self.args.exclude, *self.man.exclude]))
        select = None
        if self.sel_isa != self.dut_isa:
            select = set(self.sel_isa.extensions) | configgen.mode_extensions(self.man)
            info(f"Selecting tests for {self.sel_isa.text}: {', '.join(sorted(select))}")
        return act4.build_elfs(test_config, self.run_dir / "act4", tests,
                               embedded=self.sel_isa.embedded or self.dut_isa.embedded,
                               select=select, extensions=self.args.tests, exclude=exclude, jobs=self.jobs,
                               debug=self.args.debug, clean_intermediates=self.args.clean_intermediates)

    def simulator(self, waves: bool) -> Path:
        return simbuild.build(self.man, self.workdir / "sim", waves=waves, jobs=self.jobs)


def check_selection(sel: Isa, dut: Isa) -> None:
    """--isa must describe a subset of what the DUT implements."""
    if sel.xlen != dut.xlen:
        raise IsaError(f"--isa {sel.text} is RV{sel.xlen}, the DUT ({dut.text}) is RV{dut.xlen}")
    if dut.embedded and not sel.embedded:
        raise IsaError(f"--isa {sel.text} needs 32 registers, the DUT ({dut.text}) is an E core")
    extra = sel.extensions - dut.extensions
    if extra:
        raise IsaError(f"--isa {sel.text} includes {', '.join(sorted(extra))}, which the DUT ({dut.text}) "
                       "does not implement. Add them to 'isa' in the DUT manifest if it does.")


def _report(results: list[runner.Result], out_dir: Path) -> int:
    counts: dict[str, int] = {}
    for r in results:
        counts[r.status] = counts.get(r.status, 0) + 1
    summary = ", ".join(f"{n} {s.lower()}" for s, n in sorted(counts.items()))
    info(f"Results: {summary or 'no tests'}  ->  {out_dir / 'summary.txt'}")
    return 0 if results and counts.get("PASS", 0) == len(results) else 1


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        s = Session(args)
        if args.cmd == "config":
            s.config()
            return 0
        if args.cmd == "elfs":
            info(f"ELFs: {s.elfs(s.config())}")
            return 0
        if args.cmd == "build":
            print(s.simulator(args.waves))
            return 0
        timeout = args.timeout or s.man.timeout_cycles
        wall_timeout = args.wall_timeout or s.man.timeout_seconds
        if args.cmd == "sim":
            exe = s.simulator(args.waves)
            out = s.workdir / s.man.name / "sim-runs"
            results = []
            for elf in args.elfs:
                elf = elf.resolve()
                results.append(runner.run_one(exe, elf, elf.parent, out / "logs", timeout_cycles=timeout,
                                              timeout_seconds=wall_timeout, platform=runner.platform_args(s.man),
                                              stall=args.stall, trace_dir=out / "waves" if args.waves else None))
                r = results[-1]
                info(f"{r.status:7} {elf}  log: {r.log}" + (f"  waves: {out / 'waves' / (r.name + '.fst')}"
                                                             if args.waves else ""))
            return 0 if all(r.status == "PASS" for r in results) else 1
        # run
        elf_dir = s.elfs(s.config())
        exe = s.simulator(args.waves)
        out = s.results_dir
        results = runner.run_all(exe, elf_dir, out, jobs=s.jobs, timeout_cycles=timeout,
                                 timeout_seconds=wall_timeout, platform=runner.platform_args(s.man),
                                 stall=args.stall, waves=args.waves)
        return _report(results, out)
    except (ManifestError, IsaError, tools.ToolError, act4.Act4Error, simbuild.SimBuildError,
            FileNotFoundError) as e:
        print(f"rvbench: error: {e}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
