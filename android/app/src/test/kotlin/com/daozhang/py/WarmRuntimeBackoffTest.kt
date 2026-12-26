package com.daozhang.py

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class WarmRuntimeBackoffTest {
    private val config = WarmRuntimePlan.Config(listOf("numpy"), 600, 8)

    @Test
    fun aServerThatDiesRightAfterStartingIsNotRespawnedOnEveryRun() {
        assumeTrue(File("/bin/sh").exists() && File("/tmp").isDirectory)
        // short path: a unix socket path is limited to 107 bytes (Gradle's java.io.tmpdir is longer)
        val directory = Files.createTempDirectory(File("/tmp").toPath(), "w").toFile()
        var builds = 0
        val manager = WarmRuntimeManager(directory, "srv", "python3", null,
            buildCommand = { builds++; listOf("/bin/sh", "-c", "exit 3") }, applyEnvironment = { })
        try {
            assertTrue(manager.start(config))
            val deadline = System.currentTimeMillis() + 5000
            while (manager.isRunning() && System.currentTimeMillis() < deadline) Thread.sleep(20)
            assertFalse(manager.isRunning())
            // the caller asks again on every run: no new process while the cooldown lasts
            assertFalse(manager.start(config))
            assertFalse(manager.start(config))
            assertEquals(1, builds)
            assertFalse(manager.isReady())
            // an explicit restart (package change, settings change) is not held back
            assertTrue(manager.restart(config))
            assertEquals(2, builds)
        } finally {
            manager.stop()
            directory.deleteRecursively()
        }
    }
}
