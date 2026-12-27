#!/usr/bin/env python3
"""Builds a proot loader that works around a failed mmap.

Device trace (exit 182): the loader opens the program, then mmap() at its fixed
address returns -EFAULT now and then, again on every retry, and the loader gives
up. The loader is a
small stand-alone program that proot takes from PROOT_LOADER, so it can be
replaced without rebuilding proot. The source is termux/proot (GPL-2.0 or
later) at the commit below, whose load script matches the bundled proot 5.1.0,
with the change made here.
"""
import io
import os
import pathlib
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

COMMIT = "89ae0012297ec0caf98bd95aec2390780ddd05d0"
URL = f"https://codeload.github.com/termux/proot/tar.gz/{COMMIT}"
ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "android/app/src/main/jniLibs/arm64-v8a/libprootloader_log.so"

# When a mapping fails, says on stderr what the process looks like and which
# other way worked, so that the probe can show it.
HELPER = r'''
#if defined(ARCH_ARM64)
#    define PR_READ 63
#    define PR_WRITE 64
#    define PR_PREAD 67
#    define PR_OPENAT 56
#    define PR_MUNMAP 215
#    define PR_MPROTECT 226
#else /* x86_64, only for testing on a PC */
#    define PR_READ 0
#    define PR_WRITE 1
#    define PR_PREAD 17
#    define PR_OPENAT 257
#    define PR_MUNMAP 11
#    define PR_MPROTECT 10
#endif

/* For tests: 1 = mapping the file always fails, 2 = every mapping fails. */
#if !defined(PR_FAIL)
#    define PR_FAIL 0
#endif

#define PR_FAILED(value) ((value) >= (word_t) -4095)

static void pr_write(const volatile char *text, word_t size)
{
	SYSCALL(PR_WRITE, 3, 2, (word_t) text, size);
}

static void pr_text(const char *text)
{
	const volatile char *end = text;
	while (*end != 0)
		end++;
	pr_write(text, (word_t) (end - (const volatile char *) text));
}

static void pr_value(const char *name, word_t value)
{
	volatile char digits[16];
	word_t i;

	for (i = 0; i < 16; i++)
		digits[15 - i] = "0123456789abcdef"[(value >> (4 * i)) & 15];
	pr_text(name);
	pr_write(digits, 16);
}

static void pr_maps(void)
{
	volatile char chunk[256];
	word_t fd, size, i;

	fd = SYSCALL(PR_OPENAT, 6, -100 /* AT_FDCWD */, (word_t) "/proc/self/maps", 0, 0, 0, 0);
	if (PR_FAILED(fd)) {
		pr_value("maps unreadable ", fd);
		pr_text("\n");
		return;
	}
	for (i = 0; i < 64; i++) {
		size = SYSCALL(PR_READ, 3, fd, (word_t) chunk, sizeof(chunk));
		if (PR_FAILED(size) || size == 0)
			break;
		pr_write(chunk, size);
	}
	SYSCALL(CLOSE, 1, fd);
}

static word_t pr_map(word_t addr, word_t length, word_t prot, word_t flags,
		word_t fd, word_t offset)
{
	if (PR_FAIL == 2 || (PR_FAIL == 1 && fd != (word_t) -1))
		return (word_t) -14;
	return SYSCALL(MMAP, 6, addr, length, prot, flags, fd, offset);
}

/* Anonymous memory at the same place, filled with what the file holds. */
static word_t pr_copy(word_t addr, word_t length, word_t prot, word_t flags,
		word_t fd, word_t offset)
{
	word_t status, done = 0, size;

	status = pr_map(addr, length, PROT_READ | PROT_WRITE,
			flags | MAP_ANONYMOUS, (word_t) -1, 0);
	if (status != addr)
		return status;
	while (fd != (word_t) -1 && done < length) {
		size = SYSCALL(PR_PREAD, 6, fd, addr + done, length - done, offset + done, 0, 0);
		if (PR_FAILED(size))
			return size;
		if (size == 0)
			break;
		done += size;
	}
	status = SYSCALL(PR_MPROTECT, 3, addr, length, prot);
	if (status != 0)
		return status;
#if defined(ARCH_ARM64)
	if (prot & PROT_EXEC) {
		/* The instructions were written as data. */
		for (done = 0; done < length; done += 16)
			asm volatile ("dc cvau, %0" : : "r" (addr + done) : "memory");
		asm volatile ("dsb ish" : : : "memory");
		for (done = 0; done < length; done += 16)
			asm volatile ("ic ivau, %0" : : "r" (addr + done) : "memory");
		asm volatile ("dsb ish\n\tisb" : : : "memory");
	}
#endif
	return addr;
}

static word_t pr_mmap(word_t addr, word_t length, word_t prot, word_t flags,
		word_t fd, word_t offset)
{
	word_t status, result;

	status = pr_map(addr, length, prot, flags, fd, offset);
	if (status == addr)
		return status;

	pr_value("PRLOADER-FAIL addr=", addr);
	pr_value(" len=", length);
	pr_value(" prot=", prot);
	pr_value(" result=", status);
	pr_text("\n");
	pr_maps();

	/* Only to see whether the place can be had without insisting on it. */
	result = pr_map(addr, length, prot, flags & ~MAP_FIXED, fd, offset);
	pr_value("hint=", result);
	if (!PR_FAILED(result))
		SYSCALL(PR_MUNMAP, 3, result, length, 0);

	result = SYSCALL(PR_MUNMAP, 3, addr, length, 0);
	pr_value(" unmap=", result);
	status = pr_map(addr, length, prot, flags, fd, offset);
	pr_value(" again=", status);
	if (status == addr) {
		pr_text("\nPRLOADER-FIXED unmap\n");
		return status;
	}

	status = pr_copy(addr, length, prot, flags, fd, offset);
	pr_value(" copy=", status);
	if (status == addr)
		pr_text("\nPRLOADER-FIXED copy\n");
	else
		pr_text("\nPRLOADER-GIVEUP\n");
	return status;
}

'''


