package com.daozhang.py

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PackageLocationsTest {
    @Test
    fun onlyTheAppDirectoryCountsAsUserSite() {
        val paths = listOf("/python-runner/site-packages")
        assertTrue(PackageLocations.isUserSite("/python-runner/site-packages/", paths))
        assertFalse(PackageLocations.isUserSite("/usr/local/lib/python3.11/dist-packages", paths))
    }

    @Test
    fun labelsEachInstallLocation() {
        assertEquals("应用目录", PackageLocations.label("/x", true, false))
        assertEquals("应用目录 · 依赖", PackageLocations.label("/x", true, true))
        assertEquals(
            "终端 /usr/local",
            PackageLocations.label("/usr/local/lib/python3.11/dist-packages", false, false)
        )
        assertEquals("系统", PackageLocations.label("/usr/lib/python3/dist-packages", false, false))
        assertEquals("/opt/pkgs", PackageLocations.label("/opt/pkgs", false, false))
    }
}
