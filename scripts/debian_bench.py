#!/usr/bin/env python3
"""Measure the Debian runtime: interpreter/import start-up cost, the effect of a bytecode
cache, syscall cost under proot, and what the rootfs is made of.

Run it inside the app's Debian terminal (nothing is installed or changed; temporary
directories are removed afterwards):

    python3 debian_bench.py            # full run, a few minutes
    python3 debian_bench.py --quick    # fewer repeats, numpy/scipy/matplotlib only
    python3 debian_bench.py --skip-size
    python3 debian_bench.py --exp-only    # only the targeted experiments (~2-4 minutes)
    python3 debian_bench.py --quiet --out /root/bench.txt   # no terminal output while measuring
    python3 debian_bench.py --output-cost # how fast the terminal takes output
    python3 debian_bench.py --history     # earlier runs (~/.debian_bench_history.jsonl)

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
PIP_TEMP_PREFIXES = ("pip-unpack-", "pip-target-", "pip-build-", "pip-req-build-", "pip-install-",
                     "pip-ephem-wheel-cache-", "pip-modern-metadata-", "pip-wheel-", "pip-download-")


REPORT = []      # every line of the report, in order
QUIET = False    # True: nothing is printed until the end (no terminal I/O while measuring)
METRICS = {}     # the few numbers kept in the history file


def say(text=""):
    REPORT.append(text)
    if not QUIET:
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
    METRICS["stat_us"] = round(hit, 1)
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
        if times and "py_start_s" not in METRICS:
            METRICS["py_start_s"] = round(statistics.median(times), 3)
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
        if name == "numpy" and warm:
            METRICS["numpy_warm_s"] = round(statistics.median(warm), 3)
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
    roots = ["/usr", "/var", "/etc", "/opt", "/root", "/home", "/srv", "/tmp"]
    started = time.time()
    by_prefix = {}
    categories = {"pyc": [0, 0], "py 测试目录": [0, 0], "doc/man/info/locale": [0, 0],
                  "apt 缓存与列表": [0, 0], "头文件 include": [0, 0], ".a 静态库": [0, 0],
                  "pip 临时目录残留": [0, 0], "pip 下载缓存": [0, 0]}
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
                    for prefix in {"/".join(parts[:4]), "/".join(parts[:5])}:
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
                    if any(part.startswith(PIP_TEMP_PREFIXES) for part in parts[1:4]):
                        categories["pip 临时目录残留"][0] += 1
                        categories["pip 临时目录残留"][1] += size
                    if "/.cache/pip/" in path:
                        categories["pip 下载缓存"][0] += 1
                        categories["pip 下载缓存"][1] += size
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


def read_file(path):
    try:
        with open(path, "r", errors="replace") as handle:
            return handle.read()
    except OSError:
        return None


def health_snapshot():
    """Separates 'the CPU got slower' (thermal, power saving) from 'syscalls got slower'
    (proot, file system) and from 'the system is busy' (memory, other processes)."""
    snap = {}
    best = None
    for _ in range(3):
        start = time.perf_counter()
        total = 0
        for i in range(1500000):
            total += i * i % 7
        spent = (time.perf_counter() - start) * 1000
        best = spent if best is None else min(best, spent)
    snap["cpu_ms"] = round(best)
    target = os.__file__
    start = time.perf_counter()
    for _ in range(5000):
        os.stat(target)
    snap["stat_us"] = round((time.perf_counter() - start) / 5000 * 1e6, 1)
    load = read_file("/proc/loadavg")
    if load:
        snap["load"] = " ".join(load.split()[:3])
    mem = {}
    for line in (read_file("/proc/meminfo") or "").splitlines():
        key, _, rest = line.partition(":")
        fields = rest.split()
        if fields and fields[0].isdigit():
            mem[key] = int(fields[0]) // 1024
    for key in ("MemTotal", "MemAvailable", "SwapTotal", "SwapFree", "Dirty"):
        if key in mem:
            snap[key] = mem[key]
    temps = []
    try:
        import glob
        for path in glob.glob("/sys/class/thermal/thermal_zone*/temp"):
            value = (read_file(path) or "").strip()
            if value.lstrip("-").isdigit():
                number = int(value)
                temps.append(number / 1000.0 if abs(number) > 1000 else float(number))
        battery = (read_file("/sys/class/power_supply/battery/temp") or "").strip()
        if battery.lstrip("-").isdigit():
            snap["battery_c"] = int(battery) / 10.0
        freqs = []
        for path in sorted(glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq")):
            value = (read_file(path) or "").strip()
            if value.isdigit():
                freqs.append(int(value) // 1000)
        if freqs:
            snap["mhz"] = freqs
    except OSError:
        pass
    if temps:
        snap["temp_max_c"] = round(max(temps), 1)
        snap["temp_zones"] = len(temps)
    others = []
    try:
        uptime = float((read_file("/proc/uptime") or "0").split()[0])
        ticks = os.sysconf("SC_CLK_TCK")
        for name in os.listdir("/proc"):
            if not name.isdigit() or int(name) == os.getpid():
                continue
            cmd = (read_file("/proc/%s/cmdline" % name) or "").replace("\0", " ").strip()
            low = cmd.lower()
            if not cmd or not ("python" in low or "proot" in low or "pip" in low):
                continue
            stat = read_file("/proc/%s/stat" % name) or ""
            age = ""
            if ")" in stat:
                fields = stat.rsplit(")", 1)[1].split()
                if len(fields) > 19 and fields[19].isdigit():
                    age = "%ds" % max(0, int(uptime - int(fields[19]) / ticks))
            others.append("%s %s %s" % (name, age, cmd[:90]))
    except (OSError, ValueError):
        pass
    snap["others"] = others
    return snap


def report_health(label, snap):
    section("体检（%s）" % label)
    say("CPU 纯计算 150 万次循环  %d ms（越大越慢；开始/结束差很多 = CPU 降频）" % snap["cpu_ms"])
    say("stat 开销               %.1f us/次（越大越慢 = proot/文件系统变慢）" % snap["stat_us"])
    if "load" in snap:
        say("loadavg                 %s" % snap["load"])
    if "MemAvailable" in snap:
        say("内存 可用/总计       %d / %d MB，swap 空闲/总计 %d / %d MB，Dirty %d MB" % (
            snap["MemAvailable"], snap.get("MemTotal", 0), snap.get("SwapFree", 0),
            snap.get("SwapTotal", 0), snap.get("Dirty", 0)))
    if "temp_max_c" in snap:
        say("温度                 thermal 最高 %.1f℃（%d 个区）%s" % (
            snap["temp_max_c"], snap.get("temp_zones", 0),
            "，电池 %.1f℃" % snap["battery_c"] if "battery_c" in snap else ""))
    elif "battery_c" in snap:
        say("温度                 电池 %.1f℃" % snap["battery_c"])
    else:
        say("温度                 读不到（proot 里看不到 /sys 属正常）")
    if "mhz" in snap:
        say("CPU 当前频率 MHz     %s" % " ".join(str(m) for m in snap["mhz"]))
    say("其它 python/proot/pip 进程: %d 个" % len(snap["others"]))
    for line in snap["others"][:8]:
        say("    " + line)


def report_output_cost(lines=3000, width=100):
    """Writes straight to stdout, so it measures the terminal (or the redirect target)."""
    section("终端输出开销")
    row = ("x" * (width - 1)) + "\n"
    start = time.perf_counter()
    for _ in range(lines):
        sys.stdout.write(row)
    sys.stdout.flush()
    elapsed = time.perf_counter() - start
    kib = lines * width / 1024.0
    say("")
    say("输出 %d 行 × %d 字符（%.0f KB）用时 %.2fs，%.0f KB/s" % (
        lines, width, kib, elapsed, kib / max(elapsed, 1e-9)))
    say("对照：再运行一次 `python3 debian_bench.py --output-cost > /tmp/o.txt`，看重定向到文件时的数字")
    METRICS["output_kbps"] = round(kib / max(elapsed, 1e-9))


HISTORY = os.path.join(os.path.expanduser("~"), ".debian_bench_history.jsonl")


def save_history(record):
    import json
    try:
        with open(HISTORY, "a", encoding="utf-8") as handle:
            handle.write(json.dumps(record, ensure_ascii=False) + "\n")
    except OSError:
        pass


def print_history():
    import json
    text = read_file(HISTORY)
    if not text:
        print("还没有历史记录: %s" % HISTORY)
        return
    print("时间                 模式   总用时  numpy  启动  CPU起→止ms    stat起→止us  可用内存MB起→止  温度起→止  输出KB/s")
    for line in text.splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        print("%-19s  %-5s %6s  %5s  %5s  %5s→%-5s  %6s→%-6s  %6s→%-6s  %4s→%-4s  %s" % (
            row.get("time", "?"), row.get("mode", "?"), row.get("total_s", "-"),
            row.get("numpy_warm_s", "-"), row.get("py_start_s", "-"),
            row.get("cpu_ms_start", "-"), row.get("cpu_ms_end", "-"),
            row.get("stat_us_start", "-"), row.get("stat_us_end", "-"),
            row.get("mem_avail_start", "-"), row.get("mem_avail_end", "-"),
            row.get("temp_start", "-"), row.get("temp_end", "-"),
            row.get("output_kbps", "-")))


def inode_key(path):
    try:
        info = os.stat(path)
        return (info.st_dev, info.st_ino)
    except OSError:
        return None


def interleaved(variants, repeats):
    """variants: {label: (args, env)}. Runs them round-robin (rotating the start) so that
    thermal/cache drift hits every variant equally. -> {label: [seconds]}"""
    labels = list(variants)
    results = {label: [] for label in labels}
    for round_index in range(repeats):
        order = labels[round_index % len(labels):] + labels[:round_index % len(labels)]
        for label in order:
            args, env = variants[label]
            seconds, code, _ = timed(args, env)
            if code == 0:
                results[label].append(seconds)
    return results


def importlib_cache(path):
    import importlib.util
    return importlib.util.cache_from_source(path)


def report_experiments(quick):
    section("定向实验（交错执行，抵消温度/缓存漂移）")
    drop = ("PYTHONPYCACHEPREFIX", "PYTHONDONTWRITEBYTECODE")

    stdlib_dir = os.path.dirname(os.__file__)
    tag = sys.implementation.cache_tag
    cache_dir = os.path.join(stdlib_dir, "__pycache__")
    pycs = [n for n in os.listdir(cache_dir) if n.endswith(".%s.pyc" % tag)] if os.path.isdir(cache_dir) else []
    say("E3 标准库 %s: __pycache__ 里有 %d 个 %s pyc，os 的 pyc %s" % (
        stdlib_dir, len(pycs), tag,
        "存在" if os.path.exists(importlib_cache(os.__file__)) else "不存在"))

    rounds = 3 if quick else 5
    for name in ("numpy", "scipy.optimize") if not quick else ("numpy",):
        code = dict(LIBS)[name]
        prefix = tempfile.mkdtemp(prefix="pyce_")
        try:
            warm_env = child_env(drop=("PYTHONDONTWRITEBYTECODE",), PYTHONPYCACHEPREFIX=prefix)
            timed(["-c", code], warm_env)  # populate the cache once
            variants = {
                "A  -B，包自带 pyc": (["-B", "-c", code], child_env(drop=drop)),
                "C  无 -B + 固定 pyc 目录(已预热)": (["-c", code], warm_env),
            }
            result = interleaved(variants, rounds if name == "numpy" else max(2, rounds - 2))
        finally:
            shutil.rmtree(prefix, ignore_errors=True)
        say("E1 %s（%d 轮交错）" % (name, len(next(iter(result.values()))) if result else 0))
        for label, times in result.items():
            say("    %-34s %s   全部: %s" % (label, summary(times), " ".join("%.2f" % t for t in times)))

    pythonpath = os.environ.get("PYTHONPATH", "")
    if not pythonpath:
        say("E2 PYTHONPATH 未设置，跳过 sys.path 实验")
        return
    entries = [e for e in pythonpath.split(":") if e]
    deduped, seen_keys = [], set()
    for entry in entries:
        key = inode_key(entry)
        if key is not None and key in seen_keys:
            continue
        seen_keys.add(key)
        deduped.append(entry)
    no_dist = [e for e in deduped if "dist-packages" not in e]
    stdlib_code = "import os, json, re, asyncio, subprocess, typing, inspect, ast, decimal, argparse"
    for label_code, code in (("numpy", dict(LIBS)["numpy"]), ("常用标准库", stdlib_code)):
        variants = {
            "当前 PYTHONPATH(%d 项)" % len(entries):
                (["-B", "-c", code], child_env(drop=drop, PYTHONPATH=":".join(entries))),
            "按 inode 去重(%d 项)" % len(deduped):
                (["-B", "-c", code], child_env(drop=drop, PYTHONPATH=":".join(deduped))),
            "去重且去掉 dist-packages(%d 项)" % len(no_dist):
                (["-B", "-c", code], child_env(drop=drop, PYTHONPATH=":".join(no_dist))),
        }
        result = interleaved(variants, rounds)
        say("E2 %s: sys.path 条目数的影响（%d 轮交错）" % (label_code, rounds))
        for label, times in result.items():
            say("    %-34s %s" % (label, summary(times)))
    say("E2 PYTHONPATH 当前值: %s" % pythonpath)
    say("E2 去重后: %s" % ":".join(deduped))


def main():
    global QUIET
    parser = argparse.ArgumentParser()
    parser.add_argument("--quick", action="store_true", help="fewer repeats, core libraries only")
    parser.add_argument("--skip-size", action="store_true", help="skip the rootfs size walk")
    parser.add_argument("--exp-only", action="store_true",
                        help="only run the targeted experiments (interleaved A/C and sys.path)")
    parser.add_argument("--quiet", action="store_true",
                        help="print nothing while measuring; print the whole report at the end")
    parser.add_argument("--out", metavar="FILE", help="also write the report to FILE (utf-8)")
    parser.add_argument("--history", action="store_true", help="show earlier runs and exit")
    parser.add_argument("--output-cost", action="store_true",
                        help="only measure how fast the terminal takes output")
    args = parser.parse_args()
    if args.history:
        print_history()
        return
    QUIET = args.quiet
    started = time.time()
    repeats = 2 if args.quick else 3
    libs = [item for item in LIBS if item[0] in CORE] if args.quick else LIBS
    begin = health_snapshot()
    end = None
    try:
        say("Debian 运行时测量  %s%s" % (time.strftime("%Y-%m-%d %H:%M:%S"),
                                         "  [quiet: 测量期间不向终端输出]" if QUIET else ""))
        report_health("开始", begin)
        if args.output_cost:
            report_output_cost()
        elif args.exp_only:
            report_experiments(args.quick)
        else:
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
            report_experiments(args.quick)
        end = health_snapshot()
        report_health("结束", end)
        section("开始 → 结束")
        say("CPU 纯计算 %d → %d ms；stat %.1f → %.1f us" % (
            begin["cpu_ms"], end["cpu_ms"], begin["stat_us"], end["stat_us"]))
        say("完成，用时 %.0fs" % (time.time() - started))
    finally:
        if QUIET:
            print("\n".join(REPORT), flush=True)
        if args.out:
            try:
                with open(args.out, "w", encoding="utf-8") as handle:
                    handle.write("\n".join(REPORT) + "\n")
                print("报告已写入 %s" % args.out, flush=True)
            except OSError as exc:
                print("写入 %s 失败: %s" % (args.out, exc), flush=True)
    record = {
        "time": time.strftime("%Y-%m-%d %H:%M:%S"),
        "mode": ("out-cost" if args.output_cost else "exp" if args.exp_only else
                 "quick" if args.quick else "full") + ("+q" if QUIET else ""),
        "total_s": round(time.time() - started),
        "cpu_ms_start": begin["cpu_ms"], "stat_us_start": begin["stat_us"],
        "mem_avail_start": begin.get("MemAvailable"), "temp_start": begin.get("temp_max_c"),
    }
    if end:
        record.update(cpu_ms_end=end["cpu_ms"], stat_us_end=end["stat_us"],
                      mem_avail_end=end.get("MemAvailable"), temp_end=end.get("temp_max_c"))
    record.update(METRICS)
    save_history(record)


if __name__ == "__main__":
    main()
