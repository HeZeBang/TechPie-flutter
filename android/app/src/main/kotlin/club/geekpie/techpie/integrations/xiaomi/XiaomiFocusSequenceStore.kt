package club.geekpie.techpie.integrations.xiaomi

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import java.util.WeakHashMap

/** Xiaomi drops stale Focus updates unless each notification sequence increases. */
internal object FocusSequence {
    fun next(last: Long, nowMs: Long): Long = maxOf(last + 1L, nowMs)
}

/** Persists Xiaomi Focus sequence values under the existing preference namespace and keys. */
internal class XiaomiFocusSequenceStore(context: Context) {
    private val prefs by lazy {
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    fun next(notifyId: Int, nowMs: Long = System.currentTimeMillis()): Long =
        synchronized(processSequences) {
            val cache = processSequences.getOrPut(prefs) { mutableMapOf() }
            val key = "seq_$notifyId"
            val lastWritten = prefs.getLong(key, 0L)
            val seq = FocusSequence.next(maxOf(cache[notifyId] ?: 0L, lastWritten), nowMs)
            cache[notifyId] = seq
            if (seq - lastWritten >= PERSIST_STEP_MS) {
                prefs.edit { putLong(key, seq) }
            }
            seq
        }

    private companion object {
        const val PREFS_NAME = "island_focus_seq"
        const val PERSIST_STEP_MS = 30_000L

        // Activity, workers and alarms can have separate stores in the same process.
        private val processSequences = WeakHashMap<SharedPreferences, MutableMap<Int, Long>>()
    }
}
