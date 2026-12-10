package club.geekpie.techpie.integrations.xiaomi

import com.xiaomi.xms.wearable.tasks.OnFailureListener
import com.xiaomi.xms.wearable.tasks.OnSuccessListener
import com.xiaomi.xms.wearable.tasks.Task
import java.util.concurrent.Executor
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class XiaomiWearableTasksTest {
    @Test
    fun missingVendorCallbackTimesOutAndLateCallbacksCannotResumeTheOldRequest() = runBlocking {
        val silent = FakeTask()
        var delivered: String? = null
        assertNull(withTimeoutOrNull(50L) {
            silent.awaitXiaomiTask().also { delivered = it }
        })
        silent.succeed("obsolete device")
        silent.fail(IllegalStateException("late failure"))
        assertNull(delivered)

        // A timed-out request must not poison a new connection attempt.
        val retry = FakeTask()
        val result = async(start = CoroutineStart.UNDISPATCHED) { retry.awaitXiaomiTask() }
        retry.succeed("current device")
        assertEquals("current device", result.await())
    }

    @Test
    fun cancellingAPageRequestIgnoresTheVendorCallback() = runBlocking {
        val pending = FakeTask()
        var delivered: String? = null
        val request = async(start = CoroutineStart.UNDISPATCHED) {
            delivered = pending.awaitXiaomiTask()
        }
        request.cancel()
        request.join()
        pending.succeed("device after page closed")
        assertNull(delivered)
    }

    @Test
    fun sdkFailuresPropagateWithoutBeingConvertedToASuccessfulConnection() = runBlocking {
        val task = FakeTask()
        val error = IllegalStateException("SDK rejected connection")
        val result = async(start = CoroutineStart.UNDISPATCHED) {
            runCatching { task.awaitXiaomiTask() }.exceptionOrNull()
        }
        task.fail(error)
        val failure = result.await()
        assertEquals(error.javaClass, failure?.javaClass)
        assertEquals(error.message, failure?.message)
    }

    private class FakeTask : Task<String>() {
        private var success: OnSuccessListener<in String>? = null
        private var failure: OnFailureListener? = null
        fun succeed(value: String) { success?.onSuccess(value) }
        fun fail(error: Exception) { failure?.onFailure(error) }
        override fun isComplete() = false
        override fun isSuccessful() = false
        override fun isCanceled() = false
        override fun getResult() = "unused"
        override fun <X : Throwable> getResult(type: Class<X>) = "unused"
        override fun getException(): Exception? = null
        override fun addOnSuccessListener(listener: OnSuccessListener<in String>): Task<String> {
            success = listener
            return this
        }
        override fun addOnSuccessListener(executor: Executor, listener: OnSuccessListener<in String>) =
            addOnSuccessListener(listener)
        override fun addOnFailureListener(listener: OnFailureListener): Task<String> {
            failure = listener
            return this
        }
        override fun addOnFailureListener(executor: Executor, listener: OnFailureListener) =
            addOnFailureListener(listener)
    }
}
