package com.daozhang.py

import java.util.Base64
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WarmRuntimePlanTest {
    @Test
    fun warmOnlyWhenEnabledAndServerReady() {
        assertTrue(WarmRuntimePlan.useWarm(enabled = true, serverReady = true))
        assertFalse(WarmRuntimePlan.useWarm(enabled = true, serverReady = false))
        assertFalse(WarmRuntimePlan.useWarm(enabled = false, serverReady = true))
        assertFalse(WarmRuntimePlan.useWarm(enabled = false, serverReady = false))
    }

    @Test
    fun hookFilesIncludeTheWarmScripts() {
        assertTrue(WarmRuntimePlan.HOOK_FILES.containsAll(
            listOf("http_debug_hook.py", "pyrunner_warm_client.py", "pyrunner_warm_server.py")))
        assertEquals(WarmRuntimePlan.HOOK_FILES.size, WarmRuntimePlan.HOOK_FILES.toSet().size)
    }

    @Test
    fun socketPathLimitIsCountedInBytes() {
        assertTrue(WarmRuntimePlan.socketPathFits("/data/user/0/com.daozhang.py/files/w/s"))
        assertTrue(WarmRuntimePlan.socketPathFits("/" + "a".repeat(106)))
        assertFalse(WarmRuntimePlan.socketPathFits("/" + "a".repeat(107)))
        // 36 CJK characters are 108 bytes
        assertFalse(WarmRuntimePlan.socketPathFits("/" + "\u4e2d".repeat(36)))
        assertFalse(WarmRuntimePlan.socketPathFits(""))
    }

    @Test
    fun requestJsonEscapesEverythingPythonCodeCanContain() {
        val json = WarmRuntimePlan.requestJson(
            code = "print(\"a\\n\")\n\tx='\u0001'\u2028",
            cwd = "/root",
            env = linkedMapOf("A" to "1", "B" to "q\"r"),
            python = "/usr/bin/python3",
            flags = listOf("-B")
        )
        assertEquals(
            "{\"protocol\":1,\"code\":\"print(\\\"a\\\\n\\\")\\n\\tx='\\u0001'\\u2028\"," +
                "\"cwd\":\"/root\",\"env\":{\"A\":\"1\",\"B\":\"q\\\"r\"}," +
                "\"python\":\"/usr/bin/python3\",\"flags\":[\"-B\"]}",
            json
        )
    }

    @Test
    fun emptyEnvAndFlagsStillFormValidJson() {
        assertEquals(
            "{\"protocol\":1,\"code\":\"\",\"cwd\":\"/\",\"env\":{},\"python\":\"p\",\"flags\":[]}",
            WarmRuntimePlan.requestJson("", "/", emptyMap(), "p", emptyList())
        )
    }

    @Test
    fun clientCommandCarriesTheRequestAsBase64() {
        val json = WarmRuntimePlan.requestJson("pass", "/root", mapOf("K" to "V"), "/usr/bin/python3", listOf("-B"))
        val command = WarmRuntimePlan.clientRunCommand(
            "/usr/bin/python3", "/h/pyrunner_warm_client.py", "/f/w/s", json)
        assertNotNull(command)
        command!!
        assertEquals(listOf("/usr/bin/python3", "-B", "-S", "/h/pyrunner_warm_client.py",
            "run", "--socket", "/f/w/s", "--request-b64"), command.take(8))
        assertEquals(9, command.size)
        assertEquals(json, String(Base64.getDecoder().decode(command[8]), Charsets.UTF_8))
    }

    @Test
    fun clientCommandIsRefusedWhenSocketPathOrRequestIsTooLong() {
        val json = WarmRuntimePlan.requestJson("pass", "/root", emptyMap(), "p", emptyList())
        assertNull(WarmRuntimePlan.clientRunCommand("p", "c", "/" + "a".repeat(107), json))
        val huge = WarmRuntimePlan.requestJson("x".repeat(100_000), "/root", emptyMap(), "p", emptyList())
        assertNull(WarmRuntimePlan.clientRunCommand("p", "c", "/s", huge))
    }
}
