#!/usr/bin/env python3
"""Собрать DocFiller.exe из официальной базы AutoHotkey 1.1 и DocFiller.ahk."""

from __future__ import annotations

import hashlib
import urllib.request
import zipfile
from pathlib import Path

import lief

ROOT = Path(__file__).resolve().parent
ZIP_URL = "https://github.com/AutoHotkey/AutoHotkey/releases/download/v1.1.37.02/AutoHotkey_1.1.37.02.zip"
ZIP_SHA256 = "6f3663f7cdd25063c8c8728f5d9b07813ced8780522fd1f124ba539e2854215f"
COMPILER_DIR = ROOT / "compiler"
BASE_NAME = "Unicode 32-bit.bin"
SCRIPT_NAME = ">AUTOHOTKEY SCRIPT<"


def ensure_base() -> Path:
    base = COMPILER_DIR / BASE_NAME
    if base.is_file():
        return base
    COMPILER_DIR.mkdir(exist_ok=True)
    archive = COMPILER_DIR / "AutoHotkey_1.1.37.02.zip"
    if not archive.is_file():
        urllib.request.urlretrieve(ZIP_URL, archive)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    if digest != ZIP_SHA256:
        raise SystemExit(f"хеш компилятора не совпал: {digest}")
    with zipfile.ZipFile(archive) as zf:
        zf.extract(f"Compiler/{BASE_NAME}", COMPILER_DIR)
        zf.extract("Compiler/Ahk2Exe.exe", COMPILER_DIR)
    extracted = COMPILER_DIR / "Compiler" / BASE_NAME
    extracted.replace(base)
    return base


def script_bytes() -> bytes:
    text = (ROOT / "DocFiller.ahk").read_text(encoding="utf-8-sig")
    payload = "; <COMPILER: v1.1.37.02>\n" + text
    if not payload.endswith("\n"):
        payload += "\n"
    return payload.encode("utf-8")


def build() -> Path:
    base = ensure_base()
    pe = lief.PE.parse(str(base))
    type_dir = lief.PE.ResourceDirectory()
    type_dir.id = 10
    name_dir = lief.PE.ResourceDirectory()
    name_dir.name = SCRIPT_NAME
    data = lief.PE.ResourceData()
    data.id = 0x0409
    data.code_page = 0
    data.content = script_bytes()
    name_dir.add_child(data)
    type_dir.add_child(name_dir)
    pe.resources.add_child(type_dir)
    out = ROOT / "DocFiller.exe"
    pe.write(str(out))
    drop_stale_resource_section(out)
    close_resource_gap(out)
    fix_named_resource_counts(out)
    return out


def drop_stale_resource_section(path: Path) -> None:
    """LIEF дописывает новую .rsrc и оставляет старую. Оставляем только секцию из заголовка ресурсов."""
    import struct

    import pefile

    pe = pefile.PE(str(path))
    rsrc_rva = pe.OPTIONAL_HEADER.DATA_DIRECTORY[
        pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_RESOURCE"]
    ].VirtualAddress
    sections = list(pe.sections)
    keep = [s for s in sections if s.VirtualAddress == rsrc_rva]
    stale = [s for s in sections if s.Name.startswith(b".rsrc") and s.VirtualAddress != rsrc_rva]
    if len(keep) != 1 or len(stale) != 1:
        return
    old, new = stale[0], keep[0]
    data = bytearray(path.read_bytes())
    del data[old.PointerToRawData : old.PointerToRawData + old.SizeOfRawData]
    new_ptr = new.PointerToRawData - old.SizeOfRawData

    # Заголовок секций: переносим новую .rsrc на место старой и убираем лишнюю запись.
    header_off = pe.sections[0].get_file_offset()
    old_index = sections.index(old)
    new_index = sections.index(new)
    old_hdr = header_off + old_index * 40
    new_hdr = header_off + new_index * 40
    header = bytearray(data[new_hdr : new_hdr + 40])
    struct.pack_into("<I", header, 20, new_ptr)
    data[old_hdr : old_hdr + 40] = header
    data[new_hdr : new_hdr + 40] = b"\x00" * 40

    # NumberOfSections в COFF-заголовке.
    e_lfanew = struct.unpack_from("<I", data, 0x3C)[0]
    struct.pack_into("<H", data, e_lfanew + 6, pe.FILE_HEADER.NumberOfSections - 1)
    path.write_bytes(data)


def close_resource_gap(path: Path) -> None:
    """Сдвигает .rsrc на место удалённой старой секции и правит RVA ресурсов."""
    import struct

    import pefile

    pe = pefile.PE(str(path))
    rsrc = pe.sections[-1]
    prev = pe.sections[-2]
    align = pe.OPTIONAL_HEADER.SectionAlignment
    want = prev.VirtualAddress + ((prev.Misc_VirtualSize + align - 1) & ~(align - 1))
    if rsrc.VirtualAddress == want:
        return
    delta = rsrc.VirtualAddress - want
    data = bytearray(path.read_bytes())
    struct.pack_into("<I", data, rsrc.get_file_offset() + 12, want)
    dd = pe.OPTIONAL_HEADER.DATA_DIRECTORY[
        pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_RESOURCE"]
    ]
    struct.pack_into("<I", data, dd.get_file_offset(), want)

    def walk(directory):
        for entry in directory.entries:
            if entry.struct.DataIsDirectory:
                walk(entry.directory)
            else:
                off = entry.data.struct.get_file_offset()
                old = struct.unpack_from("<I", data, off)[0]
                struct.pack_into("<I", data, off, old - delta)

    walk(pe.DIRECTORY_ENTRY_RESOURCE)
    aligned = (rsrc.Misc_VirtualSize + align - 1) & ~(align - 1)
    struct.pack_into("<I", data, pe.OPTIONAL_HEADER.get_file_offset() + 56, want + aligned)
    path.write_bytes(data)


def fix_named_resource_counts(path: Path) -> None:
    """LIEF пишет имя >AUTOHOTKEY SCRIPT<, но считает его числовым id. FindResource тогда не находит скрипт."""
    import struct

    import pefile

    pe = pefile.PE(str(path))
    rsrc = next(section for section in pe.sections if section.Name.startswith(b".rsrc"))
    data = bytearray(path.read_bytes())
    base = rsrc.PointerToRawData

    def walk(offset: int) -> None:
        named = struct.unpack_from("<H", data, base + offset + 12)[0]
        ids = struct.unpack_from("<H", data, base + offset + 14)[0]
        entries = named + ids
        real_named = 0
        real_ids = 0
        cursor = offset + 16
        for _ in range(entries):
            name, child = struct.unpack_from("<II", data, base + cursor)
            if name & 0x80000000:
                real_named += 1
            else:
                real_ids += 1
            if child & 0x80000000:
                walk(child & 0x7FFFFFFF)
            cursor += 8
        if real_named != named or real_ids != ids:
            struct.pack_into("<HH", data, base + offset + 12, real_named, real_ids)

    walk(0)
    path.write_bytes(data)


if __name__ == "__main__":
    path = build()
    print(path, path.stat().st_size)
