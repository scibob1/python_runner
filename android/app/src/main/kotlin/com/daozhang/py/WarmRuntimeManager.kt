package com.daozhang.py

import java.io.File
import java.util.concurrent.TimeUnit

/**
 * Owns the warm Python server process (pyrunner_warm_server.py running inside proot).
 *
 * Android-free on purpose: the command is produced by [buildCommand] (guest arguments -> the
 * full proot command) and the host environment by [applyEnvironment], so the lifecycle can be
 * tested on the JVM with a plain python3 in place of proot. [directory] holds the socket `s`,
 * its status file `s.json` and `server.log`; keep its path short, a unix socket path is limited
 * to 107 bytes.
 *
 * start() never blocks on the preload (seconds); callers ask [isReady] per run and start
 * cold until it is true.
 */
internal class WarmRuntimeManager(
    private val directory: File,
    private val serverGuestPath: String,
    private val guestPython: String,
    private val peerUid: Int?,
    private val buildCommand: (List<String>) -> List<String>,
    private val applyEnvironment: (MutableMap<String, String>) -> Unit,
    private val killProcess: (Process) -> Unit = { it.destroyForcibly() },
    private val log: (String) -> Unit = {}
) {
    val socketFile: File = File(directory, "s")
    val statusFile: File = File(directory, "s.json")
    val logFile: File = File(directory, "server.log")

    private val lock = Any()
    private var process: Process? = null
    private var config: WarmRuntimePlan.Config? = null
    private var startedAt = 0L

    val socketPath: String get() = socketFile.absolutePath

    /** Starts the server with [wanted], or keeps the running one when it was started with the same config. */
    fun start(wanted: WarmRuntimePlan.Config): Boolean = synchronized(lock) {
        val running = process
        if (running != null && running.isAlive && config == wanted) return true
        if (running != null && config == wanted && System.currentTimeMillis() - startedAt < RESTART_COOLDOWN_MS) {
            // it died right after we started it (nothing else stops it that early): do not spawn
            // a new proot on every run, the caller keeps starting cold meanwhile
            return false
        }
        stopLocked()
        if (!WarmRuntimePlan.socketPathFits(socketPath)) {
            log("warm server not started: socket path too long ($socketPath)")
            return false
        }
        try {
            directory.mkdirs()
            if (logFile.length() > MAX_LOG_BYTES) logFile.delete()
            val command = buildCommand(
                WarmRuntimePlan.serverArgs(guestPython, serverGuestPath, socketPath, wanted, peerUid))
            val builder = ProcessBuilder(command)
            applyEnvironment(builder.environment())
            builder.redirectErrorStream(true)
            builder.redirectOutput(ProcessBuilder.Redirect.appendTo(logFile))
            process = builder.start()
            config = wanted
            startedAt = System.currentTimeMillis()
            log("warm server started: preload=${wanted.preload}")
            true
        } catch (e: Exception) {
            log("warm server failed to start: ${e.javaClass.simpleName}: ${e.message}")
            process = null
            config = null
            false
        }
    }

    /** True when the process is alive, has written its status file with ready=true and the socket exists. */
    fun isReady(): Boolean = synchronized(lock) {
        val running = process ?: return false
        if (!running.isAlive || !socketFile.exists()) return false
        val status = try {
            WarmRuntimePlan.parseStatus(statusFile.readText())
        } catch (_: Exception) {
            null
        }
        status?.ready == true
    }

    fun isRunning(): Boolean = synchronized(lock) { process?.isAlive == true }

    fun currentConfig(): WarmRuntimePlan.Config? = synchronized(lock) { if (process?.isAlive == true) config else null }

    fun stop() = synchronized(lock) { stopLocked() }

    /** Stops the server and starts it again with [wanted] (after a package change, for example). */
    fun restart(wanted: WarmRuntimePlan.Config): Boolean = synchronized(lock) {
        stopLocked()
        start(wanted)
    }

    /** One line for the diagnostics page. */
    fun describe(): String = synchronized(lock) {
        val running = process
        when {
            running == null -> "warm runtime: not started"
            !running.isAlive -> "warm runtime: exited (code ${running.exitValue()}), log ${logFile.absolutePath}"
            isReady() -> "warm runtime: ready, preload=${config?.preload}"
            else -> "warm runtime: starting, preload=${config?.preload}"
        }
    }

    private fun stopLocked() {
        val running = process
        process = null
        config = null
        if (running != null) {
            try {
                running.destroy()
                if (!running.waitFor(STOP_GRACE_SECONDS, TimeUnit.SECONDS)) killProcess(running)
            } catch (_: Exception) {
            }
        }
        statusFile.delete()
        socketFile.delete()
    }

    private companion object {
        const val MAX_LOG_BYTES = 256L * 1024
        const val STOP_GRACE_SECONDS = 2L
        const val RESTART_COOLDOWN_MS = 60_000L
    }
}
