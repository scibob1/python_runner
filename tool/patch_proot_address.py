#!/usr/bin/env python3
"""Moves the address at which the bundled proot loads programs.

proot 5.1.0 puts every position independent program at 0x3000000000. On
HarmonyOS the kernel keeps 4 GiB after [vdso] to itself (not listed in maps), and
[vdso] lies at random between 0x2400000000 and 0x3400000000. When it falls in
0x2fxxxxxxxx the reservation covers 0x3000000000, every mmap there returns
EFAULT and the program ends with exit 182: about one start in sixteen.

termux/proot today uses 0x5500000000. The bundled binary holds the old address
in three "mov xN, #0x3000000000" instructions, which are rewritten here.
"""
import pathlib
import struct
import sys

LIBRARY = (pathlib.Path(__file__).resolve().parent.parent
           / "android/app/src/main/jniLibs/arm64-v8a/libproot.so")
# MOVZ Xd, #imm16, LSL #32 is 0xd2c00000 | imm16 << 5 | d.
OLD = 0xD2C00000 | 0x30 << 5
NEW = 0xD2C00000 | 0x55 << 5
SITES = 3


def find(data: bytes, instruction: int) -> list:
    """Offsets of [instruction] with any destination register."""
    return [offset for offset in range(0, len(data) - 3, 4)
            if struct.unpack_from("<I", data, offset)[0] & ~0x1F == instruction]


def patch(data: bytes) -> bytes:
    old, new = find(data, OLD), find(data, NEW)
    if not old and len(new) == SITES:
        return data
    if len(old) != SITES or new:
        raise SystemExit(
            f"libproot.so is not the expected build: {len(old)} old, {len(new)} new")
    result = bytearray(data)
    for offset in old:
        register = struct.unpack_from("<I", data, offset)[0] & 0x1F
        struct.pack_into("<I", result, offset, NEW | register)
    return bytes(result)


def main() -> None:
    data = LIBRARY.read_bytes()
    patched = patch(data)
    LIBRARY.write_bytes(patched)
    print(f"{LIBRARY.name}: programs load at 0x5500000000"
          f"{' (already)' if patched == data else ''}")


if __name__ == "__main__":
    sys.exit(main())
