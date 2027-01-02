package com.daozhang.py

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class ProotLoaderFailureTest {
    @get:Rule
    val temp = TemporaryFolder()

    private fun retry(
        exitCode: Int = 182,
        elapsed: Long = 270,
        output: Boolean = false,
        stop: Boolean = false,
        timeout: Boolean = false,
        attempt: Int = 1,
        enabled: Boolean = true
    ) = ProotLoaderFailure.shouldRetry(exitCode, elapsed, output, stop, timeout, attempt, enabled)

    @Test
    fun anEarlySilentLoaderFailureIsRetried() {
        assertTrue(retry())
        assertTrue(retry(attempt = ProotLoaderFailure.MAX_RETRIES))
    }

    @Test
    fun nothingElseIsRetried() {
        assertFalse(retry(exitCode = 1))
        assertFalse(retry(exitCode = 137))
        assertFalse(retry(exitCode = 0))
        assertFalse(retry(elapsed = 5_000))
        assertFalse(retry(output = true))
        assertFalse(retry(stop = true))
        assertFalse(retry(timeout = true))
        assertFalse(retry(attempt = ProotLoaderFailure.MAX_RETRIES + 1))
    }

    @Test
    fun nothingIsRetriedWhileTheSwitchIsOff() {
        assertFalse(retry(enabled = false))
    }

    @Test
    fun theSwitchFileIsInTheFilesDirectoryNextToTheCache() {
        assertEquals(
            File("/data/user/0/app/files/auto_retry_182"),
            ProotLoaderFailure.retryMarker("/data/user/0/app/cache")
        )
    }

    @Test
    fun describeFileReportsMissingAndPresentFiles() {
        val present = temp.newFile("python3").also { it.writeText("abc") }
        assertTrue(ProotLoaderFailure.describeFile("python", present).startsWith("python: file size=3 read=true"))
        val missing = File(temp.root, "nope")
        assertEquals("env: MISSING ${missing.path}", ProotLoaderFailure.describeFile("env", missing))
    }

    @Test
    fun processesAreCountedByCommandLine() {
        val proc = temp.newFolder("proc")
        File(proc, "101").mkdirs()
        File(proc, "101/cmdline").writeText("/lib/libproot.so\u0000-0\u0000-r\u0000/rootfs")
        File(proc, "102").mkdirs()
        File(proc, "102/cmdline").writeText("/usr/bin/bash")
        File(proc, "103").mkdirs() // no cmdline (already gone)
        File(proc, "self").mkdirs()
        File(proc, "self/cmdline").writeText("proot")
        assertEquals(1, ProotLoaderFailure.countProcesses(proc, "proot"))
        assertEquals(0, ProotLoaderFailure.countProcesses(File(proc, "missing"), "proot"))
    }

    @Test
    fun availableMemoryIsReadFromMeminfo() {
        val meminfo = temp.newFile("meminfo")
        meminfo.writeText("MemTotal:       16000000 kB\nMemAvailable:    5242880 kB\nBuffers: 1 kB\n")
        assertEquals(5120L, ProotLoaderFailure.memAvailableMb(meminfo))
        assertNull(ProotLoaderFailure.memAvailableMb(File(temp.root, "none")))
    }

    @Test
    fun postMortemListsEverythingNeededToFindTheCause() {
        val proc = temp.newFolder("proc2")
        File(proc, "meminfo").writeText("MemAvailable:    2048 kB\n")
        val python = temp.newFile("python3")
        val text = ProotLoaderFailure.postMortem(
            attempt = 2,
            elapsedMillis = 271,
            files = listOf("python" to python, "env" to File(temp.root, "gone")),
            tempDir = File(temp.root, "run-1").absolutePath,
            procRoot = proc
        )
        assertTrue(text.contains("attempt 2 ended after 271 ms with exit 182"))
        assertTrue(text.contains("python: file"))
        assertTrue(text.contains("env: MISSING"))
        assertTrue(text.contains("proot temp dir: MISSING"))
        assertTrue(text.contains("proot processes: 0"))
        assertTrue(text.contains("MemAvailable: 2 MB"))
    }
}
