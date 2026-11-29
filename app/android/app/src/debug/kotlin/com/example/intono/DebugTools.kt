package com.example.intono

import android.app.Activity
import android.content.ClipData
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Intent
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Developer tools for debug and profile builds only (Kelechi, 2026-11-29; ADR 0013 note). The release build has a stub with the same
 * name that does nothing (src/release), so a release app contains neither the WAV export nor the share provider. This file is
 * identical in src/debug and src/profile.
 *
 * - [exportAudio]: writes the frozen replay ring of a finished run to a WAV file, only when the Dart side asks (the player turned on
 *   "Keep this run's audio", which is off by default).
 * - [share]: hands text/JSON/WAV files from the app's cache folder `debug_runs` to the system share sheet.
 */
object DebugTools {
    const val AUTHORITY = "com.example.intono.debugfiles"
    const val FOLDER = "debug_runs"

    private external fun nativeExportWav(handle: Long, path: String): Double

    fun exportAudio(audio: NativeAudio, path: String, result: MethodChannel.Result) {
        val handle = audio.debugHandle()
        if (handle == 0L || path.isEmpty()) {
            result.success(null)
            return
        }
        val first = nativeExportWav(handle, path)
        result.success(if (first >= 0.0) first else null)
    }

    fun share(activity: Activity, paths: List<String>, result: MethodChannel.Result) {
        val dir = File(activity.cacheDir, FOLDER).canonicalFile
        val files = paths.map { File(it).canonicalFile }.filter { it.parentFile == dir && it.isFile }
        if (files.isEmpty()) {
            result.success(false)
            return
        }
        val uris = ArrayList(files.map { Uri.parse("content://$AUTHORITY/${it.name}") })
        val send = Intent(if (uris.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE).apply {
            type = if (files.all { it.name.endsWith(".json") }) "application/json" else "*/*"
            if (uris.size == 1) putExtra(Intent.EXTRA_STREAM, uris[0]) else putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
            clipData = ClipData.newRawUri("intono debug run", uris[0]).also { c -> uris.drop(1).forEach { c.addItem(ClipData.Item(it)) } }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(Intent.createChooser(send, "Export run (debug)"))
        result.success(true)
    }
}

/** Serves the files of the cache folder `debug_runs` (read only) to the share target. Nothing else in the app is reachable through it. */
class DebugFileProvider : ContentProvider() {
    override fun onCreate() = true

    private fun fileFor(uri: Uri): File? {
        val name = uri.lastPathSegment ?: return null
        if (name.contains('/') || name.contains("..")) return null
        val dir = File(context?.cacheDir ?: return null, DebugTools.FOLDER).canonicalFile
        val f = File(dir, name).canonicalFile
        return if (f.parentFile == dir && f.isFile) f else null
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw SecurityException("read only")
        val f = fileFor(uri) ?: throw java.io.FileNotFoundException(uri.toString())
        return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? {
        val f = fileFor(uri) ?: return null
        val cols: Array<String> = projection?.let { p -> Array(p.size) { i -> p[i] } } ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val row: List<Any?> = cols.map<String, Any?> { c -> if (c == OpenableColumns.DISPLAY_NAME) f.name else if (c == OpenableColumns.SIZE) f.length() else null }
        return MatrixCursor(cols).apply { addRow(row.toTypedArray()) }
    }

    override fun getType(uri: Uri): String? = when (uri.lastPathSegment?.substringAfterLast('.', "")) {
        "json" -> "application/json"
        "wav" -> "audio/wav"
        else -> "application/octet-stream"
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
}
