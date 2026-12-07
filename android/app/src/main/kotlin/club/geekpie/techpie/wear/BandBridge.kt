package club.geekpie.techpie.wear

import android.content.Context
import android.content.Intent
import com.xiaomi.xms.wearable.Wearable
import com.xiaomi.xms.wearable.auth.Permission
import com.xiaomi.xms.wearable.exception.SignatureVerifyFailedException
import com.xiaomi.xms.wearable.message.OnMessageReceivedListener
import com.xiaomi.xms.wearable.service.OnServiceConnectionListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Registers inert channels. Only an explicit refresh from the Xiaomi page binds XMS. */
class BandBridge(
    private val context: Context,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {
    private val method = MethodChannel(messenger, "techpie/band")
    private val events = EventChannel(messenger, "techpie/band_events")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var sink: EventChannel.EventSink? = null
    private var active = false
    private var registered = false
    private var busy = false
    private var serviceConnected = false
    private var nodeId: String? = null
    private var nodeName: String? = null
    private var permissionGranted = false
    private var wearAppInstalled: Boolean? = null
    private var listenerNodeId: String? = null
    private var lastMessageAt: Long? = null
    private var lastPongAt: Long? = null
    private var lastError: String? = null
    private val messages = ArrayDeque<String>()

    private val serviceListener = object : OnServiceConnectionListener {
        override fun onServiceConnected() {
            scope.launch {
                if (active) {
                    serviceConnected = true
                    emitState()
                }
            }
        }

        override fun onServiceDisconnected() {
            scope.launch {
                if (active) {
                    scope.coroutineContext.cancelChildren()
                    clearNode()
                    serviceConnected = false
                    lastError = "小米运动健康已断开，请打开后重试"
                    emitState()
                }
            }
        }
    }

    private val messageListener = OnMessageReceivedListener { id, bytes ->
        scope.launch {
            if (!active || !permissionGranted || id != listenerNodeId || bytes.size > 16_384) {
                return@launch
            }
            val payload = runCatching { JSONObject(String(bytes, Charsets.UTF_8)) }.getOrNull()
                ?: return@launch
            val type = payload.optString("t")
            lastMessageAt = System.currentTimeMillis()
            if (type == "pong") lastPongAt = lastMessageAt
            // Diagnostics retain message kinds and sizes, never payloads or credentials.
            messages.addLast(type.take(40) + " (" + bytes.size + " bytes)")
            while (messages.size > 20) messages.removeFirst()
            emitState()
            runCatching {
                withTimeout(REQUEST_TIMEOUT_MS) {
                    when (type) {
                        "ping" -> send(id, JSONObject().put("t", "pong").toString())
                        "schedule.req" -> {
                            val response = requestSnapshot("scheduleRequest", mapOf(
                                "date" to payload.optString("date"),
                                "week" to payload.optBoolean("week", false),
                            ))
                            send(id, JSONObject(response).toString())
                        }
                        "assignments.req" -> {
                            val response = requestSnapshot("assignmentsRequest", emptyMap())
                            send(id, JSONObject(response).toString())
                        }
                    }
                }
            }
        }
    }

    init {
        events.setStreamHandler(this)
        method.setMethodCallHandler(::onMethodCall)
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status())
            "disconnect" -> {
                disconnect()
                result.success(status())
            }
            "refresh", "requestPermission", "sendTest", "sendNotification" -> request(result) {
                when (call.method) {
                    "refresh" -> refresh()
                    "requestPermission" -> {
                        val id = requireNode()
                        Wearable.getAuthApi(context)
                            .requestPermission(id, Permission.DEVICE_MANAGER, Permission.NOTIFY)
                            .awaitBandTask()
                        // Re-read the grant; a completed IPC is not proof of authorization.
                        permissionGranted = Wearable.getAuthApi(context)
                            .checkPermission(id, Permission.DEVICE_MANAGER).awaitBandTask()
                        if (permissionGranted) {
                            wearAppInstalled = Wearable.getNodeApi(context).isWearAppInstalled(id).awaitBandTask()
                            listen(id)
                        }
                    }
                    "sendTest" -> send(requireNode(), JSONObject().put("t", "ping").toString())
                    "sendNotification" -> {
                        val delivery = Wearable.getNotifyApi(context)
                            .sendNotify(requireNode(), "TechPie 测试通知", "小米穿戴通信测试")
                            .awaitBandTask()
                        check(delivery.isSuccess) { "手环拒绝了通知（status " + delivery.code + "）" }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun request(result: MethodChannel.Result, operation: suspend () -> Unit) {
        if (busy) {
            result.error("BUSY", "请等待当前操作完成", null)
            return
        }
        busy = true
        scope.launch {
            try {
                withTimeout(REQUEST_TIMEOUT_MS) { operation() }
                lastError = null
                emitState()
                result.success(status())
            } catch (_: TimeoutCancellationException) {
                clearNode()
                serviceConnected = false
                lastError = "小米运动健康未响应，请打开后重试"
                emitState()
                result.error("TIMEOUT", lastError, null)
            } catch (_: CancellationException) {
                result.error("DISCONNECTED", "小米穿戴连接已关闭", null)
            } catch (_: SignatureVerifyFailedException) {
                clearNode()
                lastError = "当前 APK 签名尚未通过小米穿戴平台注册校验（-6），请联系开发者"
                emitState()
                result.error("SIGNATURE_NOT_REGISTERED", lastError, null)
            } catch (error: Exception) {
                clearNode()
                lastError = if (error is CompanionUnavailable) {
                    "请先安装或启用小米运动健康，再重新连接"
                } else {
                    "小米穿戴通信失败，请检查配对和授权后重试"
                }
                emitState()
                result.error(if (error is CompanionUnavailable) "SERVICE_UNAVAILABLE" else "XMS_FAILED", lastError, null)
            } finally {
                busy = false
            }
        }
    }

    private suspend fun refresh() {
        val available = listOf("com.mi.health", "com.xiaomi.wearable").any { name ->
            context.packageManager.resolveService(
                Intent("com.xiaomi.wearable.XMS_WEARABLE_SERVICE").setPackage(name), 0,
            )?.serviceInfo?.let { it.enabled && it.applicationInfo.enabled } == true
        }
        if (!available) throw CompanionUnavailable()
        active = true
        if (!registered) {
            Wearable.getServiceApi(context).registerServiceConnectionListener(serviceListener)
            registered = true
        }
        val node = Wearable.getNodeApi(context).getConnectedNodes().awaitBandTask().firstOrNull()
        clearNode()
        if (node == null) return
        nodeId = node.id
        nodeName = node.name?.trim()
        permissionGranted = Wearable.getAuthApi(context)
            .checkPermission(node.id, Permission.DEVICE_MANAGER).awaitBandTask()
        if (permissionGranted) {
            wearAppInstalled = Wearable.getNodeApi(context).isWearAppInstalled(node.id).awaitBandTask()
            listen(node.id)
        }
    }

    private suspend fun listen(id: String) {
        if (listenerNodeId == id) return
        // Record before awaiting so a timeout can still remove an in-flight listener.
        listenerNodeId = id
        Wearable.getMessageApi(context).addListener(id, messageListener).awaitBandTask()
    }

    private fun requireNode(): String {
        check(active) { "Connection is closed" }
        return checkNotNull(nodeId) { "No wearable connected" }
    }

    private suspend fun send(id: String, payload: String) {
        if (payload.length <= CHUNK_SIZE) {
            Wearable.getMessageApi(context).sendMessage(id, payload.toByteArray()).awaitBandTask()
            return
        }
        val chunks = payload.chunked(CHUNK_SIZE)
        val type = JSONObject(payload).optString("t", "snap") + ".chunk"
        chunks.forEachIndexed { index, chunk ->
            val message = JSONObject().put("t", type).put("seq", index)
                .put("total", chunks.size).put("data", chunk).toString()
            Wearable.getMessageApi(context).sendMessage(id, message.toByteArray()).awaitBandTask()
        }
    }

    private suspend fun requestSnapshot(name: String, arguments: Map<String, Any?>): Map<*, *> =
        suspendCancellableCoroutine { continuation ->
            method.invokeMethod(name, arguments, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (continuation.isActive) continuation.resume(result as? Map<*, *> ?: emptyMap<String, Any>())
                }
                override fun error(code: String, message: String?, details: Any?) {
                    if (continuation.isActive) continuation.resumeWithException(IllegalStateException(code))
                }
                override fun notImplemented() {
                    if (continuation.isActive) continuation.resumeWithException(IllegalStateException("Unsupported snapshot"))
                }
            })
        }

    private fun clearNode() {
        listenerNodeId?.let { id -> runCatching { Wearable.getMessageApi(context).removeListener(id) } }
        listenerNodeId = null
        nodeId = null
        nodeName = null
        permissionGranted = false
        wearAppInstalled = null
    }

    private fun disconnect() {
        active = false
        scope.coroutineContext.cancelChildren()
        clearNode()
        if (registered) {
            runCatching { Wearable.getServiceApi(context).unregisterServiceConnectionListener(serviceListener) }
            registered = false
        }
        serviceConnected = false
        lastError = null
        lastMessageAt = null
        lastPongAt = null
        messages.clear()
    }

    private fun status(): Map<String, Any?> = mapOf(
        "serviceConnected" to serviceConnected, "nodeId" to nodeId, "nodeName" to nodeName,
        "permissionGranted" to permissionGranted, "wearAppInstalled" to wearAppInstalled,
        "lastError" to lastError, "lastMessageAt" to lastMessageAt, "lastPongAt" to lastPongAt,
        "messages" to messages.toList(),
    )

    private fun emitState() { if (active) sink?.success(status()) }
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) { sink = events }
    override fun onCancel(arguments: Any?) { sink = null }

    fun dispose() {
        disconnect()
        sink = null
        scope.cancel()
        events.setStreamHandler(null)
        method.setMethodCallHandler(null)
    }

    private class CompanionUnavailable : Exception()
    private companion object {
        const val REQUEST_TIMEOUT_MS = 8_000L
        const val CHUNK_SIZE = 2400
    }
}
