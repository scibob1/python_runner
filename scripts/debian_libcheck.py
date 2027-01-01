#!/usr/bin/env python3
"""Check and time common scientific libraries in the Debian runtime.

Run it in the app's Debian terminal; nothing is installed or changed:

    python3 debian_libcheck.py

Each library runs in its own process, so a crash in one does not stop the rest.
Libraries that are not installed are reported as such. Copy the whole report back.
"""
import os
import platform
import subprocess
import sys
import time

PREAMBLE = "import time\nt = time.perf_counter()\n"
MIDDLE = "\nimported = time.perf_counter() - t\nt = time.perf_counter()\n"
END = "\nprint(f'RESULT import {imported:.2f}s run {time.perf_counter() - t:.2f}s {info}')\n"

CHECKS = [
    ("numpy", "import numpy as np",
     "a = np.random.rand(600, 600); (a @ a).sum(); info = np.__version__"),
    ("scipy", "import numpy as np, scipy, scipy.linalg",
     "scipy.linalg.inv(np.random.rand(500, 500)); info = scipy.__version__"),
    ("pandas", "import numpy as np, pandas as pd",
     "d = pd.DataFrame({'k': np.arange(200000) % 100, 'v': np.random.rand(200000)})\n"
     "d.groupby('k').v.mean(); info = pd.__version__"),
    ("matplotlib", "import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt, io",
     "plt.plot(range(1000)); plt.savefig(io.BytesIO(), format='png'); info = matplotlib.__version__"),
    ("scikit-learn", "import numpy as np, sklearn; from sklearn.linear_model import LogisticRegression",
     "x = np.random.rand(3000, 10); LogisticRegression().fit(x, x[:, 0] > .5); info = sklearn.__version__"),
    ("opencv", "import numpy as np, cv2",
     "cv2.GaussianBlur(np.zeros((1000, 1000, 3), np.uint8), (11, 11), 0); info = cv2.__version__"),
    ("pillow", "import PIL; from PIL import Image",
     "Image.new('RGB', (2000, 2000)).resize((500, 500)); info = PIL.__version__"),
    ("polars", "import polars as pl",
     "pl.DataFrame({'v': range(200000)}).select(pl.col('v').sum()); info = pl.__version__"),
    ("torch", "import torch",
     "a = torch.rand(600, 600); (a @ a).sum(); info = f'{torch.__version__} threads={torch.get_num_threads()}'"),
    ("tensorflow", "import os; os.environ['TF_CPP_MIN_LOG_LEVEL'] = '2'; import tensorflow as tf",
     "a = tf.random.uniform((600, 600)); tf.reduce_sum(a @ a); info = tf.__version__"),
]


def run(load, work):
    code = PREAMBLE + load + MIDDLE + work + END
    start = time.perf_counter()
    try:
        done = subprocess.run([sys.executable, "-c", code], capture_output=True,
                              text=True, timeout=300)
    except subprocess.TimeoutExpired:
        return "FAIL timeout after 300s"
    total = time.perf_counter() - start
    for line in done.stdout.splitlines():
        if line.startswith("RESULT "):
            return f"OK {line[7:]} (process {total:.2f}s)"
    lines = [x for x in done.stderr.strip().splitlines() if x.strip()]
    last = lines[-1] if lines else "no output"
    if "ModuleNotFoundError" in last:
        return "not installed"
    return f"FAIL exit={done.returncode} {last[:200]}"


def main():
    print(f"python {platform.python_version()} {platform.machine()} cpus={os.cpu_count()}")
    for name, load, work in CHECKS:
        print(f"{name}: {run(load, work)}", flush=True)


if __name__ == "__main__":
    main()
