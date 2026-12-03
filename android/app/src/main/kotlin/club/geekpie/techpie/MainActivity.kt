package club.geekpie.techpie

import android.Manifest
import android.content.ClipData
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import club.geekpie.techpie.ecardbind.EcardBindVpnService
import club.geekpie.techpie.wear.WearEngineBridge
import club.geekpie.techpie.island.FocusSequenceStore
import club.geekpie.techpie.island.IslandBridge
import club.geekpie.techpie.island.IslandCapabilityProbe
import club.geekpie.techpie.island.IslandNotificationFactory
import club.geekpie.techpie.notification.ClassReminderBridge
import club.geekpie.techpie.notification.SpendingNotificationBridge
import club.geekpie.techpie.widgets.DeadlineWidgetsBridge
import club.geekpie.techpie.widgets.HomeWidgetsBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val apkUpdate by lazy { ApkUpdateBridge(this) }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString("pendingUpdateHash", apkUpdate.pendingHash)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        apkUpdate.pendingHash = savedInstanceState?.getString("pendingUpdateHash")
        super.onCreate(savedInstanceState)
        applyResponsiveOrientation(resources.configuration)
        WindowCompat.setDecorFitsSystemWindows(window, false)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applyResponsiveOrientation(newConfig)
    }

    private fun applyResponsiveOrientation(config: Configuration) {
        val displayId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display?.displayId ?: 0
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.displayId
        }
        val foldableOrExternal = displayId != 0 ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInMultiWindowMode) ||
            MiuiMultiDisplayProbe.isFlipDevice || MiuiMultiDisplayProbe.isRearDevice
        val target = if (!foldableOrExternal && config.smallestScreenWidthDp < 600) {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        } else {
            ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
        if (requestedOrientation != target) {
            requestedOrientation = target
        }
    }

    private var pendingCalendarImport: PendingCalendarImport? = null
    private var pendingVpnConsent: PendingVpnConsent? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var ecardWidgets: EcardWidgetBridge? = null
    private var deadlineWidgets: DeadlineWidgetsBridge? = null
    private var homeWidgets: HomeWidgetsBridge? = null
    private var ecardFeedback: EcardFeedback? = null
    private var screenFormFactor: ScreenFormFactorBridge? = null
    private var wearEngine: WearEngineBridge? = null
    private var islandBridge: IslandBridge? = null
    private var spendingAlerts: SpendingNotificationBridge? = null
    private var classReminders: ClassReminderBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "techpie/android_update")
            .setMethodCallHandler(apkUpdate::handle)
        ecardWidgets = EcardWidgetBridge(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.capture(intent, notifyFlutter = false)
        }
        deadlineWidgets = DeadlineWidgetsBridge(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.capture(intent, notifyFlutter = false)
        }
        homeWidgets = HomeWidgetsBridge(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.capture(intent, notifyFlutter = false)
        }
        ecardFeedback = EcardFeedback(this, flutterEngine.dartExecutor.binaryMessenger)
        screenFormFactor = ScreenFormFactorBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        wearEngine = WearEngineBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        islandBridge = IslandBridge(
            this, flutterEngine.dartExecutor.binaryMessenger,
            IslandCapabilityProbe(this), IslandNotificationFactory(this, FocusSequenceStore(this)),
        ) { requestNotificationPermission() }
        spendingAlerts = SpendingNotificationBridge(this, flutterEngine.dartExecutor.binaryMessenger, this)
        classReminders = ClassReminderBridge(this, flutterEngine.dartExecutor.binaryMessenger, this)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PLATFORM_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareFile" -> handleShareCampusFile(call, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CALENDAR_IMPORTER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "importCalendarEvents" -> handleImportCalendarEvents(call, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ECARD_BIND_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> handleStartEcardBindHijack(call, result)
                "stop" -> {
                    // The service cannot rely on onDestroy here: the VPN
                    // framework holds a binding for as long as the interface
                    // exists, so stopService() alone would leave the tunnel up.
                    EcardBindVpnService.stopTunnel()
                    stopService(Intent(this, EcardBindVpnService::class.java))
                    result.success(
                        if (EcardBindVpnService.active) "active" else "inactive",
                    )
                }
                "status" -> result.success(
                    if (EcardBindVpnService.active) "active" else "inactive",
                )
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        ecardWidgets?.capture(intent, notifyFlutter = true)
        deadlineWidgets?.capture(intent, notifyFlutter = true)
        homeWidgets?.capture(intent, notifyFlutter = true)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        apkUpdate.detachEngine()
        pendingVpnConsent?.let {
            pendingVpnConsent = null
            it.result.error("engine_detached", "The VPN consent request was dropped.", null)
        }
        ecardWidgets?.dispose()
        ecardWidgets = null
        deadlineWidgets?.dispose()
        deadlineWidgets = null
        homeWidgets?.dispose()
        homeWidgets = null
        ecardFeedback?.dispose()
        ecardFeedback = null
        screenFormFactor?.dispose()
        screenFormFactor = null
        wearEngine?.dispose()
        wearEngine = null
        islandBridge?.dispose()
        islandBridge = null
        spendingAlerts?.dispose()
        spendingAlerts = null
        classReminders?.dispose()
        classReminders = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun requestNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        val granted = ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (!granted) ActivityCompat.requestPermissions(this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_ISLAND_NOTIFICATION)
        return granted
    }

    private fun handleStartEcardBindHijack(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val host = call.argument<String>("host")?.trim()
        val ip = call.argument<String>("ip")?.trim()
        if (host.isNullOrEmpty() || ip.isNullOrEmpty()) {
            result.error("bad_args", "Missing host or ip for the DNS hijack.", null)
            return
        }
        if (pendingVpnConsent != null) {
            result.error("vpn_request_in_progress", "A VPN consent request is already pending.", null)
            return
        }

        val request = PendingVpnConsent(
            host = host,
            ip = ip,
            result = result,
        )
        val consent = VpnService.prepare(this)
        if (consent == null) {
            // Already prepared (or consented before): straight to the service.
            startEcardBindHijack(request)
            return
        }
        pendingVpnConsent = request
        @Suppress("DEPRECATION")
        startActivityForResult(consent, REQUEST_VPN_CONSENT)
    }

    @Deprecated("VpnService.prepare hands back an Intent, so consent arrives here.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == ApkUpdateBridge.REQUEST_INSTALL_ACCESS) {
            apkUpdate.afterPermission()
            return
        }
        if (requestCode != REQUEST_VPN_CONSENT) return
        val request = pendingVpnConsent ?: return
        pendingVpnConsent = null

        if (resultCode == RESULT_OK) {
            startEcardBindHijack(request)
        } else {
            request.result.success("denied")
        }
    }

    private fun startEcardBindHijack(request: PendingVpnConsent) {
        val intent = Intent(this, EcardBindVpnService::class.java)
            .putExtra(EcardBindVpnService.REQUEST_HOST_ARG, request.host)
            .putExtra(EcardBindVpnService.REQUEST_IP_ARG, request.ip)
        startService(intent)
        // The interface exists a moment after the service starts, so answer with
        // what is actually true instead of a hopeful "active".
        reportEcardBindState(request.result)
    }

    private fun reportEcardBindState(result: MethodChannel.Result, attempt: Int = 0) {
        if (EcardBindVpnService.active || attempt >= VPN_STATE_ATTEMPTS) {
            result.success(if (EcardBindVpnService.active) "active" else "inactive")
            return
        }
        mainHandler.postDelayed(
            { reportEcardBindState(result, attempt + 1) },
            VPN_STATE_INTERVAL_MS,
        )
    }

    private fun handleImportCalendarEvents(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val rawEvents = call.argument<List<Map<String, Any?>>>("events")
        val calendarName = call.argument<String>("calendarName")?.trim()

        if (rawEvents == null || calendarName.isNullOrEmpty()) {
            result.error(
                "bad_args",
                "Missing events or calendarName for calendar import.",
                null,
            )
            return
        }

        val request = PendingCalendarImport(rawEvents, calendarName, result)
        if (hasCalendarPermissions()) {
            importCalendarEvents(request)
            return
        }

        if (pendingCalendarImport != null) {
            result.error("import_in_progress", "Calendar import is already running.", null)
            return
        }

        pendingCalendarImport = request
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR),
            REQUEST_CALENDAR_PERMISSIONS,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        classReminders?.onRequestPermissionsResult(requestCode)
        if (requestCode == 48293) spendingAlerts?.refreshSchedule()
        if (requestCode == REQUEST_ISLAND_NOTIFICATION) {
            if (grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            ) {
                islandBridge?.onPermissionGranted()
            }
            return
        }

        if (requestCode != REQUEST_CALENDAR_PERMISSIONS) return

        val request = pendingCalendarImport ?: return
        pendingCalendarImport = null

        if (grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }) {
            importCalendarEvents(request)
        } else {
            request.result.error("calendar_access_denied", "未获得日历访问权限。", null)
        }
    }

    private fun hasCalendarPermissions(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_CALENDAR,
        ) == PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_CALENDAR,
            ) == PackageManager.PERMISSION_GRANTED
    }

    private fun importCalendarEvents(request: PendingCalendarImport) {
        try {
            val calendarId = resolveCalendar(request.calendarName)
            val importedCount = insertEvents(request.events, calendarId)
            request.result.success(importedCount)
        } catch (error: Exception) {
            request.result.error("import_failed", error.localizedMessage, null)
        }
    }

    private fun resolveCalendar(calendarName: String): Long {
        findWritableCalendar(calendarName)?.let { return it }

        val values = ContentValues().apply {
            put(Calendars.ACCOUNT_NAME, LOCAL_ACCOUNT_NAME)
            put(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            put(Calendars.NAME, calendarName)
            put(Calendars.CALENDAR_DISPLAY_NAME, calendarName)
            put(Calendars.CALENDAR_COLOR, CALENDAR_COLOR)
            put(Calendars.CALENDAR_ACCESS_LEVEL, Calendars.CAL_ACCESS_OWNER)
            put(Calendars.OWNER_ACCOUNT, LOCAL_ACCOUNT_NAME)
            put(Calendars.VISIBLE, 1)
            put(Calendars.SYNC_EVENTS, 1)
            put(Calendars.CALENDAR_TIME_ZONE, TIME_ZONE)
        }

        val uri = Calendars.CONTENT_URI.buildUpon()
            .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
            .appendQueryParameter(Calendars.ACCOUNT_NAME, LOCAL_ACCOUNT_NAME)
            .appendQueryParameter(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            .build()

        val createdUri = contentResolver.insert(uri, values)
            ?: throw IllegalStateException("无法创建目标日历。")
        return ContentUris.parseId(createdUri)
    }

    private fun findWritableCalendar(calendarName: String): Long? {
        val projection = arrayOf(
            Calendars._ID,
            Calendars.NAME,
            Calendars.CALENDAR_DISPLAY_NAME,
            Calendars.CALENDAR_ACCESS_LEVEL,
        )
        val selection =
            "(${Calendars.NAME}=? OR ${Calendars.CALENDAR_DISPLAY_NAME}=?) AND ${Calendars.CALENDAR_ACCESS_LEVEL}>=?"
        val selectionArgs = arrayOf(
            calendarName,
            calendarName,
            Calendars.CAL_ACCESS_CONTRIBUTOR.toString(),
        )

        contentResolver.query(
            Calendars.CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            null,
        )?.use { cursor ->
            val idIndex = cursor.getColumnIndexOrThrow(Calendars._ID)
            if (cursor.moveToFirst()) {
                return cursor.getLong(idIndex)
            }
        }

        return null
    }

    private fun insertEvents(
        events: List<Map<String, Any?>>,
        calendarId: Long,
    ): Int {
        var importedCount = 0

        for (rawEvent in events) {
            val title = rawEvent["title"] as? String ?: continue
            val startMillis = (rawEvent["startMillis"] as? Number)?.toLong() ?: continue
            val endMillis = (rawEvent["endMillis"] as? Number)?.toLong() ?: continue

            val values = ContentValues().apply {
                put(Events.CALENDAR_ID, calendarId)
                put(Events.TITLE, title)
                put(Events.DTSTART, startMillis)
                put(Events.DTEND, endMillis)
                put(Events.EVENT_TIMEZONE, TIME_ZONE)
                put(Events.EVENT_LOCATION, rawEvent["location"] as? String)

                val notes = (rawEvent["notes"] as? String)?.trim()
                if (!notes.isNullOrEmpty()) {
                    put(Events.DESCRIPTION, notes)
                }
            }

            if (contentResolver.insert(Events.CONTENT_URI, values) != null) {
                importedCount += 1
            }
        }

        return importedCount
    }

    private data class PendingCalendarImport(
        val events: List<Map<String, Any?>>,
        val calendarName: String,
        val result: MethodChannel.Result,
    )

    private data class PendingVpnConsent(
        val host: String,
        val ip: String,
        val result: MethodChannel.Result,
    )

    private fun handleShareCampusFile(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val scope = (call.argument<String>("scope") ?: "").trim()
        val filename = (call.argument<String>("filename") ?: "").trim()
        val mimeType = call.argument<String>("mimeType")?.trim()
        if (!SCOPE_REGEX.matches(scope) ||
            filename.isEmpty() ||
            filename == "." ||
            filename == ".." ||
            filename.contains('/') ||
            filename.contains('\\') ||
            filename.contains("..")
        ) {
            result.error("invalid_file", "Invalid campus file arguments.", null)
            return
        }
        try {
            val root = java.io.File(cacheDir, "campus_files/$scope").canonicalFile
            val file = java.io.File(root, filename).canonicalFile
            if (!file.path.startsWith(root.path + java.io.File.separator) || !file.isFile) {
                result.error("missing_file", "Campus file is unavailable.", null)
                return
            }
            val uri = androidx.core.content.FileProvider.getUriForFile(
                this,
                "$packageName.fileProvider.com.crazecoder.openfile",
                file,
            )
            val resolvedType = mimeType?.takeIf { it.isNotEmpty() }
                ?: contentResolver.getType(uri)
                ?: "application/octet-stream"
            val send = Intent(Intent.ACTION_SEND).apply {
                type = resolvedType
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri(filename, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, null))
            result.success(null)
        } catch (_: Exception) {
            result.error("share_failed", "Cannot share file.", null)
        }
    }

    private companion object {
        const val PLATFORM_CHANNEL = "techpie/platform"
        val SCOPE_REGEX = Regex("^[a-z0-9_-]{1,32}$")
        const val CALENDAR_IMPORTER_CHANNEL = "techpie/calendar_importer"
        const val ECARD_BIND_CHANNEL = "techpie/ecard_bind"
        const val REQUEST_ISLAND_NOTIFICATION = 48292
        const val REQUEST_CALENDAR_PERMISSIONS = 48291
        const val REQUEST_VPN_CONSENT = 0x0ECB
        const val VPN_STATE_ATTEMPTS = 15
        const val VPN_STATE_INTERVAL_MS = 100L
        const val LOCAL_ACCOUNT_NAME = "TechPie"
        const val TIME_ZONE = "Asia/Shanghai"
        const val CALENDAR_COLOR = -13660983
    }
}
