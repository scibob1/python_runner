package com.daozhang.py

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WarmServerArgsTest {
    @Test
    fun preloadListIsTrimmedDeduplicatedAndOnlyKeepsModuleNames() {
        assertEquals(listOf("numpy", "matplotlib.pyplot"),
            WarmRuntimePlan.parsePreload(" numpy, matplotlib.pyplot ,numpy\nnumpy"))
        assertEquals(listOf("scipy.optimize"), WarmRuntimePlan.parsePreload("scipy.optimize,;rm -rf /,..a,1x,a-b,"))
        assertEquals(emptyList<String>(), WarmRuntimePlan.parsePreload(null))
        assertEquals(emptyList<String>(), WarmRuntimePlan.parsePreload(""))
        assertEquals(listOf("numpy", "matplotlib.pyplot"), WarmRuntimePlan.parsePreload(WarmRuntimePlan.DEFAULT_PRELOAD))
    }

    @Test
    fun serverArgsCarryEveryOption() {
        val config = WarmRuntimePlan.Config(listOf("numpy", "matplotlib.pyplot"), 600, 8)
        assertEquals(
            listOf("/usr/bin/python3", "-B", "-S", "/h/pyrunner_warm_server.py", "serve",
                "--socket", "/f/w/s", "--preload", "numpy,matplotlib.pyplot",
                "--idle-exit", "600", "--max-runs", "8", "--peer-uid", "10175"),
            WarmRuntimePlan.serverArgs("/usr/bin/python3", "/h/pyrunner_warm_server.py", "/f/w/s", config, 10175))
    }

    @Test
    fun serverArgsOmitPreloadAndPeerUidWhenNotGiven() {
        val args = WarmRuntimePlan.serverArgs("p", "srv", "/s", WarmRuntimePlan.Config(emptyList(), 60, 2), null)
        assertFalse(args.contains("--preload"))
        assertFalse(args.contains("--peer-uid"))
        assertEquals(listOf("p", "-B", "-S", "srv", "serve", "--socket", "/s",
            "--idle-exit", "60", "--max-runs", "2"), args)
    }

    @Test
    fun statusFileIsReadWithoutAJsonLibrary() {
        val ready = WarmRuntimePlan.parseStatus(
            "{\"protocol\": 1, \"pid\": 43581, \"started\": 1.5, \"ready\": true, \"socket\": \"/f/w/s\"}")
        assertNotNull(ready)
        assertTrue(ready!!.ready)
        assertEquals(43581, ready.pid)
        assertFalse(WarmRuntimePlan.parseStatus("{\"pid\": 7, \"ready\": false}")!!.ready)
        assertNull(WarmRuntimePlan.parseStatus(""))
        assertNull(WarmRuntimePlan.parseStatus("garbage"))
    }
}
