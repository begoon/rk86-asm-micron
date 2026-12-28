import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { asm, lineJson, type ListingArg } from "asm8080";
import { Machine } from "./machine";

const ROOT = join(import.meta.dir, "..");
const file = (name: string) => readFileSync(join(ROOT, "original", name));
const read = (name: string) => readFileSync(join(ROOT, name), "utf8");

/** The 4096 bytes of a tape file, without its header and checksum. */
function program(name: string): Uint8Array {
  const data = file(name);
  const start = data[0] === 0xe6 ? 5 : 4;
  return new Uint8Array(data.subarray(start, start + 0x1000));
}

// The whole source as one text, with the include files in place.
const source = read("src/asm-ed.asm").replace(
  /^\s*include "(.+)"$/gm,
  (_, name) => read(`src/${name}`),
);

type Build = {
  image: Uint8Array;
  assembler: number; // address
  code: number; // code_area
  text: number; // text_start
  workspace: number;
};

const layout = {
  assembler: 0x800,
  code: 0x1100,
  text: 0x1900,
  workspace: 0x1000,
};
const ORIGINAL: Build = { image: program("ASM_ED.RKR"), ...layout };

const CLEAR = "\x1f"; // СТР
const AR2 = "\x1b"; // editor commands start with this key
const HOME = "\x0c";
const LEFT = "\x08";
const RIGHT = "\x18";
const UP = "\x19";
const DOWN = "\x1a";
const F2 = "\x01";
const F4 = "\x03";

function assemble(text: string): Uint8Array {
  const image = new Uint8Array(0x1400);
  let end = 0;
  for (const section of asm(text)) {
    image.set(section.data, section.start);
    end = Math.max(end, section.start + section.data.length);
  }
  return image.slice(0, end);
}

/** Address of a label: assembled once more as the last word. */
function addressOf(text: string, label: string): number {
  const data = assemble(
    text.replace(/\n\s*end\s*$/, `\n  dw ${label}\n  end\n`),
  );
  return data[data.length - 2] | (data[data.length - 1] << 8);
}

// A zero byte goes in front of routines that nothing falls into, and the
// memory after the program moves by 400h. An address left as a number in the
// source breaks such a build.
function moved(first: number, step: number): Build {
  const text = source
    .replace("org 800h", "")
    .replace(/^(workspace +equ )1000h/m, "$11400h")
    .replace(/^(code_area +equ )1100h/m, "$11500h")
    .replace(/^(text_start +equ )1900h/m, "$11D00h");
  const lines = text.split("\n");
  const result: string[] = [];
  let last = "";
  let places = 0;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const header = line.startsWith(";---") && !lines[i - 1]?.startsWith(";");
    if (header && /^(jmp .*|ret)$/.test(last)) {
      if (places >= first && (places - first) % step === 0)
        result.push("  db 0");
      places++;
      last = "";
    }
    result.push(line);
    const code = line
      .replace(/;.*/, "")
      .replace(/^[@\w]+:/, "")
      .trim();
    if (code) last = code;
  }
  expect(places).toBeGreaterThan(80);
  const shifted = result.join("\n");
  return {
    image: assemble(shifted),
    assembler: addressOf(shifted, "assembler"),
    code: 0x1500,
    text: 0x1d00,
    workspace: 0x1400,
  };
}

const BUILDS: [string, Build][] = [
  ["original", ORIGINAL],
  ["all moved", moved(0, 1)],
  ["odd moved", moved(1, 2)],
  ["even moved", moved(0, 2)],
  ["every third moved", moved(2, 3)],
];

test("the source assembles to the original bytes", () => {
  expect(Buffer.from(assemble(source))).toEqual(Buffer.from(ORIGINAL.image));
});

