package club.geekpie.techpie.integrations.xiaomi

import android.content.Context
import com.xiaomi.xms.wearable.Wearable
import com.xiaomi.xms.wearable.tasks.Task
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield

/** XMS 1.4 has one process-wide message listener, even across MessageApi instances. */
internal object XiaomiMessageListeners {
    private val mutex = Mutex()
    private val cleanupScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var current: Registration? = null

    internal class Registration(
        val context: Context,
        val nodeId: String,
        val listener: XiaomiMessageForwarder,
    ) {
        var added = CompletableDeferred<Result<Unit>>()
        var removed: CompletableDeferred<Result<Unit>>? = null
    }

    suspend fun add(context: Context, nodeId: String, receiver: (String, ByteArray) -> Unit): Registration =
        mutex.withLock {
            current?.let { previous ->
                check(previous.listener.detached) { "另一个小米穿戴连接正在使用消息监听" }
                remove(previous)
            }
            val registration = Registration(
                context.applicationContext, nodeId, XiaomiMessageForwarder { id, bytes -> receiver(id, bytes) },
            )
            current = registration
            try {
                registration.added = try {
                    completion(Wearable.getMessageApi(registration.context).addListener(nodeId, registration.listener))
                } catch (error: Exception) {
                    CompletableDeferred(Result.failure(error))
                }
                withTimeout(8_000L) { registration.added.await().getOrThrow() }
                // XMS updates its singleton field after completing the Task.
                yield()
                registration
            } catch (error: Exception) {
                release(registration)
                throw error
            }
        }

    fun release(registration: Registration) {
        registration.listener.detach()
        cleanupScope.launch {
            mutex.withLock {
                if (current === registration) {
                    // Bound cleanup, but retain an unresolved SDK operation. A
                    // later add must finish it rather than race a second add.
                    runCatching { remove(registration) }
                }
            }
        }
    }

    private suspend fun remove(registration: Registration) {
        withTimeout(8_000L) {
            val added = registration.added.await()
            if (added.isFailure) {
                current = null
                return@withTimeout
            }
            yield()
            val removed = registration.removed ?: completion(
                Wearable.getMessageApi(registration.context).removeListener(registration.nodeId),
            ).also { registration.removed = it }
            val result = removed.await()
            yield()
            if (result.isFailure) registration.removed = null
            result.getOrThrow()
            current = null
        }
    }

    private fun completion(task: Task<Void>): CompletableDeferred<Result<Unit>> {
        val result = CompletableDeferred<Result<Unit>>()
        task.addOnSuccessListener { result.complete(Result.success(Unit)) }
        task.addOnFailureListener { result.complete(Result.failure(it)) }
        return result
    }
}
