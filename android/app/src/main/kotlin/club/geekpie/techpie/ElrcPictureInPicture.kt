package club.geekpie.techpie

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Rational
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Only an explicit request from the recording player may shrink the activity. */
internal class ElrcPictureInPicture(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "techpie/player_pip")
    private val toggle = activity.packageName + ".ELRC_PIP_TOGGLE"
    private var registered = false
    private var active = false
    private var aspect = Rational(16, 9)
    private val controls = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (active && intent.action == toggle) channel.invokeMethod("toggle", null)
        }
    }

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            !activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
        ) {
            result.success(false)
            return
        }
        try {
            when (call.method) {
                "supported" -> result.success(true)
                "active" -> result.success(activity.isInPictureInPictureMode)
                "enter" -> {
                    val ratio = call.argument<Double>("aspectRatio") ?: 16.0 / 9.0
                    aspect = Rational((ratio.coerceIn(0.42, 2.38) * 1000).toInt(), 1000)
                    if (!registered) {
                        ContextCompat.registerReceiver(
                            activity, controls, IntentFilter(toggle), ContextCompat.RECEIVER_NOT_EXPORTED,
                        )
                        registered = true
                    }
                    val entered = activity.enterPictureInPictureMode(
                        params(call.argument<Boolean>("playing") == true),
                    )
                    if (!entered) unregister()
                    result.success(entered)
                }
                "playing" -> {
                    if (active) activity.setPictureInPictureParams(params(call.arguments == true))
                    result.success(true)
                }
                "exit", "dispose" -> {
                    // The system owns expand/close. Never leave a different page
                    // (e.g., after an account change) visible inside a PiP window.
                    if (activity.isInPictureInPictureMode) activity.moveTaskToBack(true)
                    modeChanged(false)
                    unregister()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (_: RuntimeException) {
            // Includes denied app ops and devices reporting unavailable PiP.
            if (!active) unregister()
            result.success(false)
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun params(playing: Boolean): PictureInPictureParams {
        val icon = if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        val label = if (playing) "暂停" else "播放"
        val intent = PendingIntent.getBroadcast(
            activity, 0, Intent(toggle).setPackage(activity.packageName), PendingIntent.FLAG_IMMUTABLE,
        )
        val action = RemoteAction(Icon.createWithResource(activity, icon), label, label, intent)
        return PictureInPictureParams.Builder()
            .setAspectRatio(aspect)
            .setActions(listOf(action))
            .build()
    }

    fun modeChanged(enabled: Boolean) {
        if (enabled == active || (enabled && !registered)) return
        active = enabled
        if (!enabled) unregister()
        channel.invokeMethod("changed", enabled)
    }

    fun onStop() {
        // Expanding PiP resumes the activity; closing it instead goes through onStop.
        if (active) channel.invokeMethod("dismissed", null)
    }

    private fun unregister() {
        if (registered) activity.unregisterReceiver(controls)
        registered = false
    }

    fun dispose() {
        unregister()
        channel.setMethodCallHandler(null)
    }
}