describe("EDMASM.PKI is rebuilt from source", () => {
  const edmasm = Buffer.from(program("EDMASM.PKI"));
  const assembler = assemble(
    source.replace(/^(text_start +equ )1900h/m, "$12100h"),
  ).subarray(0x800);

  test("the assembler of 1987 with the text at 2100H", () => {
    expect(Buffer.from(assembler)).toEqual(edmasm.subarray(0x800));
  });

  // The editor of 1988 lives in the neighbouring rk86-disasm-micron.
  const neighbour = join(ROOT, "../rk86-disasm-micron/src");
  test.skipIf(!existsSync(neighbour))("with the editor of 1988", () => {
    const part = (name: string) => readFileSync(join(neighbour, name), "utf8");
    const editor = assemble(
      part("ed-dssm.asm").replace(/^\s*include "(.+)"$/gm, (_, name) =>
        part(name),
      ),
    ).subarray(0, 0x800);
    expect(Buffer.concat([editor, assembler])).toEqual(edmasm);
  });
});

/** Translates the text; the listing without CR, the errors and the code. */
function translate(build: Build, text: string, mode = "1") {
  const machine = new Machine(build.image, build.text);
  machine.setText(text);
  machine.start(build.assembler);
  const output = machine.type(mode).replaceAll("\r", "");
  const result = /konec\.o\{ibok:(\d\d)\n([0-9A-F]{4})\/([0-9A-F]{4})\//;
  const [, errors, , end] = result.exec(output) ?? [];
  const size = parseInt(end, 16) + 1 - build.code;
  const code = machine.memory.slice(build.code, build.code + size);
  return { output, errors, code: Buffer.from(code).toString("hex") };
}

/** Error codes printed in front of the lines. */
const codes = (output: string) =>
  [...output.matchAll(/^(\d\d)\*/gm)].map((match) => match[1]);

const REGISTERS = "BCDEHLMA";
/** Every command of the 8080, one per opcode. */
function everyOpcode(): string[] {
  const two = (list: string) => list.split(" ");
  const lines: string[] = [];
  for (const to of REGISTERS)
    for (const from of REGISTERS)
      lines.push(to + from === "MM" ? "HLT" : `MOV ${to},${from}`);
  for (const r of REGISTERS) {
    lines.push(`MVI ${r},18`, `INR ${r}`, `DCR ${r}`);
    for (const op of two("ADD ADC SUB SBB ANA XRA ORA CMP"))
      lines.push(`${op} ${r}`);
  }
  for (const p of ["B", "D", "H", "SP"]) {
    lines.push(`LXI ${p},1234H`);
    for (const op of two("DAD INX DCX")) lines.push(`${op} ${p}`);
  }
  for (const p of ["B", "D", "H", "PSW"]) lines.push(`PUSH ${p}`, `POP ${p}`);
  for (const p of ["B", "D"]) lines.push(`STAX ${p}`, `LDAX ${p}`);
  for (const c of two("NZ Z NC C PO PE P M"))
    lines.push(`J${c} 1234H`, `C${c} 1234H`, `R${c}`);
  for (const op of two("ADI ACI SUI SBI ANI XRI ORI CPI IN OUT"))
    lines.push(`${op} 18`);
  for (const op of two("JMP CALL LDA STA LHLD SHLD")) lines.push(`${op} 1234H`);
  for (let i = 0; i < 8; i++) lines.push(`RST ${i}`);
  lines.push(...two("NOP RET PCHL SPHL XCHG XTHL DI EI"));
  lines.push(...two("RLC RRC RAL RAR DAA CMA STC CMC"));
  return lines;
}

describe.each(BUILDS)("assembler, %s", (_, build) => {
  test("all 244 commands", () => {
    const lines = everyOpcode();
    expect(new Set(lines).size).toBe(244);
    const text = lines.map((line) => ` ${line}\n`).join("");
    const reference = asm(` org 0\n${text} end\n`)[0].data;
    const result = translate(build, text, "3");
    expect(result.errors).toBe("00");
    expect(result.code).toBe(Buffer.from(reference).toString("hex"));
  });

  test("ORG, labels, DS, DW, DB, expressions", () => {
    const { output, errors, code } = translate(
      build,
      ` ORG 4000H
S:\tJMP S
T: JMP $+S-T
N: EQU 10
 MVI A,N+2-1 ; comment
; whole line
 DS 2
 DW S,'AB'
 DB 1,'A;B,CDEF',0FFH
 END
 not read
`,
    );
    expect(errors).toBe("00");
    expect(output).toContain("4017/"); // the last address at the ORG
    expect(code.slice(0, 16)).toBe("c30040c300403e0b");
    expect(code.slice(20)).toBe("0040414201413b422c43444546ff");
    expect(output).not.toContain("not read");
  });

  test("the five error codes", () => {
    const text = `A1: NOP
A1: NOP
 JMP Q
 FOO
 MVI A
 : NOP
`;
    const { output, errors } = translate(build, text);
    expect(codes(output)).toEqual(["01", "01", "02", "04", "08", "10"]);
    expect(errors).toBe("06");
  });

  test("the table of labels is sorted", () => {
    const { output } = translate(build, "LB: NOP\nLA: NOP\nLC: NOP\n", "2");
    expect(output.match(/L[ABC] {4}=/g)).toEqual([
      "LA    =",
      "LB    =",
      "LC    =",
    ]);
  });

  test("keys: УС+Е leaves to the Monitor, СТР to the editor", () => {
    const machine = new Machine(build.image, build.text);
    machine.setText(" NOP\n");
    machine.start(build.assembler);
    expect(machine.type("4")).toContain("???");
    expect(machine.type(CLEAR)).toContain("ED.*mikron*");
    expect(machine.type(CLEAR)).toContain("ASSM.*mikron*");
    machine.type("\x05");
    expect(machine.stopped).toBe("monitor f86c");
  });
});

describe("what the assembler lets through", () => {
  const run = (text: string) => translate(ORIGINAL, text);

  test("only 3 letters of a command are compared", () => {
    const result = run(" CALLED 5\n RETURN\n");
    expect(result.errors).toBe("00");
    expect(result.code).toBe("cd0500c9");
  });

  test("a second operand is ignored where the command has one", () => {
    expect(run(" ADD A,B\n")).toMatchObject({ errors: "00", code: "87" });
  });

  test("MOV M,M is HLT, a byte is cut without an error", () => {
    expect(run(" MOV M,M\n MVI A,300\n")).toMatchObject({
      errors: "00",
      code: "763e2c",
    });
  });

  test("J is JMP", () => {
    expect(run(" J 5\n")).toMatchObject({ errors: "00", code: "c30500" });
  });

  test("only the first ORG counts", () => {
    const result = run(" ORG 4000H\n NOP\n ORG 5000H\nM1: JMP M1\n");
    expect(result).toMatchObject({ errors: "00", code: "00c30140" });
  });

  test("labels are cut to 6 characters", () => {
    expect(codes(run("ABCDEFG: NOP\nABCDEFX: NOP\n").output)).toEqual([
      "01",
      "01",
    ]);
  });

  test("the values FFFE and FFFF are the marks of errors 02 and 01", () => {
    expect(codes(run("X: EQU 0FFFEH\n").output)).toEqual(["02"]);
    expect(codes(run("X: EQU 0FFFFH\n").output)).toEqual(["01"]);
    expect(run(" LXI D,0FFFEH\n").errors).toBe("00");
  });

  test("without END the last line is listed twice", () => {
    expect(run(" NOP\n RET\n").output.match(/ RET/g)?.length).toBe(2);
    expect(run(" NOP\n RET\n END\n").output.match(/ RET/g)?.length).toBe(1);
  });

  test("code may not reach the text", () => {
    expect(translate(ORIGINAL, " DS 2047\n", "3").errors).toBe("00");
    expect(translate(ORIGINAL, " DS 2048\n", "3").output).toContain("malo ozu");
  });
});

/** The editor with the text shown and the cursor on its first line. */
function editor(build: Build, text: string): Machine {
  const machine = new Machine(build.image, build.text);
  machine.setText(text);
  machine.start(0);
  machine.type(`${AR2}B${HOME}`);
  return machine;
}

describe.each(BUILDS)("editor, %s", (_, build) => {
  const after = (text: string, keys: string) => {
    const machine = editor(build, text);
    machine.type(keys);
    return machine.text();
  };

  test("the first start finds no text, АР2 N makes one", () => {
    const machine = new Machine(build.image, build.text);
    machine.start(0);
    expect(machine.output).toContain("malo ozu");
    machine.type(`${AR2}NYAB\tC\r12\r${CLEAR}`);
    expect(machine.text()).toBe("AB      C\n12\n\n");
  });

  test("a line changed in place, insert switched off and on", () => {
    expect(after("ABC\nD\n", `${AR2}${F2}${RIGHT}xy${DOWN}`)).toBe("Axy\nD\n");
    expect(after("ABC\nD\n", `${AR2}${F4}${RIGHT}x${DOWN}`)).toBe("AxBC\nD\n");
  });

  test("F2 deletes a character, F4 makes room", () => {
    expect(after("ABC\nD\n", `${RIGHT}${F2}${DOWN}`)).toBe("AC\nD\n");
    expect(after("ABC\nD\n", `${RIGHT}${F4}${DOWN}`)).toBe("A BC\nD\n");
  });

  test("АР2 A inserts before the line", () => {
    expect(after("A\nB\n", `${AR2}ANEW\r${CLEAR}`)).toBe("NEW\nA\nB\n");
  });

  test("АР2 D deletes up to the line, СТР cancels", () => {
    const text = "A\nB\nC\nD\n";
    expect(after(text, `${AR2}D${DOWN}${DOWN}${AR2}D`)).toBe("C\nD\n");
    expect(after(text, `${AR2}D${DOWN}${DOWN}${UP}${AR2}D`)).toBe("B\nC\nD\n");
    expect(after(text, `${AR2}D${DOWN}${CLEAR}`)).toBe(text);
  });

  test("АР2 L finds, АР2 R finds the next", () => {
    const machine = editor(build, "one\ntwo\nthree\ntwo.\nend\n");
    const shown = (keys: string) => /[a-z.]+/.exec(machine.type(keys))?.[0];
    const page = () => machine.word(build.workspace + 0x89) - build.text;
    shown(`${AR2}Ltwo\r`);
    expect(page()).toBe(4);
    shown(`${AR2}R`);
    expect(page()).toBe(14);
    expect(machine.type(`${AR2}Lnone\r`)).toContain("?\x07");
  });

  test("АР2 \\ enters a graphic character", () => {
    expect(after("ABC\nD\n", `${AR2}\\\x02${DOWN}`)).toBe("\x02BC\nD\n");
  });

  test("tape: save, verify, load by name, append", () => {
    const machine = editor(build, "FIRST\n");
    machine.type(`${AR2}OONE\r`);
    expect(machine.type(`${AR2}V\r`)).not.toContain("o{ibka");
    machine.setText("SECOND\n");
    machine.start(0);
    machine.type(`${AR2}OTWO\r`);
    machine.tapePosition = 0;
    machine.type(`${AR2}ITWO\r`);
    expect(machine.text()).toBe("SECOND\n");
    machine.tapePosition = 0;
    machine.type(`${AR2}MONE\r`);
    expect(machine.text()).toBe("SECOND\nFIRST\n");
    machine.tapePosition = 0;
    expect(machine.type(`${AR2}VONE\r`)).toContain("o{ibka");
  });

  test("УС+Е leaves to the Monitor", () => {
    const machine = editor(build, "A\n");
    machine.type("\x05");
    expect(machine.stopped).toBe("monitor f800");
  });
});

describe("habits of the editor", () => {
  test("insert is on after loading: only 1 means off", () => {
    const machine = editor(ORIGINAL, "ABC\nD\n");
    machine.type(`x${DOWN}`);
    expect(machine.text()).toBe("xABC\nD\n");
  });

  test("СТР at the АР2 L prompt searches for the previous pattern", () => {
    const machine = editor(ORIGINAL, "one\ntwo\n");
    machine.type(`${AR2}Ltwo\r${AR2}B${AR2}L${CLEAR}`);
    expect(machine.word(0x1089)).toBe(0x1904);
  });

  test("a line of 63 characters is refused", () => {
    const long = (n: number) =>
      editor(ORIGINAL, `${"A".repeat(n)}\n`).type(`${AR2}B`);
    expect(long(62)).not.toContain("dlinnaq");
    expect(long(63)).toContain("dlinnaq stroka");
  });

  test("СТР to the assembler loses changes in the current line", () => {
    const machine = editor(ORIGINAL, "ABC\nD\n");
    machine.type(`x${CLEAR}`);
    expect(machine.text()).toBe("ABC\nD\n");
  });
});

describe("the modifier of «Радио» № 8, 1987", () => {
  const modifier = new Uint8Array(file("modifier.bin"));
  // The 16K version printed in № 7: the stack at 35FFH in three places.
  const printed = program("ASM_ED.RKR");
  for (const cell of [0x20, 0x802, 0x867]) printed[cell] = 0x35;

  function modify(keys: string): Uint8Array {
    const machine = new Machine(printed, 0x1900, 0);
    machine.memory.set(modifier, 0x1000);
    machine.start(0x1000);
    machine.type(`${keys} `);
    return machine.memory.slice(0, 0x1000);
  }
  const buffer = (data: Uint8Array) => Buffer.from(data);

  test("2 KB for code on a 32K computer: exactly ASM_ED.RKR", () => {
    expect(buffer(modify("d2"))).toEqual(buffer(program("ASM_ED.RKR")));
  });

  test("4 KB for code: exactly the assembler of EDMASM.PKI", () => {
    expect(buffer(modify("d4").subarray(0x800))).toEqual(
      buffer(program("EDMASM.PKI").subarray(0x800)),
    );
  });

  test("its table lists every use of the workspace in the editor", () => {
    const table: number[] = [];
    for (let i = 0xa0; modifier[i] | modifier[i + 1]; i += 2)
      table.push(modifier[i] | (modifier[i + 1] << 8));
    // the high bytes that change when only the workspace moves
    const other = assemble(source.replace(/^(workspace +equ )1000h/m, "$12000h"));
    const uses: number[] = [];
    for (let i = 0; i < 0x800; i++)
      if (other[i] !== ORIGINAL.image[i]) uses.push(i);
    expect(uses.length).toBe(97);
    expect(uses).toEqual(table.sort((a, b) => a - b));
  });
});

/** src/ from one address to another, rewritten for the assembler of 1987. */
function dialect(from: number, to: number): string {
  const lines = lineJson(source).filter((line) => {
    const address = parseInt(line.addr ?? "", 16);
    return line.op !== "equ" && address >= from && address < to;
  });
  const labels = new Set(
    lines.filter((line) => line.label).map((line) => line.addr),
  );
  const hex = (n: number, size: number) =>
    n.toString(16).toUpperCase().padStart(size, "0");
  const operand = (arg?: ListingArg) => {
    if (!arg) return [];
    if (arg.type.startsWith("reg")) return [arg.text.toUpperCase()];
    const word = hex(arg.value!, 4);
    return [labels.has(word) ? `L${word}` : `0${word}H`];
  };
  const defined = new Set<string>();
  let text = ` ORG 0${hex(from, 4)}H\n`;
  for (const line of lines) {
    if (line.label && !defined.has(line.addr!)) {
      text += `L${line.addr}:`;
      defined.add(line.addr!);
    }
    const bytes = line.bytes ?? [];
    if (line.op === "ds") {
      text += ` DS ${line.length}\n`;
    } else if (line.data) {
      for (let i = 0; i < bytes.length; i += 8) {
        const row = bytes.slice(i, i + 8).map((byte) => `0${byte}H`);
        text += ` DB ${row.join(",")}\n`;
      }
    } else if (line.op && line.op !== "org" && line.op !== "end") {
      const args = [...operand(line.arg1), ...operand(line.arg2)];
      text += ` ${line.op.toUpperCase()} ${args.join(",")}\n`;
    } else if (line.label) text += "\n";
  }
  return text;
}

// 2048 bytes of code need the text at 2100H, as in EDMASM.PKI; the assembler
// there differs from this one only in that address.
describe("the assembler translates the package itself", () => {
  const edmasm: Build = {
    ...ORIGINAL,
    image: program("EDMASM.PKI"),
    text: 0x2100,
  };
  test.each([
    ["the editor", 0, 0x800],
    ["the assembler", 0x800, 0x1000],
  ])("%s", (_, from, to) => {
    const { errors, code } = translate(edmasm, dialect(from, to), "3");
    expect(errors).toBe("00");
    expect(code).toBe(
      Buffer.from(ORIGINAL.image.subarray(from, to)).toString("hex"),
    );
  });
});
