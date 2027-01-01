package club.geekpie.techpie.island

import android.content.Context
import club.geekpie.techpie.integrations.xiaomi.XiaomiFocusSequenceStore

/** Compatibility entry point; Xiaomi owns the persisted Focus sequence implementation. */
class FocusSequenceStore(context: Context) {
    private val xiaomi = XiaomiFocusSequenceStore(context)

    fun next(notifyId: Int, nowMs: Long = System.currentTimeMillis()): Long =
        xiaomi.next(notifyId, nowMs)
}
