package com.daozhang.py

/** Where a package reported by `pip list -v` lives, as shown in the package page. */
internal object PackageLocations {
    fun isUserSite(location: String, userSitePaths: Collection<String>): Boolean =
        userSitePaths.any { it.trimEnd('/') == location.trimEnd('/') }

    fun label(location: String, inUserSite: Boolean, isDependency: Boolean): String = when {
        inUserSite -> if (isDependency) "应用目录 · 依赖" else "应用目录"
        location.startsWith("/usr/local/") -> "终端 /usr/local"
        location.startsWith("/root/.local/") -> "终端 ~/.local"
        location.startsWith("/usr/lib/") -> "系统"
        else -> location
    }
}
