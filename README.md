<!--no-pdf-->
# CMSC 131 Lab 3 Starter

[![lab3-checks](https://github.com/WhiteLicorice/cmsc-131-lab3-starter/actions/workflows/test.yml/badge.svg)](https://github.com/WhiteLicorice/cmsc-131-lab3-starter/actions/workflows/test.yml)

A grep clone whose correctness is agreement with `grep` itself, byte for byte. The manual is the assignment. This file is the repository's own notes.

## Layout

```text
Makefile            platform preamble and build rules
driver.c            provided: file reading, the line loop, and output
cdecl.h             provided: the cdecl macros for the C boundary
args.asm            yours
match.asm           yours
lines.asm           yours
fmt.asm             yours
run_tests.sh        provided: the correctness gate
contract_test.c     provided: the second pass, in C
contract_regs.asm   provided: register checks for contract_test
LICENSE             provided: the repository licence
tests/              provided: the test corpus
```

## What to Run

On Windows, run these commands in Git Bash, the shell from Block 1. In that
shell, `make` is your alias for `mingw32-make`. On Linux, use
your terminal.

```bash
make
make check
```

`make` builds `rengrep` and `contract_test`. `make check` builds both, then
runs `./run_tests.sh`, which reports each test and exits nonzero when any
of them differ.

The first `make check` takes the longest, often more than a minute on
Windows. It saves the output of your installed `grep` in `.grep-cache`, and
later runs read that saved output. A change to your `grep`, `run_tests.sh`,
or a test file makes the next run save the output again.

The gate has two passes. The first runs your tool and `grep` with the same
arguments and compares the two outputs byte for byte. It does that across
all 32 flag subsets, 7 patterns, and 6 files: 1344 comparisons. The second
is `contract_test`. It calls the four routines directly. It checks the
capacity argument, the boundary rules, the formatter, the parser, and the
register discipline. Both passes run every time, because each one catches
what the other cannot.

## Reading a First Run

The assembly files ship as stubs that assemble and link as-is, so the build
works before you write any code. Right now the parser stub exits 2 for
every command. The gate requires exit 0 for a valid invocation, so all
1345 checks fail. That red run is the correct starting state for a starter.
Expect the first passing cells once `args.asm` and `lines.asm` are in
place, and the badge turns green when the matching and formatting routines
are done.

The provided files are fixtures. The grader compares your fork against the
starter. An edit to `driver.c`, `Makefile`, `run_tests.sh`, or a `tests/`
file appears as a diff in the open.

## Documentation

The three sections at the end of this file are yours. Complete Design Notes
and Subsystem Ownership before the Week 1 progress report. Complete Quirks
and Issues before the Week 3 progress report. Each section says what it
needs. Leave the rest of this file as it is.

---

## Design Notes

Complete this section before the Week 1 progress report. The syllabus asks
for problem analysis, a solution architecture, and an estimated timeline.
Keep each part short. Update it when the plan changes.

### Problem analysis

`rengrep` is the `grep -F` subset: it prints every line of a file that
contains a literal pattern. The pattern is a fixed string, so `.` matches
only a literal dot.

| Flag | What it does |
|---|---|
| (none) | Print every line that contains the pattern |
| `-n` | Prefix each printed line with its 1-based line number and a colon |
| `-c` | Print only the number of selected lines and nothing else. It overrides line output, so `-n -c` prints just the count |
| `-v` | Select the lines that do not match. With `-c` it counts them |
| `-i` | Match without regard to case. The original line is still printed as it appeared, so the buffer is never modified |
| `-w` | Match only where the pattern is a whole word: the byte before and the byte after must be non-word characters or absent. Word characters are `A-Z`, `a-z`, `0-9`, and `_` |

Flags combine, singly or grouped in one token (`-nvi` is `-n -v -i`).

The oracle is the `grep` installed on the machine. Correct means
byte-identical output to `LC_ALL=C grep -F` with the same arguments, so
there is no expected-output file and no reference implementation to write.
Because the pattern is a literal substring, `cat` matches inside
`concatenate`, exactly as grep does. Only `-w` excludes it, because the
match has letters on both sides. A failed word-boundary check does not end
the scan. A later position on the same line may still match as a whole word.

### Solution architecture

The C driver (`driver.c`) reads the file, loops over the lines, and prints.
The four assembly routines do everything that touches the text or argv. All
four follow cdecl: arguments from `[ebp+8]`, result in `eax`, and `ebx`,
`esi`, `edi`, `ebp` preserved. Each uses `enter`/`pusha` on entry and
`popa`/`leave` on exit, and parks its return value in a local slot because
`popa` overwrites `eax`. Every routine that uses a string instruction sets
`cld` first, because the direction flag persists across calls.

**`parse_args` (`args.asm`).** Zeroes the `struct args` it was given, then
walks `argv[1]` onward. A token starting with `-` and having a second byte
is a flag group. Each flag character is looked up in a table
(`flag_table: 'n','c','v','i','w'`, in bit order) with `repne scasb`. A hit
at table index `i` leaves `ecx` at `4 - i`, so the index is `4 - ecx` and the
bit is `1 << index`, which is OR-ed into `out->flags`. Adding a flag means
adding a byte to the table. A lone `-` and every other token is positional:
the first fills `pattern`, the second fills `path`, and a third returns `-1`.
Whether a slot is filled is tested by checking its pointer against NULL, so
an empty pattern `""` still counts as present. A missing pattern or path
returns `-1`, and an unknown flag returns the offending character. Registers:
`ebx` = the output struct, `esi` = the current token, `edx` = the character
index inside the token, `edi` = the flag table pointer. The argv index and
the return value live in two locals.

**`index_lines` (`lines.asm`).** The file is read into one buffer, and this
routine walks that buffer once. For each line it records a
`struct line { int offset; int length; }`: the offset is the distance from
the start of the buffer, and the length excludes the newline. `repne scasb`
scans for `0x0A`. If it finds one, the line ends just before it. If it runs
out of bytes first, the remaining bytes are still the last line, so a file
with no trailing newline keeps its last line. An empty file produces zero
lines, and a buffer that ends right after a newline does not produce an
extra empty line. The capacity (`max`) is checked before every write, with
signed jumps, so it never writes past the end of `out`. The buffer is never
modified. Registers: `edi` = scan pointer, `esi` = line start, `ecx` = bytes
remaining, `edx` = next output slot, `ebx` = lines written.

**`line_matches` (`match.asm`).** Tries the comparison at each start
position from `0` up to `limit = linelen - patlen`, compared with signed
jumps. A pattern longer than the line gives a negative limit, so the loop
never runs. An empty pattern gets positions `0..linelen` and matches. The
exact path (`-i` off) compares with `repe cmpsb`, with a `test ecx, ecx`
first so that `ZF` is set when `patlen` is zero. The folding path (`-i`
on) compares one byte at a time, lowercasing both bytes in registers
(`al`, `ah`), so the buffer is never written. Both paths then share one
`-w` boundary check at `.maybe_whole`. It rejects the position if the byte
before the match, or the byte after it, is a word character, and then keeps
scanning from the next position. The helper `is_word` reports its answer in
`ZF` (set means a word character). Registers: `ebx` = limit, `edx` = start
offset, `esi` = pattern pointer, `edi` = line pointer plus start, `ecx` =
bytes left to compare.

**`int_to_dec` (`fmt.asm`).** Divides by ten in a loop that is tested at the
bottom, so zero emits one digit. Each remainder is turned into ASCII and
pushed on the stack. The digit count is saved, then the digits are popped into
the output buffer, so the stack does the reversal. No terminator is written,
and the byte count is returned. Registers: `eax` = quotient, `ebx` = 10,
`ecx` = digit count, `edi` = output pointer, `edx` = remainder.

### Timeline

One line per week. Name the subsystem each week finishes and the member
who owns it.

| Week | Goal | Owner |
|---|---|---|
| 1 | | |
| 2 | | |
| 3 | | |
| 4 | Defense | |

## Subsystem Ownership

Complete this section before the Week 1 progress report. The manual lists
the three subsystems. Each member owns one. In a group of four, two members
share one. The commit history must agree with this table.

| Subsystem | Owner |
|---|---|
| Buffering and lines (`lines.asm`) | Nicole Ashley Dy |
| Matching (`match.asm`) | Dan Guevara |
| Formatting and flags (`fmt.asm`, `args.asm`, the tests you add) | Francis Nikolai Arceo |

## Quirks and Issues

Complete this section before the Week 3 progress report. The syllabus asks
for documentation of quirks and issues with the complete implementation.
One entry per item. State what happens, what causes it, and what the group
did about it.

### Known issues

- `int_to_dec` uses an unsigned `div`, so it does not support negative
  numbers. A negative input would print as a large unsigned value. The
  driver only ever passes line numbers and counts, which are never negative,
  so the group left it as is.
- [Add anything else `make check` still fails on, with what causes it and
  what the group is doing about it. If nothing fails, delete this line.]

### Quirks

- **`-c -v ""` prints nothing, not `0`.** GNU grep prints no output at all
  for `-c` combined with `-v` and an empty pattern, where every other `-c`
  prints a number. `driver.c` reproduces this because the tool is defined by
  agreement with grep. Adding `-w` brings back the ordinary count, because an
  empty pattern matches no whole word, so `-v`