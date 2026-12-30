package club.geekpie.techpie.wear

import android.content.Context
import club.geekpie.techpie.integrations.xiaomi.XiaomiWearableClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Flutter channel adapter; all Xiaomi SDK discovery and communication lives in integrations/xiaomi. */
class BandBridge(
    context: Context,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {
    private val method = MethodChannel(messenger, METHOD_CHANNEL)
    private val events = EventChannel(messenger, EVENT_CHANNEL)
    private var sink: EventChannel.EventSink? = null
    private val client = XiaomiWearableClient(
        context = context,
        requestSnapshot = ::requestSnapshot,
        onStateChanged = { sink?.success(it) },
    )

    init {
        events.setStreamHandler(this)
        method.setMethodCallHandler(::onMethodCall)
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(client.status())
            "disconnect" -> {
                client.disconnect()
                result.success(client.status())
            }
            else -> client.execute(
                method = call.method,
                onSuccess = { result.success(it) },
                onError = { code, message -> result.error(code, message, null) },
                onNotImplemented = result::notImplemented,
            )
        }
    }

    private suspend fun requestSnapshot(name: String, arguments: Map<String, Any?>): Map<*, *> =
        suspendCancellableCoroutine { continuation ->
            method.invokeMethod(name, arguments, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (continuation.isActive) {
                        continuation.resume(result as? Map<*, *> ?: emptyMap<String, Any>())
                    }
                }

                override fun error(code: String, message: String?, details: Any?) {
                    if (continuation.isActive) {
                        continuation.resumeWithException(IllegalStateException(code))
                    }
                }

                override fun notImplemented() {
                    if (continuation.isActive) {
                        continuation.resumeWithException(IllegalStateException("Unsupported snapshot"))
                    }
                }
            })
        }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun dispose() {
        client.dispose()
        sink = null
        events.setStreamHandler(null)
        method.setMethodCallHandler(null)
    }

    private companion object {
        const val METHOD_CHANNEL = "techpie/band"
        const val EVENT_CHANNEL = "techpie/band_events"
    }
}
