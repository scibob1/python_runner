#!/usr/bin/env python3
"""Measure the Debian runtime: interpreter/import start-up cost, the effect of a bytecode
cache, syscall cost under proot, and what the rootfs is made of.

Run it inside the app's Debian terminal (nothing is installed or changed; temporary
directories are removed afterwards):

    python3 debian_bench.py            # full run, a few minutes
    python3 debian_bench.py --quick    # fewer repeats, numpy/scipy/matplotlib only
    python3 debian_bench.py --skip-size

It prints a plain-text report; copy all of it back. Standard library only.
"""
import argparse
import heapq
import os
import platform
import shutil
import statistics
import subprocess
import sys
import tempfile
import time

PYTHON = sys.executable or "python3"

LIBS = [
    ("numpy", "import numpy"),
    ("scipy.optimize", "import scipy.optimize"),
    ("matplotlib.pyplot", "import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot"),
    ("pandas", "import pandas"),
    ("optiland", "import optiland"),
]
CORE = ("numpy", "scipy.optimize", "matplotlib.pyplot")


def say(text=""):
    print(text, flush=True)


def child_env(drop=(), **extra):
    env = dict(os.environ)
    for key in drop:
        env.pop(key, None)
    env.update(extra)
    env.setdefault("MPLBACKEND", "Agg")
    return env


