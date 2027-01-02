package com.daozhang.py

import java.io.File

/**
 * Host device nodes bound into the Debian guest. The rootfs ships no usable ones
 * (no /dev/urandom or /dev/random, and /dev/null is a regular file), which breaks
 * e.g. C++ std::random_device in TensorFlow. The CPU directory of /sys is bound too:
 * cpuinfo (torch) reads the processor list and MIDR registers there. /dev/pts is left
 * out: the app may not read it on the HarmonyOS test device, and proot then warns on
 * every start while openpty still fails.
 */
internal object GuestDeviceNodes {
    val paths = listOf(
        "/dev/null", "/dev/zero", "/dev/urandom", "/dev/random",
        "/sys/devices/system/cpu"
    )

    fun present(exists: (String) -> Boolean = { File(it).exists() }): List<String> =
        paths.filter(exists)
}
