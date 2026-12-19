# SPDX-License-Identifier: Apache-2.0
import sys


def info(msg: str) -> None:
    print(f"[rvbench] {msg}", file=sys.stderr, flush=True)


def warn(msg: str) -> None:
    print(f"[rvbench] warning: {msg}", file=sys.stderr, flush=True)