def timed(args, env, timeout=900):
    """(seconds, returncode, stderr) of one python child process."""
    start = time.perf_counter()
    try:
        proc = subprocess.run([PYTHON] + args, env=env, capture_output=True,
                              text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return time.perf_counter() - start, 124, "timeout"
    return time.perf_counter() - start, proc.returncode, proc.stderr


def repeat(args, env, count):
    """Run `count` times; stop at the first failure. -> (times, error or None)."""
    times = []
    for _ in range(count):
        seconds, code, err = timed(args, env)
        if code != 0:
            lines = [l for l in err.strip().splitlines() if l.strip()]
            return times, (lines[-1] if lines else "exit %d" % code)
        times.append(seconds)
    return times, None


def summary(times):
    if not times:
        return "-"
    return "min %.2fs med %.2fs" % (min(times), statistics.median(times))


def mb(nbytes):
    return "%.1fMB" % (nbytes / 1048576.0)


def section(title):
    say()
    say("== %s ==" % title)


# -- environment ------------------------------------------------------------------------

def report_environment():
    section("环境")
    say("python      %s (%s)" % (sys.version.split()[0], sys.executable))
    say("machine     %s, cpus=%s" % (platform.machine(), os.cpu_count()))
    say("flags       dont_write_bytecode=%s safe_path=%s" % (
        sys.flags.dont_write_bytecode, getattr(sys.flags, "safe_path", "n/a")))
    for key in ("PYTHONDONTWRITEBYTECODE", "PYTHONPYCACHEPREFIX", "PYTHONSAFEPATH",
                "PYTHONPATH", "PROOT_NO_SECCOMP", "HOME", "TMPDIR"):
        say("env         %s=%s" % (key, os.environ.get(key, "<unset>")))
    say("sys.path    %d entries: %s" % (len(sys.path), ", ".join(sys.path)))
    try:
        stat = os.statvfs(os.environ.get("TMPDIR") or "/tmp")
        say("disk free   %s" % mb(stat.f_bavail * stat.f_frsize))
    except OSError:
        pass


def report_syscalls():
    section("系统调用开销（proot 下导入耗时的主要成分）")
    target = os.__file__
    count = 20000
    start = time.perf_counter()
    for _ in range(count):
        os.stat(target)
    hit = (time.perf_counter() - start) / count * 1e6
    missing = target + ".nope"
    start = time.perf_counter()
    for _ in range(count):
        try:
            os.stat(missing)
        except OSError:
            pass
    miss = (time.perf_counter() - start) / count * 1e6
    reads = 3000
    start = time.perf_counter()
    for _ in range(reads):
        with open(target, "rb") as handle:
            handle.read(4096)
    opened = (time.perf_counter() - start) / reads * 1e6
    say("stat 存在文件   %.1f us/次" % hit)
    say("stat 不存在文件 %.1f us/次" % miss)
    say("open+read 4KB  %.1f us/次" % opened)


# -- start-up and imports ---------------------------------------------------------------

def report_interpreter(repeats):
    section("解释器启动（现状：应用以 -B 启动，不写 pyc）")
    env = child_env(drop=("PYTHONPYCACHEPREFIX", "PYTHONDONTWRITEBYTECODE"))
    cases = [
        ("-B -c pass", ["-B", "-c", "pass"]),
        ("-B -S -c pass（不加载 site）", ["-B", "-S", "-c", "pass"]),
        ("-B import 常用标准库", ["-B", "-c", "import os, sys, json, re, subprocess, asyncio"]),
    ]
    for label, args in cases:
        times, err = repeat(args, env, repeats)
        say("%-28s %s%s" % (label, summary(times), "  ERR " + err if err else ""))


def run_libs(libs, repeats):
    """Condition A (current behaviour): -B, no cache prefix. -> {name: (cold, warm times)}"""
    section("库导入耗时 A：现状（-B，使用包自带的 __pycache__）")
    say("cold = 本次脚本里的第一次（文件缓存可能已热，不是重启后的冷启动）")
    env = child_env(drop=("PYTHONPYCACHEPREFIX", "PYTHONDONTWRITEBYTECODE"))
    result = {}
    for name, code in libs:
        cold, err = repeat(["-B", "-c", code], env, 1)
        if err:
            say("%-20s 不可用: %s" % (name, err[:100]))
            continue
        warm, err = repeat(["-B", "-c", code], env, repeats)
        result[name] = (cold[0], warm)
        say("%-20s cold %.2fs   warm %s" % (name, cold[0], summary(warm)))
    return result


def report_importtime(names):
    section("python -X importtime（自身耗时最高的模块）")
    env = child_env(drop=("PYTHONPYCACHEPREFIX", "PYTHONDONTWRITEBYTECODE"))
    codes = dict(LIBS)
    for name in names:
        _, code, err = timed(["-B", "-X", "importtime", "-c", codes[name]], env)
        rows = []
        for line in err.splitlines():
            if not line.startswith("import time:") or "|" not in line:
                continue
            parts = line[len("import time:"):].split("|")
            if len(parts) != 3 or not parts[0].strip().isdigit():
                continue
            rows.append((int(parts[0]), int(parts[1]), parts[2].strip()))
        if code != 0 or not rows:
            say("%s: 没有取得 importtime 输出" % name)
            continue
        total = sum(r[0] for r in rows)
        say("%s: %d 个模块，自身耗时合计 %.0fms（含 importtime 本身的开销）" % (
            name, len(rows), total / 1000.0))
        for own, cumulative, module in heapq.nlargest(6, rows):
            say("    %7.1fms self  %7.1fms cum  %s" % (own / 1000.0, cumulative / 1000.0, module))


def package_stats(name):
    root = name.split(".")[0]
    code = ("import importlib.util as u; s = u.find_spec(%r); "
            "print(list(s.submodule_search_locations or [])[0])" % root)
    proc = subprocess.run([PYTHON, "-B", "-c", code], env=child_env(), capture_output=True, text=True)
    path = proc.stdout.strip()
    if proc.returncode != 0 or not os.path.isdir(path):
        return None
    tag = ".%s.pyc" % sys.implementation.cache_tag
    py = pyc = so = size = 0
    for current, dirs, files in os.walk(path):
        for file in files:
            full = os.path.join(current, file)
            try:
                size += os.lstat(full).st_size
            except OSError:
                continue
            if file.endswith(".py"):
                py += 1
            elif file.endswith(tag):
                pyc += 1
            elif ".so" in file:
                so += 1
    return path, py, pyc, so, size


def report_bytecode(baseline, repeats_b, repeats_c):
    section("pyc 缓存对比（B=完全没有 pyc，C=无 -B + PYTHONPYCACHEPREFIX 指向稳定目录）")
    codes = dict(LIBS)
    for name in CORE:
        if name not in baseline:
            continue
        stats = package_stats(name)
        if stats:
            say("%s 包目录 %s" % (name, stats[0]))
            say("    .py=%d  自带 pyc=%d  .so=%d  体积 %s" % (stats[1], stats[2], stats[3], mb(stats[4])))
        code = codes[name]
        prefix_b = tempfile.mkdtemp(prefix="pycb_")
        prefix_c = tempfile.mkdtemp(prefix="pycc_")
        try:
            env_b = child_env(drop=("PYTHONDONTWRITEBYTECODE",), PYTHONPYCACHEPREFIX=prefix_b)
            times_b, err_b = repeat(["-B", "-c", code], env_b, repeats_b)
            env_c = child_env(drop=("PYTHONDONTWRITEBYTECODE",), PYTHONPYCACHEPREFIX=prefix_c)
            times_c, err_c = repeat(["-c", code], env_c, repeats_c)
            files = size = 0
            for current, _dirs, names in os.walk(prefix_c):
                for file in names:
                    files += 1
                    size += os.lstat(os.path.join(current, file)).st_size
        finally:
            shutil.rmtree(prefix_b, ignore_errors=True)
            shutil.rmtree(prefix_c, ignore_errors=True)
        cold, warm = baseline[name]
        say("%s:" % name)
        say("    A 现状 (-B)            warm %s" % summary(warm))
        say("    B 没有任何 pyc          %s%s" % (summary(times_b), "  ERR " + err_b if err_b else ""))
        if times_c:
            say("    C 第一次（编译并写 pyc） %.2fs" % times_c[0])
            say("    C 之后（命中 pyc）      %s" % summary(times_c[1:]))
        elif err_c:
            say("    C ERR %s" % err_c)
        say("    C 写出的 pyc            %d 个文件，%s" % (files, mb(size)))


# -- rootfs size -----------------------------------------------------------------------

def report_sizes(deadline_seconds=150):
    section("rootfs 体积构成（表观大小，硬链接只算一次）")
    roots = ["/usr", "/var", "/etc", "/opt", "/root", "/home", "/srv"]
    started = time.time()
    by_prefix = {}
    categories = {"pyc": [0, 0], "py 测试目录": [0, 0], "doc/man/info/locale": [0, 0],
                  "apt 缓存与列表": [0, 0], "头文件 include": [0, 0], ".a 静态库": [0, 0]}
    biggest = []
    seen = set()
    files = total = 0
    truncated = False
    stack = [r for r in roots if os.path.isdir(r) and not os.path.islink(r)]
    while stack:
        if time.time() - started > deadline_seconds:
            truncated = True
            break
        current = stack.pop()
        try:
            with os.scandir(current) as entries:
                for entry in entries:
                    try:
                        info = entry.stat(follow_symlinks=False)
                    except OSError:
                        continue
                    if entry.is_dir(follow_symlinks=False):
                        stack.append(entry.path)
                        continue
                    if info.st_nlink > 1:
                        key = (info.st_dev, info.st_ino)
                        if key in seen:
                            continue
                        seen.add(key)
                    size = info.st_size
                    path = entry.path
                    files += 1
                    total += size
                    parts = path.split("/")
                    for depth in (3, 4):
                        prefix = "/".join(parts[:depth + 1])
                        by_prefix[prefix] = by_prefix.get(prefix, 0) + size
                    low = path.lower()
                    if "/__pycache__/" in path or low.endswith(".pyc"):
                        categories["pyc"][0] += 1
                        categories["pyc"][1] += size
                    if path.startswith("/usr/lib/python3") and ("/test/" in path or "/tests/" in path):
                        categories["py 测试目录"][0] += 1
                        categories["py 测试目录"][1] += size
                    if path.startswith(("/usr/share/doc/", "/usr/share/man/",
                                        "/usr/share/info/", "/usr/share/locale/")):
                        categories["doc/man/info/locale"][0] += 1
                        categories["doc/man/info/locale"][1] += size
                    if path.startswith(("/var/lib/apt/", "/var/cache/")):
                        categories["apt 缓存与列表"][0] += 1
                        categories["apt 缓存与列表"][1] += size
                    if path.startswith("/usr/include/"):
                        categories["头文件 include"][0] += 1
                        categories["头文件 include"][1] += size
                    if low.endswith(".a"):
                        categories[".a 静态库"][0] += 1
                        categories[".a 静态库"][1] += size
                    if len(biggest) < 15:
                        heapq.heappush(biggest, (size, path))
                    else:
                        heapq.heappushpop(biggest, (size, path))
        except OSError:
            continue
    say("合计 %s，%d 个文件%s，用时 %.0fs" % (
        mb(total), files, "（超时，未遍历完）" if truncated else "", time.time() - started))
    say("-- 按目录（>= 3MB，深度 3-4 层，会重叠，最多 40 行） --")
    shown = 0
    for prefix, size in sorted(by_prefix.items(), key=lambda item: -item[1]):
        if size >= 3 * 1048576 and shown < 40:
            say("%9s  %s" % (mb(size), prefix))
            shown += 1
    say("-- 可裁剪类别 --")
    for label, (count, size) in categories.items():
        say("%9s  %6d 个  %s" % (mb(size), count, label))
    say("-- 最大的 15 个文件 --")
    for size, path in sorted(biggest, reverse=True):
        say("%9s  %s" % (mb(size), path))


def report_dpkg():
    section("dpkg 已装软件包（按安装体积）")
    try:
        proc = subprocess.run(["dpkg-query", "-W", "-f=${Installed-Size}\t${Package}\n"],
                              capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as exc:
        say("不可用: %s" % exc)
        return
    rows = []
    for line in proc.stdout.splitlines():
        size, _, name = line.partition("\t")
        if size.strip().isdigit() and name:
            rows.append((int(size), name))
    if not rows:
        say("没有取得包列表")
        return
    say("%d 个包，合计 %s" % (len(rows), mb(sum(r[0] for r in rows) * 1024)))
    for size, name in sorted(rows, reverse=True)[:25]:
        say("%9s  %s" % (mb(size * 1024), name))


def report_site_packages():
    section("pip 安装目录体积")
    for entry in sys.path:
        if "site-packages" not in entry and "dist-packages" not in entry:
            continue
        total = files = 0
        for current, _dirs, names in os.walk(entry):
            for file in names:
                try:
                    total += os.lstat(os.path.join(current, file)).st_size
                    files += 1
                except OSError:
                    pass
        say("%9s  %6d 个文件  %s" % (mb(total), files, entry))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--quick", action="store_true", help="fewer repeats, core libraries only")
    parser.add_argument("--skip-size", action="store_true", help="skip the rootfs size walk")
    args = parser.parse_args()
    started = time.time()
    repeats = 2 if args.quick else 3
    libs = [item for item in LIBS if item[0] in CORE] if args.quick else LIBS

    say("Debian 运行时测量  %s" % time.strftime("%Y-%m-%d %H:%M:%S"))
    report_environment()
    report_syscalls()
    report_interpreter(repeats + 2)
    baseline = run_libs(libs, repeats)
    report_importtime([name for name in CORE if name in baseline])
    report_bytecode(baseline, 1 if args.quick else 2, 2 if args.quick else 3)
    if not args.skip_size:
        report_sizes()
        report_dpkg()
    report_site_packages()
    say()
    say("完成，用时 %.0fs" % (time.time() - started))


if __name__ == "__main__":
    main()
