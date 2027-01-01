package com.daozhang.py

import java.io.File

/**
 * Host device nodes bound into the Debian guest. The rootfs ships no usable ones
 * (no /dev/urandom or /dev/random, and /dev/null is a regular file), which breaks
 * e.g. C++ std::random_device in TensorFlow. The CPU directory of /sys is bound too:
 * cpuinfo (torch) reads the processor list and MIDR registers there. ptmx and pts let
 * programs in the guest (apt) open pseudo-terminals.
 */
internal object GuestDeviceNodes {
    val paths = listOf(
        "/dev/null", "/dev/zero", "/dev/urandom", "/dev/random",
        "/sys/devices/system/cpu", "/dev/ptmx", "/dev/pts"
    )

    fun present(exists: (String) -> Boolean = { File(it).exists() }): List<String> =
        paths.filter(exists)
}
