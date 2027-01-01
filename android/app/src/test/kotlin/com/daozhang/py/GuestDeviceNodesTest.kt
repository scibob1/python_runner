package com.daozhang.py

import org.junit.Assert.assertEquals
import org.junit.Test

class GuestDeviceNodesTest {
    @Test
    fun bindsSingleNodesAndNeverTheWholeDevDirectory() {
        assertEquals(
            listOf(
                "/dev/null", "/dev/zero", "/dev/urandom", "/dev/random",
                "/sys/devices/system/cpu", "/dev/ptmx", "/dev/pts"
            ),
            GuestDeviceNodes.present { true }
        )
    }

    @Test
    fun skipsNodesTheHostDoesNotHave() {
        assertEquals(
            listOf("/dev/null", "/dev/urandom"),
            GuestDeviceNodes.present { it == "/dev/null" || it == "/dev/urandom" }
        )
    }
}
