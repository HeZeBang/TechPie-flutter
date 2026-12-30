package club.geekpie.techpie.integrations.xiaomi

import android.content.Context
import android.content.Intent
import com.xiaomi.xms.wearable.Status
import com.xiaomi.xms.wearable.Wearable
import com.xiaomi.xms.wearable.auth.Permission
import com.xiaomi.xms.wearable.exception.DeviceDisconnectedException
import com.xiaomi.xms.wearable.exception.PermissionDeniedException
import com.xiaomi.xms.wearable.exception.SignatureVerifyFailedException
import com.xiaomi.xms.wearable.service.OnServiceConnectionListener
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.withTimeout
import org.json.JSONObject

/** Owns XMS discovery, permission, message IPC and cleanup; the host supplies snapshots. */
internal class XiaomiWearableClient(
    context: Context,
    private val requestSnapshot: suspend (String, Map<String, Any?>) -> Map<*, *>,
    private val onStateChanged: (Map<String, Any?>) -> Unit,
) {
    private val context = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var serviceSession: ServiceSession? = null
    private var messageSubscription: MessageSubscription? = null
    private var busy = false
    private var serviceConnected = false
    private var nodeId: String? = null
    private var nodeName: String? = null
    private var permissionGranted = false
    private var wearAppInstalled: Boolean? = null
    private var lastMessageAt: Long? = null
    private var lastPongAt: Long? = null
    private var lastError: String? = null
    private val sendMutex = Mutex()
    private val messages = ArrayDeque<String>()

    fun status(): Map<String, Any?> = mapOf(
        "serviceConnected" to serviceConnected,
        "nodeId" to nodeId,
        "nodeName" to nodeName,
        "permissionGranted" to permissionGranted,
        "wearAppInstalled" to wearAppInstalled,
        "lastError" to lastError,
        "lastMessageAt" to lastMessageAt,
        "lastPongAt" to lastPongAt,
        "messages" to messages.toList(),
    )

    /** Runs one explicit setting-page request; constructing this client is inert. */
    fun execute(
        method: String,
        onSuccess: (Map<String, Any?>) -> Unit,
        onError: (String, String) -> Unit,
        onNotImplemented: () -> Unit,
    ) {
        if (method !in METHODS) {
            onNotImplemented()
            return
        }
        if (!scope.isActive) {
            onError("DISCONNECTED", CONNECTION_CLOSED)
            return
        }
        if (busy) {
            onError("BUSY", "请等待当前操作完成")
            return
        }
        busy = true
        // Channel method calls arrive on main. Start there so disconnect can
        // always cancel a request that has entered its try/finally block.
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            try {
                withTimeout(if (method == "requestPermission") PERMISSION_TIMEOUT_MS else REQUEST_TIMEOUT_MS) {
                    perform(method)
                }
                lastError = null
                val state = status()
                onStateChanged(state)
                onSuccess(state)
            } catch (_: TimeoutCancellationException) {
                failRequest(
                    "TIMEOUT",
                    if (method == "requestPermission") "通信授权等待超时，可重新申请授权"
                    else "小米运动健康未响应，请打开后重试",
                    onError, disconnect = method == "refresh",
                )
            } catch (_: CancellationException) {
                onError("DISCONNECTED", CONNECTION_CLOSED)
            } catch (_: DeviceDisconnectedException) {
                failRequest("DISCONNECTED", CONNECTION_CLOSED, onError, disconnect = true)
            } catch (_: PermissionDeniedException) {
                permissionGranted = false
                wearAppInstalled = null
                removeMessageListener()
                failRequest("PERMISSION_DENIED", "通信授权未获批准，可重新申请授权", onError)
            } catch (_: SignatureVerifyFailedException) {
                failRequest(
                    "SIGNATURE_NOT_REGISTERED",
                    "当前 APK 签名尚未通过小米穿戴平台注册校验（-6），请联系开发者",
                    onError,
                )
            } catch (_: CompanionUnavailable) {
                failRequest("SERVICE_UNAVAILABLE", "请先安装或启用小米运动健康，再重新连接", onError, disconnect = true)
            } catch (_: Exception) {
                failRequest(
                    "XMS_FAILED",
                    "小米穿戴通信失败，请检查配对和授权后重试",
                    onError, disconnect = method == "refresh",
                )
            } finally {
                busy = false
            }
        }
    }

    private fun failRequest(
        code: String, message: String, onError: (String, String) -> Unit, disconnect: Boolean = false,
    ) {
        if (disconnect) releaseConnection()
        lastError = message
        onStateChanged(status())
        onError(code, message)
    }

    private suspend fun perform(method: String) {
        when (method) {
            "refresh" -> refresh()
            "requestPermission" -> {
                val id = requireNode()
                Wearable.getAuthApi(context)
                    .requestPermission(id, Permission.DEVICE_MANAGER, Permission.NOTIFY)
                    .awaitXiaomiTask()
                // Re-read the grant; a completed IPC is not proof of authorization.
                refreshPermission(id)
            }
            "sendTest" -> send(requireNode(), JSONObject().put("t", "ping").toString())
            "sendNotification" -> {
                val delivery = Wearable.getNotifyApi(context)
                    .sendNotify(requireNode(), "TechPie 测试通知", "小米穿戴通信测试")
                    .awaitXiaomiTask()
                checkNotNull(delivery) { "手环未返回通知状态" }
                when (delivery.code) {
                    Status.RESULT_DISCONNECTED.code -> throw DeviceDisconnectedException(CONNECTION_CLOSED)
                    Status.RESULT_PERMISSION_DENIED.code -> throw PermissionDeniedException("Notification permission denied")
                    Status.RESULT_SIGNATURE_VERIFY_FAILED.code -> throw SignatureVerifyFailedException("Signature not registered")
                }
                check(delivery.isSuccess) { "手环拒绝了通知（status " + delivery.code + "）" }
            }
        }
    }

    private suspend fun refresh() {
        val available = COMPANION_PACKAGES.any { name ->
            context.packageManager.resolveService(
                Intent(XMS_SERVICE_ACTION).setPackage(name),
                0,
            )?.serviceInfo?.let { it.enabled && it.applicationInfo.enabled } == true
        }
        if (!available) throw CompanionUnavailable()
        if (serviceSession == null) {
            val session = ServiceSession()
            serviceSession = session
            Wearable.getServiceApi(context).registerServiceConnectionListener(session)
        }
        val node = Wearable.getNodeApi(context).getConnectedNodes().awaitXiaomiTask()?.firstOrNull()
        serviceConnected = true // A successful IPC also proves the service is connected.
        val id = node?.id?.takeIf { it.isNotBlank() }
        if (id == null) {
            clearNode()
            return
        }
        if (id != nodeId) clearNode()
        nodeId = id
        nodeName = node.name?.trim()
        refreshPermission(id)
    }

    private suspend fun refreshPermission(id: String) {
        permissionGranted = Wearable.getAuthApi(context)
            .checkPermission(id, Permission.DEVICE_MANAGER).awaitXiaomiTask() == true
        if (!permissionGranted) {
            wearAppInstalled = null
            removeMessageListener()
            return
        }
        wearAppInstalled = Wearable.getNodeApi(context).isWearAppInstalled(id).awaitXiaomiTask()
        if (messageSubscription == null) {
            val subscription = MessageSubscription(id)
            // Track the listener before awaiting so cleanup also covers a pending add.
            messageSubscription = subscription
            try {
                subscription.registration = XiaomiMessageListeners.add(context, id, subscription::receive)
            } catch (error: Exception) {
                if (messageSubscription === subscription) removeMessageListener()
                throw error
            }
        }
    }

    private fun requireNode(): String = checkNotNull(nodeId) { "No wearable connected" }

    // A V1 receiver groups chunks by kind. Serialize full replies so two
    // schedule requests cannot interleave fragments in the same wrist buffer.
    private suspend fun send(
        id: String, payload: String, subscription: MessageSubscription? = messageSubscription,
    ) = sendMutex.withLock {
        currentCoroutineContext().ensureActive()
        val packets = wearablePackets(payload)
        for (packet in packets) {
            currentCoroutineContext().ensureActive()
            if (id != nodeId || subscription == null || !subscription.isCurrent()) {
                throw CancellationException(CONNECTION_CLOSED)
            }
            try {
                Wearable.getMessageApi(context).sendMessage(id, packet).awaitXiaomiTask()
            } catch (error: PermissionDeniedException) {
                permissionGranted = false
                wearAppInstalled = null
                removeMessageListener()
                onStateChanged(status())
                throw error
            } catch (error: DeviceDisconnectedException) {
                releaseConnection()
                onStateChanged(status())
                throw error
            }
        }
        currentCoroutineContext().ensureActive()
        if (subscription == null || !subscription.isCurrent()) throw CancellationException(CONNECTION_CLOSED)
    }

    private fun removeMessageListener() {
        val subscription = messageSubscription ?: return
        messageSubscription = null
        subscription.job.cancel()
        subscription.registration?.let(XiaomiMessageListeners::release)
    }

    private fun clearNode() {
        removeMessageListener()
        nodeId = null
        nodeName = null
        permissionGranted = false
        wearAppInstalled = null
        lastMessageAt = null
        lastPongAt = null
        messages.clear()
    }

    private fun releaseConnection() {
        val session = serviceSession
        serviceSession = null
        serviceConnected = false
        clearNode()
        if (session != null) {
            runCatching { Wearable.getServiceApi(context).unregisterServiceConnectionListener(session) }
        }
    }

    fun disconnect() {
        // Invalidate the subscription before cancellation unlocks a queued send.
        releaseConnection()
        scope.coroutineContext.cancelChildren()
        lastError = null
    }

    fun dispose() {
        disconnect()
        scope.cancel()
    }

    private inner class ServiceSession : OnServiceConnectionListener {
        override fun onServiceConnected() {
            scope.launch(Dispatchers.Main) {
                if (serviceSession !== this@ServiceSession) return@launch
                serviceConnected = true
                onStateChanged(status())
            }
        }

        override fun onServiceDisconnected() {
            // Let the vendor finish dispatching before unregistering its listener.
            scope.launch(Dispatchers.Main) {
                if (serviceSession !== this@ServiceSession) return@launch
                releaseConnection()
                scope.coroutineContext.cancelChildren()
                lastError = "小米运动健康已断开，请打开后重试"
                onStateChanged(status())
            }
        }
    }

    private inner class MessageSubscription(val nodeId: String) {
        val job = SupervisorJob(scope.coroutineContext[Job])
        var registration: XiaomiMessageListeners.Registration? = null
        fun isCurrent(): Boolean = messageSubscription === this &&
            this@XiaomiWearableClient.nodeId == nodeId && permissionGranted

        fun receive(id: String, bytes: ByteArray) {
            scope.launch(job) {
                if (!isCurrent() || id != nodeId) return@launch
                val payload = runCatching { JSONObject(String(bytes, Charsets.UTF_8)) }.getOrNull()
                    ?: return@launch
                val type = payload.optString("t")
                lastMessageAt = System.currentTimeMillis()
                if (type == "pong") lastPongAt = lastMessageAt
                // Retain only known protocol labels and sizes in diagnostics.
                messages.addLast("${type.takeIf { it in MESSAGE_KINDS } ?: "unknown"} (${bytes.size} bytes)")
                if (messages.size > MAX_DIAGNOSTIC_MESSAGES) messages.removeFirst()
                onStateChanged(status())

                try {
                    withTimeoutOrNull(REQUEST_TIMEOUT_MS) {
                        val response = when (type) {
                            "ping" -> JSONObject().put("t", "pong")
                            "schedule.req" -> JSONObject(requestSnapshot(
                                "scheduleRequest",
                                mapOf(
                                    "date" to payload.optString("date"),
                                    "week" to payload.optBoolean("week", false),
                                ),
                            ))
                            "assignments.req" -> JSONObject(requestSnapshot("assignmentsRequest", emptyMap()))
                            else -> return@withTimeoutOrNull
                        }
                        send(nodeId, response.toString(), this@MessageSubscription)
                    }
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    // Failure to reply to one request does not stop the listener.
                }
            }
        }
    }

    private class CompanionUnavailable : Exception()

    private companion object {
        const val CONNECTION_CLOSED = "小米穿戴连接已关闭"
        const val REQUEST_TIMEOUT_MS = 8_000L
        const val PERMISSION_TIMEOUT_MS = 120_000L
        const val MAX_DIAGNOSTIC_MESSAGES = 20
        const val XMS_SERVICE_ACTION = "com.xiaomi.wearable.XMS_WEARABLE_SERVICE"
        val COMPANION_PACKAGES = listOf("com.mi.health", "com.xiaomi.wearable")
        val METHODS = setOf("refresh", "requestPermission", "sendTest", "sendNotification")
        val MESSAGE_KINDS = setOf("ping", "pong", "schedule.req", "assignments.req")
    }
}
