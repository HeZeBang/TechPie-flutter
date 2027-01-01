package club.geekpie.techpie.integrations.xiaomi

import android.content.Context
import com.xzakota.hyper.notification.focus.util.FocusUtils

/** Vendor capability/authorization reads only; the host owns API guards and caching. */
internal class XiaomiFocusCapabilities(context: Context) {
    private val appContext = context.applicationContext

    fun isIslandLikely(): Boolean =
        supportsFocusIsland(
            protocolVersion = { FocusUtils.getFocusProtocolVersion(appContext) },
            featureEnabled = FocusUtils::isSupportIsland,
        )

    fun hasIslandPermission(): Boolean =
        runCatching { FocusUtils.hasFocusPermission(appContext) }.getOrDefault(false)
}

internal fun supportsFocusIsland(protocolVersion: () -> Int, featureEnabled: () -> Boolean): Boolean =
    runCatching { protocolVersion() >= 3 }.getOrDefault(false) ||
        runCatching(featureEnabled).getOrDefault(false)