def patch(source: str) -> str:
    """Puts the fallback mmap in front of the loader and uses it."""
    marker = "/**\n * Interpret the load script"
    if source.count(marker) != 1 or source.count("SYSCALL(MMAP, 6,") != 2:
        raise SystemExit("loader.c is not the expected version")
    source = source.replace("SYSCALL(MMAP, 6,", "pr_mmap(")
    return source.replace(marker, HELPER + marker)


def build(source_dir: pathlib.Path, compiler: list, address: str,
          output: pathlib.Path, extra: tuple = ()) -> None:
    src = source_dir / "src"
    loader = src / "loader/loader.c"
    loader.write_text(patch(loader.read_text()))
    output.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [*compiler, "-O2", "-fPIC", "-ffreestanding", "-fno-stack-protector",
         "-D_GNU_SOURCE", f"-I{src}", "-static", "-nostdlib", "-fuse-ld=lld",
         f"-Wl,--image-base={address},--no-rosegment,--build-id=none",
         "-Wl,-z,noexecstack,-z,max-page-size=65536",
         *extra, str(loader), str(src / "loader/assembly.S"), "-o", str(output)],
        check=True,
    )


def ndk_compiler() -> list:
    for name in ("ANDROID_NDK_HOME", "ANDROID_NDK_LATEST_HOME", "ANDROID_NDK_ROOT"):
        home = os.environ.get(name)
        if not home:
            continue
        clang = pathlib.Path(home) / "toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
        if clang.is_file():
            return [str(clang), "--target=aarch64-linux-android26"]
    sdk = os.environ.get("ANDROID_HOME", "")
    found = sorted(pathlib.Path(sdk, "ndk").glob("*/toolchains/llvm/prebuilt/linux-x86_64/bin/clang"))
    if sdk and found:
        return [str(found[-1]), "--target=aarch64-linux-android26"]
    raise SystemExit("Android NDK not found")


def main() -> None:
    with urllib.request.urlopen(URL, timeout=60) as response:
        data = response.read()
    with tempfile.TemporaryDirectory() as work:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
            archive.extractall(work)
        build(pathlib.Path(work) / f"proot-{COMMIT}", ndk_compiler(),
              "0x2000000000", OUTPUT)
    print(f"built {OUTPUT} ({OUTPUT.stat().st_size} bytes)")


if __name__ == "__main__":
    sys.exit(main())
