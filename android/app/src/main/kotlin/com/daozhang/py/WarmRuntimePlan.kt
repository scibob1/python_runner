package com.daozhang.py

import java.util.Base64

/**
 * Pure (Android-free) pieces of the warm Python runtime: which hook files are shipped,
 * whether a run may go through the warm client, and the exact command / request it uses.
 *
 * The warm client (assets/python_hooks/pyrunner_warm_client.py) replaces the
 * `python3 -B -c <launcher>` command. It sends {code, cwd, env, python, flags} to the warm
 * server and, when the server is missing or refuses, execs the very same cold command
 * itself, so a warm run can always fall back to what a cold run would have done.
 */
internal object WarmRuntimePlan {
    /** Must match PROTOCOL in pyrunner_warm_server.py. */
    const val PROTOCOL = 1
    const val CLIENT_FILE = "pyrunner_warm_client.py"
    const val SERVER_FILE = "pyrunner_warm_server.py"

    /** Every file copied from assets/python_hooks into the hooks directory. */
    val HOOK_FILES: List<String> = listOf("http_debug_hook.py", CLIENT_FILE, SERVER_FILE)

    /** sockaddr_un.sun_path is 108 bytes including the terminating NUL. */
    const val MAX_SOCKET_PATH_BYTES = 107

    /** One argv string is limited to 128 KiB (MAX_ARG_STRLEN); stay well below. */
    const val MAX_REQUEST_ARG_CHARS = 96 * 1024

    fun socketPathFits(path: String): Boolean =
        path.isNotEmpty() && path.toByteArray(Charsets.UTF_8).size <= MAX_SOCKET_PATH_BYTES

    /** Warm only when the feature is on and the server is already up; otherwise start cold directly. */
    fun useWarm(enabled: Boolean, serverReady: Boolean): Boolean = enabled && serverReady

    /** The JSON request the client sends to the server (and re-uses for its cold fallback). */
    fun requestJson(
        code: String,
        cwd: String,
        env: Map<String, String>,
        python: String,
        flags: List<String>
    ): String = buildString {
        append("{\"protocol\":").append(PROTOCOL)
        append(",\"code\":").append(jsonString(code))
        append(",\"cwd\":").append(jsonString(cwd))
        append(",\"env\":{")
        env.entries.forEachIndexed { index, (key, value) ->
            if (index > 0) append(',')
            append(jsonString(key)).append(':').append(jsonString(value))
        }
        append("},\"python\":").append(jsonString(python))
        append(",\"flags\":[")
        flags.forEachIndexed { index, flag ->
            if (index > 0) append(',')
            append(jsonString(flag))
        }
        append("]}")
    }

    /**
     * `python3 -B -S pyrunner_warm_client.py run --socket S --request-b64 B64`, or null when the
     * request would not fit in one argv string (the caller then runs the cold command).
     */
    fun clientRunCommand(
        python: String,
        clientPath: String,
        socketPath: String,
        requestJson: String
    ): List<String>? {
        if (!socketPathFits(socketPath)) return null
        val encoded = Base64.getEncoder().encodeToString(requestJson.toByteArray(Charsets.UTF_8))
        if (encoded.length > MAX_REQUEST_ARG_CHARS) return null
        return listOf(python, "-B", "-S", clientPath, "run", "--socket", socketPath, "--request-b64", encoded)
    }

    internal fun jsonString(value: String): String = buildString(value.length + 2) {
        append('"')
        value.forEach { ch ->
            when {
                ch == '"' -> append("\\\"")
                ch == '\\' -> append("\\\\")
                ch == '\n' -> append("\\n")
                ch == '\r' -> append("\\r")
                ch == '\t' -> append("\\t")
                ch < ' ' || ch == '\u2028' || ch == '\u2029' -> append(String.format("\\u%04x", ch.code))
                else -> append(ch)
            }
        }
        append('"')
    }
}
