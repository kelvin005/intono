package com.example.intono

import android.app.Activity
import io.flutter.plugin.common.MethodChannel

/**
 * The release build's stand-in for the developer tools (src/debug and src/profile have the real ones; ADR 0013 note): no WAV export,
 * no share provider, and the native library is built without the export entry point. Every call says "not implemented".
 */
object DebugTools {
    @Suppress("UNUSED_PARAMETER")
    fun exportAudio(audio: NativeAudio, path: String, result: MethodChannel.Result) = result.notImplemented()

    @Suppress("UNUSED_PARAMETER")
    fun share(activity: Activity, paths: List<String>, result: MethodChannel.Result) = result.notImplemented()
}
