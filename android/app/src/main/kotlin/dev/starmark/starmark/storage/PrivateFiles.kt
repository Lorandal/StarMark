package dev.starmark.starmark.storage

import java.io.File

/** All engine-supplied paths must stay below the app workspace after symlink resolution. */
internal class PrivateFiles(root: File) {
    val baseDir = root.canonicalFile.apply { check(isDirectory || mkdirs()) { "无法创建应用资源目录" } }

    fun resolve(path: String): File {
        val file = File(path).canonicalFile
        require(file.path.startsWith(baseDir.path + File.separator)) { "文件不在应用资源目录" }
        return file
    }
}
