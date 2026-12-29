package com.daozhang.py

/** How a `pip install` run is shown in the package page's install log. */
internal object PipInstallLog {
    /** Unbuffered, so piped output arrives while pip is still working. */
    val environment = mapOf("PYTHONUNBUFFERED" to "1")

    fun exitLine(exitCode: Int): String {
        val hint = if (exitCode == 137 || exitCode == 9) {
            "（进程被强制结束，常见原因是内存不足）"
        } else {
            ""
        }
        return "pip 退出码 $exitCode$hint"
    }
}
