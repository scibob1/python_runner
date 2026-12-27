package com.daozhang.py

import java.io.File

/**
 * proot's loader (termux/proot src/loader/loader.c) ends with exit status 182 whenever it cannot
 * open or map the program it was asked to start. On HarmonyOS this shows up as a script that
 * "fails" after ~0.3 s without printing anything and runs fine when started again.
 *
 * The main cause was proot's load address (see tool/patch_proot_address.py), so retrying is now
 * an experimental switch, off by default. When on, the run is retried a couple of times and every
 * failure leaves a short post-mortem in the script error log.
 */
internal object ProotLoaderFailure {
    const val EXIT_CODE = 182
    const val MAX_RETRIES = 2
    const val RETRY_DELAY_MILLIS = 300L

    /** A real script needs far longer than this just to start Python under proot. */
    private const val EARLY_MILLIS = 3_000L

    /** Written by the experimental page (experimental_page.dart) into the files directory. */
    const val RETRY_MARKER = "auto_retry_182"

    /** On Android java.io.tmpdir is the cache directory, a sibling of the files directory. */
    fun retryMarker(tmpDir: String): File = File(File(tmpDir).parentFile, "files/$RETRY_MARKER")

    private fun retryEnabled(): Boolean =
        System.getProperty("java.io.tmpdir")?.let { retryMarker(it).isFile } == true

    fun shouldRetry(
        exitCode: Int,
        elapsedMillis: Long,
        producedOutput: Boolean,
        stopRequested: Boolean,
        timedOut: Boolean,
        attempt: Int,
        enabled: Boolean = retryEnabled()
    ): Boolean =
        enabled &&
            exitCode == EXIT_CODE &&
            elapsedMillis < EARLY_MILLIS &&
            !producedOutput &&
            !stopRequested &&
            !timedOut &&
            attempt <= MAX_RETRIES

    fun describeFile(label: String, file: File): String {
        if (!file.exists()) return "$label: MISSING ${file.path}"
        val kind = if (file.isDirectory) "dir" else "file"
        return "$label: $kind size=${file.length()} read=${file.canRead()} exec=${file.canExecute()} ${file.path}"
    }

    fun postMortem(
        attempt: Int,
        elapsedMillis: Long,
        files: List<Pair<String, File>>,
        tempDir: String?,
        procRoot: File = File("/proc")
    ): String = buildString {
        appendLine("attempt $attempt ended after $elapsedMillis ms with exit $EXIT_CODE and no output")
        files.forEach { (label, file) -> appendLine(describeFile(label, file)) }
        if (tempDir != null) appendLine(describeFile("proot temp dir", File(tempDir)))
        appendLine("proot processes: ${countProcesses(procRoot, "proot")}")
        appendLine("MemAvailable: ${memAvailableMb(File(procRoot, "meminfo"))?.toString() ?: "?"} MB")
    }

    /** Number of processes whose command line mentions [needle] (best effort, 0 when unreadable). */
    fun countProcesses(procRoot: File, needle: String): Int {
        val entries = procRoot.listFiles() ?: return 0
        return entries.count { entry ->
            entry.name.all { it.isDigit() } && try {
                File(entry, "cmdline").readText().contains(needle)
            } catch (_: Exception) {
                false
            }
        }
    }

    fun memAvailableMb(meminfo: File): Long? = try {
        meminfo.useLines { lines ->
            lines.firstOrNull { it.startsWith("MemAvailable:") }
                ?.split(Regex("\\s+"))
                ?.getOrNull(1)
                ?.toLongOrNull()
                ?.div(1024)
        }
    } catch (_: Exception) {
        null
    }
}
