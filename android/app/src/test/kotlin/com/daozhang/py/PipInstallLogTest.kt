package com.daozhang.py

import org.junit.Assert.assertEquals
import org.junit.Test

class PipInstallLogTest {
    @Test
    fun exitLineAlwaysCarriesTheCode() {
        assertEquals("pip 退出码 0", PipInstallLog.exitLine(0))
        assertEquals("pip 退出码 1", PipInstallLog.exitLine(1))
        assertEquals("pip 退出码 137（进程被强制结束，常见原因是内存不足）", PipInstallLog.exitLine(137))
    }
}
