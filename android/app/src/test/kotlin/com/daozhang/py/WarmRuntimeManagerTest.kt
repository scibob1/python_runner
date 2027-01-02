package com.daozhang.py

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/**
 * Runs the real pyrunner_warm_server.py with the host's python3 in place of proot (the manager
 * only needs "a command that starts the server"). Skipped when python3 is not on the PATH.
 */
class WarmRuntimeManagerTest {
    private val server = listOf(
        "src/main/assets/python_hooks/pyrunner_warm_server.py",
        "app/src/main/assets/python_hooks/pyrunner_warm_server.py",
        "android/app/src/main/assets/python_hooks/pyrunner_warm_server.py"
    ).map { File(it) }.firstOrNull { it.isFile }

    private fun hasPython3(): Boolean = try {
        ProcessBuilder("python3", "-c", "pass").redirectErrorStream(true).start().waitFor() == 0
    } catch (_: Exception) {
        false
    }

    /**
     * A unix socket path is limited to 107 bytes and Gradle points java.io.tmpdir at
     * <module>/build/tmp/<task>, which is already about 85 characters on a CI runner, so the
     * socket directory is created directly under /tmp.
     */
    private fun shortTempDir(): File {
        assumeTrue(File("/tmp").isDirectory)
        return Files.createTempDirectory(File("/tmp").toPath(), "w").toFile()
    }

    private fun withManager(block: (WarmRuntimeManager, File) -> Unit) {
        assumeTrue(server != null && hasPython3())
        val directory = shortTempDir()
        val manager = WarmRuntimeManager(
            directory = directory,
            serverGuestPath = server!!.absolutePath,
            guestPython = "python3",
            peerUid = null,
            buildCommand = { args -> args },
            applyEnvironment = { }
        )
        try {
            block(manager, directory)
        } finally {
            manager.stop()
            directory.deleteRecursively()
        }
    }

    private fun waitUntil(timeoutMs: Long, condition: () -> Boolean): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            if (condition()) return true
            Thread.sleep(50)
        }
        return condition()
    }

    private val config = WarmRuntimePlan.Config(listOf("json"), 30, 4)

    @Test
    fun startsBecomesReadyAndStopsCleanly() = withManager { manager, directory ->
        assertFalse(manager.isReady())
        assertTrue(manager.start(config))
        assertTrue(waitUntil(15000) { manager.isReady() })
        assertTrue(manager.isRunning())
        assertEquals(config, manager.currentConfig())
        assertTrue(File(directory, "s").exists())
        manager.stop()
        assertFalse(manager.isRunning())
        assertFalse(manager.isReady())
        assertFalse(File(directory, "s").exists())
        assertFalse(File(directory, "s.json").exists())
    }

    @Test
    fun startingWithTheSameConfigKeepsTheRunningServer() = withManager { manager, _ ->
        assertTrue(manager.start(config))
        assertTrue(waitUntil(15000) { manager.isReady() })
        val status = manager.statusFile.readText()
        assertTrue(manager.start(config))
        assertEquals(status, manager.statusFile.readText())
    }

    @Test
    fun restartStartsANewServerWithTheNewConfig() = withManager { manager, _ ->
        assertTrue(manager.start(config))
        assertTrue(waitUntil(15000) { manager.isReady() })
        val first = WarmRuntimePlan.parseStatus(manager.statusFile.readText())!!.pid
        val other = WarmRuntimePlan.Config(listOf("json", "os"), 30, 4)
        assertTrue(manager.restart(other))
        assertTrue(waitUntil(15000) { manager.isReady() })
        assertEquals(other, manager.currentConfig())
        assertFalse(first == WarmRuntimePlan.parseStatus(manager.statusFile.readText())!!.pid)
    }

    @Test
    fun aServerThatDiesIsNotReady() = withManager { manager, _ ->
        assertTrue(manager.start(config))
        assertTrue(waitUntil(15000) { manager.isReady() })
        val pid = WarmRuntimePlan.parseStatus(manager.statusFile.readText())!!.pid!!
        assertEquals(0, ProcessBuilder("kill", "-9", pid.toString()).start().waitFor())
        assertTrue(waitUntil(5000) { !manager.isReady() })
        assertFalse(manager.isRunning())
    }

    @Test
    fun aCommandThatCannotStartReportsFailure() {
        val directory = shortTempDir()
        try {
            val manager = WarmRuntimeManager(directory, "srv", "python3", null,
                buildCommand = { listOf("/no/such/program") }, applyEnvironment = { })
            assertFalse(manager.start(config))
            assertFalse(manager.isReady())
            assertFalse(manager.isRunning())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun aTooLongSocketPathIsRefused() {
        val directory = Files.createTempDirectory("warm" + "x".repeat(110)).toFile()
        try {
            val manager = WarmRuntimeManager(directory, "srv", "python3", null,
                buildCommand = { it }, applyEnvironment = { })
            assertFalse(manager.start(config))
        } finally {
            directory.deleteRecursively()
        }
    }
}
