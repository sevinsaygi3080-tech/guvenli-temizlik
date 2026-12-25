#!/usr/bin/env python3
"""ISA denetimi için bayt-bayt kontrollü ELF fixture'ları üretir.

check-isa-level.sh'in kabul/red davranışını ortamdaki gcc/readelf
sürümünden bağımsız doğrulamak için kullanılır: Runner'da
`-march=x86-64` ile derlenen ikili bile v3 notu taşıyabildiği için
(eski 26.04 imajı) derleyiciye dayalı testler ortamdan ortama
SKIP/kabul arasında salınıyordu. Bu üreteç, içi boş ama biçimsel
olarak geçerli ELF64 başlıkları + elle yazılmış .note.gnu.property
bölümü üretir; çıktı her python3'te birebir aynıdır.

Not biçimi (binutils ile doğrulandı):
  namesz=4 ("GNU\\0"), descsz=16, type=5 (NT_GNU_PROPERTY_TYPE_0)
  desc: pr_type=0xc0008002 (GNU_PROPERTY_X86_ISA_1_NEEDED),
        pr_datasz=4, değer=bitmask (baseline=1, v2=2, v3=4, v4=8),
        8 bayta hizalı dolgu.

Kullanım: make-isa-fixtures.py <çıkış-dizini>
Üretir: baseline, v2, v3, v4, nonote (x86-64, notsuz), aarch64 (ARM64).
"""
import os
import struct
import sys

EM_X86_64 = 62
EM_AARCH64 = 183


def note_section(isa_bits):
    name = b"GNU\x00"
    desc = struct.pack("<III", 0xC0008002, 4, isa_bits) + b"\x00" * 4
    return struct.pack("<III", len(name), len(desc), 5) + name + desc


def make_elf(path, machine, isa_bits=None):
    shstr = b"\x00.note.gnu.property\x00.shstrtab\x00"
    off_note_name = 1
    off_shstr_name = 1 + len(b".note.gnu.property\x00")
    ehsize = 64
    note = note_section(isa_bits) if isa_bits is not None else b""
    off = ehsize
    note_off = off
    off += len(note)
    shstr_off = off
    off += len(shstr)
    while off % 8:
        off += 1
    shoff = off

    def sh(name, typ, flags, addr, offset, size, link, info, align, entsize):
        return struct.pack("<IIQQQQIIQQ", name, typ, flags, addr, offset,
                           size, link, info, align, entsize)

    shdrs = sh(0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    if isa_bits is not None:
        # SHT_NOTE (7), SHF_ALLOC (2)
        shdrs += sh(off_note_name, 7, 2, 0, note_off, len(note), 0, 0, 8, 0)
    else:
        shdrs += sh(off_note_name, 1, 0, 0, 0, 0, 0, 0, 1, 0)
    shdrs += sh(off_shstr_name, 3, 0, 0, shstr_off, len(shstr), 0, 0, 1, 0)

    ehdr = struct.pack(
        "<16sHHIQQQIHHHHHH",
        b"\x7fELF\x02\x01\x01\x00" + b"\x00" * 8,
        2, machine, 1, 0, 0, shoff, 0, ehsize, 0, 0, 64, 3, 2)
    data = ehdr + note + shstr
    data += b"\x00" * (shoff - len(data))
    data += shdrs
    with open(path, "wb") as fh:
        fh.write(data)


def main(argv):
    if len(argv) != 2:
        print("kullanım: make-isa-fixtures.py <çıkış-dizini>", file=sys.stderr)
        return 2
    out = argv[1]
    os.makedirs(out, exist_ok=True)
    make_elf(os.path.join(out, "baseline"), EM_X86_64, 0b1)
    make_elf(os.path.join(out, "v2"), EM_X86_64, 0b11)
    make_elf(os.path.join(out, "v3"), EM_X86_64, 0b111)
    make_elf(os.path.join(out, "v4"), EM_X86_64, 0b1111)
    make_elf(os.path.join(out, "nonote"), EM_X86_64, None)
    make_elf(os.path.join(out, "aarch64"), EM_AARCH64, 0b111)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
