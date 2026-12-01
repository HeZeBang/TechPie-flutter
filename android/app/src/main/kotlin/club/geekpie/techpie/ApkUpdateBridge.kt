package club.geekpie.techpie

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageInfo
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

@Suppress("DEPRECATION")
internal class ApkUpdateBridge(private val activity: Activity) {
    var pendingHash: String? = null
    private var pendingResult: MethodChannel.Result? = null
    private val installed get() = activity.packageManager.getPackageInfo(activity.packageName, 0)
    private fun PackageInfo.code() = if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "productBuild" -> result.success(BuildConfig.PRODUCT_BUILD)
            "flavors" -> {
                try {
                    result.success(
                        selectPreferredFlavors(
                            installedCode = installed.code(),
                            productBuild = BuildConfig.PRODUCT_BUILD,
                            supportedAbis = Build.SUPPORTED_ABIS,
                        ),
                    )
                } catch (_: Exception) {
                    result.error("flavors", "无法读取设备架构信息。", null)
                }
            }
            "install" -> {
                val hash = call.argument<String>("hash")
                if (!isValidSha256Hex(hash) || pendingResult != null) {
                    result.error("install", "无法开始安装，请稍后重试。", null)
                    return
                }
                pendingHash = hash
                pendingResult = result
                if (hasAccess()) {
                    launchInstaller()
                } else {
                    try {
                        activity.startActivityForResult(
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:${activity.packageName}"),
                            ),
                            REQUEST_INSTALL_ACCESS,
                        )
                    } catch (_: ActivityNotFoundException) {
                        finish("请在系统设置中允许 TechPie 安装应用，然后重试。")
                    } catch (_: SecurityException) {
                        finish("设备策略禁止安装应用。")
                    } catch (_: Exception) {
                        finish("无法打开安装权限设置，请在系统设置中允许 TechPie 安装应用后重试。")
                    }
                }
            }
            "cancelInstall" -> {
                val previous = pendingResult
                pendingHash = null
                pendingResult = null
                previous?.error("cancelled", "已取消安装。", null)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun detachEngine() {
        pendingResult = null
    }

    private fun hasAccess() = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
        activity.packageManager.canRequestPackageInstalls()

    fun afterPermission() {
        if (pendingHash == null) return
        if (hasAccess()) launchInstaller() else finish("尚未授权安装，可在允许后重试。")
    }

    private fun launchInstaller() {
        val hash = pendingHash ?: return
        try {
            val file = File(activity.cacheDir, "app_updates/$hash.apk")
            if (!file.isFile) {
                finish("安装包已失效，请重新下载。")
                return
            }
            val info = activity.packageManager.getPackageArchiveInfo(file.path, 0)
            if (!isValidUpdateArchive(info?.packageName, info?.code(), activity.packageName, installed.code())) {
                finish("安装包与当前应用不匹配，或系统版本号未提高。")
                return
            }
            val uri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.fileProvider.com.crazecoder.openfile",
                file,
            )
            activity.startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
            )
            finish(null)
        } catch (_: ActivityNotFoundException) {
            finish("未找到系统安装器。")
        } catch (_: SecurityException) {
            finish("设备策略禁止安装此更新。")
        } catch (_: IllegalArgumentException) {
            finish("无法访问安装包文件，请重试。")
        } catch (_: Exception) {
            finish("无法打开系统安装器，请重试。")
        }
    }

    private fun finish(message: String?) {
        val result = pendingResult
        pendingHash = null
        pendingResult = null
        if (message == null) {
            result?.success(null)
        } else if (result != null) {
            result.error("install", message, null)
        } else {
            Toast.makeText(activity, message, Toast.LENGTH_LONG).show()
        }
    }

    companion object {
        const val REQUEST_INSTALL_ACCESS = 6208
        private val SHA256_HEX = Regex("^[a-f0-9]{64}$")

        fun isValidSha256Hex(value: String?): Boolean = value != null && SHA256_HEX.matches(value)

        fun selectPreferredFlavors(
            installedCode: Long,
            productBuild: Int,
            supportedAbis: Array<String>,
        ): List<String> = when (installedCode - productBuild.toLong()) {
            1000L -> listOf("arm32v7")
            2000L -> listOf("arm64v8")
            else -> supportedAbis.mapNotNull { abi ->
                when (abi) {
                    "arm64-v8a" -> "arm64v8"
                    "armeabi-v7a" -> "arm32v7"
                    else -> null
                }
            }.distinct() + "universal"
        }

        fun isValidUpdateArchive(
            archivePackage: String?,
            archiveCode: Long?,
            appPackage: String,
            installedCode: Long,
        ): Boolean = archivePackage == appPackage && archiveCode != null && archiveCode > installedCode
    }
}
