# HolyOffice

An office suite for [TempleOS](https://templeos.org), written entirely in
HolyC, Terry Davis' C dialect. Single self-contained file, no dependencies.
All interface text is in the ALL CAPS style Terry Davis used throughout
TempleOS.

## Modules

| Key | Module | What it does |
|-----|--------|--------------|
| 1 | **Writer** | Word processor. Opens `.DD` documents in TempleOS's own DolDoc editor — fonts, colors, embedded images, hyperlinks. |
| 2 | **Notes** | Plain text editor (`.TXT`) on the built-in editor. |
| 3 | **Spreadsheet** | A1-style grid (A–J, 50 rows). Real formula engine: `=1+2*3`, cell refs `=A1+B2`, ranges `=SUM(A1:B3)`, functions SUM / AVG / MIN / MAX / ABS / INT. F2 edit, DEL clear, F5 recalc, F8 save, F9 load (`Sheet1.SH`). Auto-saves on exit. |
| 4 | **Presentation** | Slide shows from a text deck (`Slides.SL`). ENTER edits the deck as plain text (reloads on exit), F5 / P presents fullscreen, arrows / PgUp / PgDn navigate. Deck format: `#SLIDE` then title line, then up to 8 body lines. |
| 5 | **Calculator** | The same expression engine as the spreadsheet, line by line. |

Shared keys: `ENTER` pick, `ESC` back, arrows navigate.

## Installation

Copy `HolyOffice.HC` to a disk TempleOS can read and run it from the shell:

```
HolyOffice
```
(or `HolyOffice.HC` — TempleOS compiles and runs `.HC` files on the spot.)

E.g. with a floppy on a Linux host:

```sh
dd if=/dev/zero of=floppy.img bs=1440k count=1
mkfs.vfat floppy.img
mcopy -i floppy.img HolyOffice.HC ::/
# boot TempleOS in QEMU, then:  A:  then  HolyOffice
qemu-system-x86_64 -cdrom TempleOSCDV5.03.ISO -fda floppy.img -boot d
```

It works on the current directory (`Fs->cur_dir`, normally `::/Home`); use
`Cd` from the shell to browse elsewhere.

## Verification status

Honest caveat: this was **not** boot-tested on a live TempleOS (no KVM/QEMU
runtime available in the dev container). What *was* done:

- Every API call was verified against the TempleOS 5.03 source tree
  (cia-foundation/TempleOS): `Ed`/`Plain`, `RunFile`, `FilesFind`/`DirTreeDel`,
  `GetKey` scan codes, `PopUp*` dialogs, `GetStr`, `FileRead`/`FileWrite`,
  DolDoc `DocPrint`/`DocRecalc` repaint cycle.
- The formula engine and the slide-deck parser were extracted verbatim,
  type-translated to C, and exercised on the host under gcc:
  `tests/office_eval_test.c` (35 tests: precedence, ranges, aggregates,
  formula-cell recursion, circular-reference detection, errors) and
  `tests/office_slides_test.c` (19 tests: markup parsing, CRLF, truncation,
  40-slide cap, reload cleanup). Both pass.

That rig already caught and fixed real bugs (a missing parenthesized-expression
branch, an undefined `StrNew2` call, a stale-pointer double free in the deck
loader, duplicate-symbol hazards). If anything misbehaves on real hardware,
open an issue with what you saw.

## License

Public domain. Written in the spirit of TempleOS itself — do what you want.

RIP Terry Davis.