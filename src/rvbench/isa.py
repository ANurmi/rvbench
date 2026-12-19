# SPDX-License-Identifier: Apache-2.0
"""Parse RISC-V ISA strings (``rv32emc``, ``rv32imac_zicsr_zba``) into UDB extension sets.

The result is the full set of *implemented* extensions with the implications the
specification defines (``c`` -> ``Zca``, ``m`` -> ``Zmmul``, ...), so that ACT4's
test selection sees what a real hart with that ISA implements.
"""

from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass

# Versions as known to the riscv-unified-db bundled with the pinned ACT4.
# Unknown multi-letter extensions default to "1.0.0"; UDB validation catches mistakes.
EXTENSION_VERSIONS: dict[str, str] = {
    "I": "2.1",
    "M": "2.0",
    "A": "2.1.0",
    "F": "2.2.0",
    "D": "2.2.0",
    "Q": "2.2.0",
    "C": "2.0",
    "B": "1.0.0",
    "V": "1.0.0",
    "H": "1.0.0",
    "S": "1.12.0",
    "U": "1.0.0",
    "Sm": "1.12.0",
    "Zicsr": "2.0",
    "Zifencei": "2.0",
    "Zicntr": "2.0",
    "Zihpm": "2.0.0",
    "Zihintpause": "2.0.0",
    "Zmmul": "1.0.0",
    "Zaamo": "1.0.0",
    "Zalrsc": "1.0.0",
    "Zicond": "1.0",
}

# Extensions implied by another extension (transitively closed in expand()).
IMPLIES: dict[str, tuple[str, ...]] = {
    "M": ("Zmmul",),
    "A": ("Zaamo", "Zalrsc"),
    "F": ("Zicsr",),
    "D": ("F",),
    "Q": ("D",),
    "B": ("Zba", "Zbb", "Zbs"),
    "Zcb": ("Zca",),
    "Zcf": ("Zca", "F"),
    "Zcd": ("Zca", "D"),
    "Zicntr": ("Zicsr",),
    "Zihpm": ("Zicsr",),
    "Zfh": ("Zfhmin",),
    "Zfhmin": ("F",),
    "Zfa": ("F",),
    "Zkn": ("Zbkb", "Zbkc", "Zbkx", "Zkne", "Zknd", "Zknh"),
    "Zks": ("Zbkb", "Zbkc", "Zbkx", "Zksed", "Zksh"),
    "Zk": ("Zkn", "Zkr", "Zkt"),
    "H": ("S",),
    "S": ("U",),
}

SINGLE_LETTER = "imafdqcbvh"
_ISA_RE = re.compile(r"^rv(32|64)([a-z]+)((?:_[a-z][a-z0-9]*)*)$")


class IsaError(ValueError):
    pass


@dataclass(frozen=True)
class Isa:
    xlen: int
    embedded: bool  # RV32E/RV64E base
    extensions: frozenset[str]  # UDB names, implications applied
    text: str  # the canonical string as given (lower case)

    @property
    def tag(self) -> str:
        """Short filesystem-safe identifier: the ISA string, or a prefix and a hash if it is long."""
        if len(self.text) <= 32:
            return self.text
        return f"{self.text[:20]}-{hashlib.sha1(self.text.encode()).hexdigest()[:8]}"

    def has(self, ext: str) -> bool:
        return ext in self.extensions


def _canonical_multi(name: str) -> str:
    """'zicsr' -> 'Zicsr', 'smepmp' -> 'Smepmp'."""
    return name[0].upper() + name[1:]


def expand(exts: set[str], xlen: int) -> set[str]:
    out = set(exts)
    changed = True
    while changed:
        changed = False
        for e in list(out):
            for imp in IMPLIES.get(e, ()):
                if imp not in out:
                    out.add(imp)
                    changed = True
        # C is a shorthand whose meaning depends on F/D (RV32 only for Zcf).
        if "C" in out:
            want = {"Zca"}
            if "F" in out and xlen == 32:
                want.add("Zcf")
            if "D" in out:
                want.add("Zcd")
            if not want <= out:
                out |= want
                changed = True
    return out


def parse_isa(text: str) -> Isa:
    s = text.strip().lower()
    m = _ISA_RE.match(s)
    if not m:
        raise IsaError(f"malformed ISA string {text!r} (expected e.g. rv32imc or rv32i_zicsr_zifencei)")
    xlen = int(m.group(1))
    letters, multi = m.group(2), m.group(3)

    base, rest = letters[0], letters[1:]
    exts: set[str] = set()
    if base == "i":
        exts.add("I")
    elif base == "e":
        exts.add("I")  # UDB models RV32E as I with 16 registers; see Isa.embedded
    elif base == "g":
        exts |= {"I", "M", "A", "F", "D", "Zicsr", "Zifencei"}
    else:
        raise IsaError(f"{text!r}: base must be i, e or g, got {base!r}")

    for ch in rest:
        if ch not in SINGLE_LETTER:
            hint = " (privilege modes are set with 'modes' in the DUT manifest)" if ch in "su" else ""
            raise IsaError(f"{text!r}: unknown single-letter extension {ch!r}{hint}")
        exts.add(ch.upper())

    for part in filter(None, multi.split("_")):
        if part[0] not in "zsx":
            raise IsaError(f"{text!r}: multi-letter extension {part!r} must start with z, s or x")
        exts.add(_canonical_multi(part))

    embedded = base == "e"
    if embedded and xlen == 64 and "D" in exts:
        raise IsaError(f"{text!r}: RV64E cannot implement D")
    return Isa(xlen=xlen, embedded=embedded, extensions=frozenset(expand(exts, xlen)), text=s)


def version_of(ext: str) -> str:
    return EXTENSION_VERSIONS.get(ext, "1.0.0")
