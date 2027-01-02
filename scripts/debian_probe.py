#!/usr/bin/env python3
"""Second round of Debian runtime measurements (standard library only; nothing is installed).

    python3 debian_probe.py health [--note "battery 40%, charging"]   # ~15 s, appends to history
    python3 debian_probe.py history
    python3 debian_probe.py paths     # stat/open cost by kind of path (rootfs, bind mount, /tmp, /proc)
    python3 debian_probe.py fork      # warm interpreter + fork vs a cold start per script
    python3 debian_probe.py pyc       # are the .pyc files of site-packages still valid?
    python3 debian_probe.py optiland  # where the optiland import spends its time
    python3 debian_probe.py all       # health + paths + fork + pyc

Run `health` before and after something long (with --note) to see whether the phone itself
is in a slow phase. Every command prints a short plain-text report; copy all of it back.
"""
import argparse
import heapq
import importlib
import importlib.util
import json
import os
import statistics
import subprocess
import sys
import time

PYTHON = sys.executable or "python3"
HISTORY = os.path.join(os.path.expanduser("~"), ".debian_probe_history.jsonl")


def say(text=""):
    print(text, flush=True)


def title(text):
    say()
    say("== %s ==" % text)


def run_child(args, env=None, timeout=900):
    start = time.perf_counter()
    try:
        proc = subprocess.run([PYTHON] + args, env=env, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return time.perf_counter() - start, 124, "timeout"
    return time.perf_counter() - start, proc.returncode, proc.stderr


def median_runs(args, count):
    times = []
    for _ in range(count):
        seconds, code, _ = run_child(args)
        if code == 0:
            times.append(seconds)
    return statistics.median(times) if times else None


def stat_us(path, count=5000):
    start = time.perf_counter()
    for _ in range(count):
        try:
            os.stat(path)
        except OSError:
            pass
    return (time.perf_counter() - start) / count * 1e6


def open_us(path, count=1000):
    start = time.perf_counter()
    for _ in range(count):
        with open(path, "rb") as handle:
            handle.read(4096)
    return (time.perf_counter() - start) / count * 1e6


# -- health ------------------------------------------------------------------------------

def health(note):
    title("体检")
    best = None
    for _ in range(3):
        start = time.perf_counter()
        total = 0
        for i in range(1500000):
            total += i * i % 7
        spent = (time.perf_counter() - start) * 1000
        best = spent if best is None else min(best, spent)
    stat = stat_us(os.__file__)
    spawn = []
    for _ in range(20):
        start = time.perf_counter()
        subprocess.run(["/bin/true"])
        spawn.append((time.perf_counter() - start) * 1000)
    py_s = median_runs(["-B", "-S", "-c", "pass"], 3)
    py = median_runs(["-B", "-c", "pass"], 3)
    meminfo = {}
    try:
        with open("/proc/meminfo") as handle:
            for line in handle:
                key, _, rest = line.partition(":")
                meminfo[key] = int(rest.split()[0]) // 1024
    except (OSError, ValueError, IndexError):
        pass
    load = ""
    try:
        with open("/proc/loadavg") as handle:
            load = " ".join(handle.read().split()[:3])
    except OSError:
        pass
    record = {
        "time": time.strftime("%Y-%m-%d %H:%M:%S"), "note": note or "",
        "cpu_ms": round(best), "stat_us": round(stat), "true_ms": round(statistics.median(spawn), 1),
        "py_S_s": round(py_s, 3) if py_s else None, "py_s": round(py, 3) if py else None,
        "mem_avail_mb": meminfo.get("MemAvailable"), "load": load,
    }
    say("CPU 纯计算 150 万次循环   %d ms" % record["cpu_ms"])
    say("stat 开销（rootfs 文件）  %d us/次" % record["stat_us"])
    say("启动 /bin/true（fork+exec） 中位 %.1f ms，最大 %.1f ms" % (record["true_ms"], max(spawn)))
    say("python3 -B -S -c pass     中位 %s s" % record["py_S_s"])
    say("python3 -B -c pass        中位 %s s" % record["py_s"])
    say("内存可用 %s MB，loadavg %s" % (record["mem_avail_mb"], load))
    try:
        with open(HISTORY, "a", encoding="utf-8") as handle:
            handle.write(json.dumps(record, ensure_ascii=False) + "\n")
    except OSError:
        pass


def history():
    title("历史")
    try:
        with open(HISTORY, encoding="utf-8") as handle:
            rows = [json.loads(line) for line in handle if line.strip()]
    except (OSError, ValueError):
        say("还没有记录")
        return
    say("时间                 CPUms  stat_us  true_ms  py-S   py     内存MB  备注")
    for row in rows:
        say("%-19s  %5s  %7s  %7s  %5s  %5s  %6s  %s" % (
            row.get("time"), row.get("cpu_ms"), row.get("stat_us"), row.get("true_ms"),
            row.get("py_S_s"), row.get("py_s"), row.get("mem_avail_mb"), row.get("note", "")))


# -- stat cost by kind of path ------------------------------------------------------------

def paths():
    title("按路径类型的 stat / open+read 开销（1 个 rootfs 文件作基准）")
    candidates = [("rootfs 标准库文件", os.__file__)]
    entries = [e for e in os.environ.get("PYTHONPATH", "").split(":") if e]
    spec = None
    try:
        spec = importlib.util.find_spec("numpy")
    except (ImportError, ValueError):
        pass
    if spec and spec.origin:
        candidates.append(("绑定目录里的文件 numpy/__init__", spec.origin))
        for entry in entries[1:]:
            twin = os.path.join(entry, "numpy", "__init__.py")
            if os.path.exists(twin):
                candidates.append(("同一文件，经另一条路径（宿主路径）", twin))
                break
    for label, path in (("rootfs dist-packages 文件", "/usr/lib/python3/dist-packages/pip/__init__.py"),
                        ("/tmp 目录", "/tmp"), ("/ 根目录", "/"), ("/proc/self/stat", "/proc/self/stat"),
                        ("rootfs 里不存在的文件", "/usr/lib/python3.11/nope_nope.py")):
        candidates.append((label, path))
    for label, path in candidates:
        exists = os.path.exists(path)
        extra = ""
        if exists and os.path.isfile(path):
            extra = "  open+read %6.0f us" % open_us(path)
        say("%-34s stat %5.0f us%s   %s" % (label, stat_us(path), extra, path[:70]))
    say("对比方法：把「绑定目录」「同一文件经宿主路径」和第一行（rootfs）比；差距大才说明路径转换本身是成本")


# -- warm interpreter + fork --------------------------------------------------------------

WORK = {
    "numpy": ("numpy", "import numpy as np; a = np.ones((300, 300)); assert int((a @ a).sum()) == 27000000"),
    "scipy.optimize": ("scipy.optimize",
                       "import scipy.optimize as o; assert abs(o.minimize_scalar(lambda x: (x - 2) ** 2).x - 2) < 1e-4"),
    "matplotlib.pyplot": ("matplotlib.pyplot",
                          "import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as p; "
                          "f = p.figure(); p.plot([1, 2, 3]); f.canvas.draw(); p.close(f)"),
}


def fork_test(forks=5):
    title("预热解释器 + fork（每个脚本不再重新导入）")
    if not hasattr(os, "fork"):
        say("这个 Python 没有 os.fork")
        return
    env = dict(os.environ, MPLBACKEND="Agg")
    for name, (module, work) in WORK.items():
        cold, code, err = run_child(["-B", "-c", "import %s; %s" % (module, work)], env)
        if code != 0:
            say("%-18s 冷启动失败，跳过: %s" % (name, err.strip().splitlines()[-1][:80] if err.strip() else code))
            continue
        start = time.perf_counter()
        importlib.import_module(module)
        preload = time.perf_counter() - start
        times, bad = [], 0
        for _ in range(forks):
            start = time.perf_counter()
            pid = os.fork()
            if pid == 0:
                status = 0
                try:
                    exec(work, {"__name__": "__child__"})
                except BaseException:
                    status = 3
                os._exit(status)
            _, status = os.waitpid(pid, 0)
            times.append(time.perf_counter() - start)
            if status != 0:
                bad += 1
        say("%-18s 冷启动一次 %.2fs | 常驻进程预加载一次 %.2fs | fork 后跑同样的活 中位 %.3fs 最大 %.3fs | 失败 %d/%d" % (
            name, cold, preload, statistics.median(times), max(times), bad, forks))
        if times:
            say("%-18s 每个脚本节省约 %.2fs（%.0f 倍）" % ("", cold - statistics.median(times),
                                                      cold / max(statistics.median(times), 1e-6)))
    say("说明：子进程对已预加载的库只做一次很小的计算；failed>0 表示该库在 fork 后不安全（如线程池）")


# -- pyc validity -------------------------------------------------------------------------

def pyc_check(limit):
    title("site-packages 里 .pyc 是否仍然有效（暂存安装改过目录，需确认没让 pyc 失效）")
    tag = sys.implementation.cache_tag
    roots = [e for e in os.environ.get("PYTHONPATH", "").split(":") if e and "site-packages" in e][:1]
    if not roots:
        say("PYTHONPATH 里没有 site-packages")
        return
    root = roots[0]
    sources = []
    for current, dirs, files in os.walk(root):
        if "__pycache__" in dirs:
            dirs.remove("__pycache__")
        for file in files:
            if file.endswith(".py"):
                sources.append(os.path.join(current, file))
    step = max(1, len(sources) // limit)
    sample = sources[::step]
    ok = stale = missing = hashed = 0
    stale_by_pkg = {}
    for path in sample:
        directory, file = os.path.split(path)
        pyc = os.path.join(directory, "__pycache__", "%s.%s.pyc" % (file[:-3], tag))
        try:
            with open(pyc, "rb") as handle:
                header = handle.read(16)
        except OSError:
            missing += 1
            continue
        if len(header) < 16:
            stale += 1
            continue
        flags = int.from_bytes(header[4:8], "little")
        if flags & 1:
            hashed += 1
            continue
        info = os.stat(path)
        if (int.from_bytes(header[8:12], "little") == int(info.st_mtime) & 0xFFFFFFFF
                and int.from_bytes(header[12:16], "little") == info.st_size & 0xFFFFFFFF):
            ok += 1
        else:
            stale += 1
            package = os.path.relpath(path, root).split(os.sep)[0]
            stale_by_pkg[package] = stale_by_pkg.get(package, 0) + 1
    say("%s: 共 %d 个 .py，抽样 %d 个" % (root, len(sources), len(sample)))
    say("有效 %d，失效 %d，没有 pyc %d，hash 校验型 %d" % (ok, stale, missing, hashed))
    for package, count in heapq.nlargest(10, stale_by_pkg.items(), key=lambda item: item[1]):
        say("    失效最多: %-30s %d" % (package, count))
    if stale:
        say("失效的 pyc 每次导入都会重新编译：比有效时慢 30% 以上")


# -- optiland import ----------------------------------------------------------------------

def optiland_import():
    title("import optiland 在哪里花时间（-X importtime，约 30-60 秒）")
    seconds, code, err = run_child(["-B", "-X", "importtime", "-c", "import optiland"])
    rows = []
    for line in err.splitlines():
        if line.startswith("import time:") and "|" in line:
            parts = line[len("import time:"):].split("|")
            if len(parts) == 3 and parts[0].strip().isdigit():
                rows.append((int(parts[0]), int(parts[1]), parts[2].strip()))
    if code != 0 or not rows:
        say("失败: %s" % (err.strip().splitlines()[-1] if err.strip() else code))
        return
    say("总用时 %.1fs，%d 个模块" % (seconds, len(rows)))
    say("-- 累计耗时最高的顶层/子包（只看前 12） --")
    shown = 0
    for own, cumulative, name in heapq.nlargest(40, rows, key=lambda r: r[1]):
        if shown >= 12:
            break
        say("  %7.1fs cum  %7.1fs self  %s" % (cumulative / 1e6, own / 1e6, name))
        shown += 1
    say("-- 自身耗时最高 --")
    for own, cumulative, name in heapq.nlargest(8, rows):
        say("  %7.1fs self  %s" % (own / 1e6, name))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["health", "history", "paths", "fork", "pyc", "optiland", "all"])
    parser.add_argument("--note", default="")
    parser.add_argument("--limit", type=int, default=4000, help="pyc sample size")
    args = parser.parse_args()
    started = time.time()
    if args.command in ("health", "all"):
        health(args.note)
    if args.command == "history":
        history()
    if args.command in ("paths", "all"):
        paths()
    if args.command in ("fork", "all"):
        fork_test()
    if args.command in ("pyc", "all"):
        pyc_check(args.limit)
    if args.command == "optiland":
        optiland_import()
    say()
    say("完成，用时 %.0fs" % (time.time() - started))


if __name__ == "__main__":
    main()
