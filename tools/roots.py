"""Looks for code shared by the MIKRON programs and any other 8080 software.

usage: roots.py [--control FILE] PATH...

Only opcodes are compared, without operands, so moved code still matches. A
text file is read as 8080 assembly, any other file as machine code from offsets
0, 1 and 2. For each program the longest common runs are printed. Runs of up to
about 10 instructions are common idioms, such as comparing HL with DE.
"""

import re
import sys
from pathlib import Path

ORIGINAL = Path(__file__).parent.parent / "original"
REGISTERS = "BCDEHLMA"
PAIRS = {"B": 0, "D": 0x10, "H": 0x20, "SP": 0x30, "PSW": 0x30}
CONDITIONS = ["NZ", "Z", "NC", "C", "PO", "PE", "P", "M"]
SHORTEST = 7

FIXED = {
    "NOP": 0, "RLC": 7, "RRC": 0x0F, "RAL": 0x17, "RAR": 0x1F, "DAA": 0x27,
    "CMA": 0x2F, "STC": 0x37, "CMC": 0x3F, "HLT": 0x76, "RET": 0xC9,
    "PCHL": 0xE9, "XCHG": 0xEB, "XTHL": 0xE3, "SPHL": 0xF9, "DI": 0xF3,
    "EI": 0xFB, "SHLD": 0x22, "LHLD": 0x2A, "STA": 0x32, "LDA": 0x3A,
    "JMP": 0xC3, "CALL": 0xCD, "OUT": 0xD3, "IN": 0xDB, "ADI": 0xC6,
    "ACI": 0xCE, "SUI": 0xD6, "SBI": 0xDE, "ANI": 0xE6, "XRI": 0xEE,
    "ORI": 0xF6, "CPI": 0xFE,
}  # fmt: skip
for number, condition in enumerate(CONDITIONS):
    FIXED["R" + condition] = 0xC0 + 8 * number
    FIXED["J" + condition] = 0xC2 + 8 * number
    FIXED["C" + condition] = 0xC4 + 8 * number
SOURCE = ["ADD", "ADC", "SUB", "SBB", "ANA", "XRA", "ORA", "CMP"]
TARGET = {"INR": 4, "DCR": 5, "MVI": 6}
PAIR = {
    "LXI": 1, "STAX": 2, "INX": 3, "DAD": 9, "LDAX": 10, "DCX": 11,
    "POP": 0xC1, "PUSH": 0xC5,
}  # fmt: skip


def length(op):
    if op in (0x01, 0x11, 0x21, 0x31, 0x22, 0x2A, 0x32, 0x3A, 0xC3, 0xCD):
        return 3
    if op >= 0xC0 and op & 7 in (2, 4):
        return 3
    return 2 if op & 0xC7 in (0x06, 0xC6) or op in (0xD3, 0xDB) else 1


LENGTH = [length(op) for op in range(256)]


def from_code(data, offset=0):
    """The opcodes and their positions."""
    ops, places = bytearray(), []
    while offset < len(data):
        ops.append(data[offset])
        places.append(offset)
        offset += LENGTH[data[offset]]
    return bytes(ops), places


def encode(name, operands):
    if name in FIXED:
        return FIXED[name]
    first, _, second = operands.partition(",")
    try:
        if name in SOURCE:
            return 0x80 + 8 * SOURCE.index(name) + REGISTERS.index(first)
        if name == "MOV":
            return (
                0x40 + 8 * REGISTERS.index(first) + REGISTERS.index(second[:1])
            )
        if name in TARGET:
            return TARGET[name] + 8 * REGISTERS.index(first)
        if name in PAIR:
            return PAIR[name] + PAIRS[first]
    except (ValueError, KeyError):
        pass
    return None


def from_text(text):
    ops = bytearray()
    for line in text.upper().splitlines():
        for part in line.split(";")[0].split("!"):
            if part[:1].strip():  # a label in the first column
                part = re.sub(r"^\S+", "", part)
            match = re.match(r"\s*(?:\S+:\s*)?([A-Z]+)\s*(\S*)", part)
            if match and (op := encode(*match.groups())) is not None:
                ops.append(op)
    return bytes(ops)


def body(path):
    data = Path(path).read_bytes()
    return data[5:] if data[0] == 0xE6 else data[4:]


def index(ops):
    runs = {}
    for i in range(len(ops) - SHORTEST + 1):
        runs.setdefault(ops[i : i + SHORTEST], []).append(i)
    return runs


def longest(ops, runs, other):
    """The longest common run: length, place in ops."""
    best = (0, 0)
    for j in range(len(other) - SHORTEST + 1):
        for i in runs.get(other[j : j + SHORTEST], ()):
            if i and j and ops[i - 1] == other[j - 1]:
                continue
            n = SHORTEST
            while ops[i + n : i + n + 1] == other[j + n : j + n + 1] != b"":
                n += 1
            if n > best[0] and len(set(ops[i : i + n])) >= 5:
                best = (n, i)
    return best


def is_text(data):
    sample = data[:4000]
    good = sum(32 <= b & 127 < 127 or b in (9, 10, 13, 26) for b in sample)
    return good > 0.97 * len(sample)


def main():
    arguments = sys.argv[1:]
    package = body(ORIGINAL / "ASM_ED.RKR")
    programs = {
        "editor 1987": (package[:0x769], 0),
        "assembler 1987": (package[0x800:0xE70], 0x800),
    }
    if arguments[:1] == ["--control"]:
        control = Path(arguments[1]).read_bytes()
        if is_text(control):
            ops = from_text(control.decode("latin1"))
            programs["control"] = (ops, None)
        else:
            programs["control"] = (body(arguments[1]), 0)
        arguments = arguments[2:]
    prepared = {}
    for name, (data, base) in programs.items():
        if base is None:  # a source text: there are no addresses
            ops, places, base = data, range(len(data)), 0
        else:
            ops, places = from_code(data)
        prepared[name] = (ops, places, index(ops), base)
    found = {name: [] for name in programs}
    files = 0
    for root in map(Path, arguments):
        for path in [root] if root.is_file() else sorted(root.rglob("*")):
            if not path.is_file() or not (data := path.read_bytes()):
                continue
            files += 1
            if is_text(data):
                streams = [from_text(data.decode("latin1"))]
            else:
                streams = [from_code(data, i)[0] for i in range(3)]
            for name, (ops, places, runs, base) in prepared.items():
                n, i = max(longest(ops, runs, s) for s in streams)
                if n:
                    label = f"{path.parent.name}/{path.name}"
                    found[name].append((n, label, base + places[i]))
    print(f"{files} files")
    for name, results in found.items():
        print(f"{name}: {len(prepared[name][0])} instructions")
        for n, label, place in sorted(results, reverse=True)[:5]:
            print(f"  {n:5} at {place:04X}  {label}")


main()
