#!/usr/bin/env python3
"""Builds a proot loader that retries a failed mmap.

Device trace (exit 182): the loader opens the program, then mmap() at its fixed
address returns -EFAULT now and then and the loader gives up. The loader is a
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

# Says on stderr how many attempts a mapping needed, so the probe can count them.
HELPER = r'''
#if defined(ARCH_ARM64)
#    define PR_WRITE 64
#    define PR_NANOSLEEP 101
#else /* x86_64, only for testing on a PC */
#    define PR_WRITE 1
#    define PR_NANOSLEEP 35
#endif
#define PR_MMAP_TRIES 64

static const word_t pr_pause[2] = { 0, 1000000 }; /* 1 ms */

static word_t pr_mmap(word_t addr, word_t length, word_t prot, word_t flags,
		word_t fd, word_t offset)
{
	word_t status;
	word_t tries = 0;

	while (1) {
#if defined(PR_FAIL_FIRST)
		if (tries < PR_FAIL_FIRST)
			status = (word_t) -14;
		else
#endif
			status = SYSCALL(MMAP, 6, addr, length, prot, flags, fd, offset);
		tries++;
		if (status == addr || tries >= PR_MMAP_TRIES)
			break;
		SYSCALL(PR_NANOSLEEP, 3, (word_t) pr_pause, 0, 0);
	}

	if (tries > 1 && status == addr) {
		static const char text[] = "PRLOADER-RETRIED ";
		volatile char line[sizeof(text) + 2];
		word_t i;

		for (i = 0; i < sizeof(text) - 1; i++)
			line[i] = text[i];
		line[i++] = '0' + tries / 10;
		line[i++] = '0' + tries % 10;
		line[i++] = '\n';
		SYSCALL(PR_WRITE, 3, 2, (word_t) line, i);
	}
	return status;
}

'''


def patch(source: str) -> str:
    """Puts the retrying mmap in front of the loader and uses it."""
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
