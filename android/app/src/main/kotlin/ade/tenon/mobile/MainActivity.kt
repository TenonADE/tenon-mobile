package ade.tenon.mobile

import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.os.Bundle
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateProvider : FileProvider()

class MainActivity : FlutterActivity() {
    // 普通手机（最小宽度 < 600dp）锁定竖屏，折叠屏展开和平板放开横竖屏。
    private fun syncOrientation(config: Configuration) {
        if (config.smallestScreenWidthDp <= 0) return
        val target = if (config.smallestScreenWidthDp < 600) {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        } else {
            ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
        if (requestedOrientation != target) requestedOrientation = target
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        syncOrientation(resources.configuration)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        syncOrientation(newConfig)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(ArtifactWebViewBridge())
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ade.tenon.mobile/update")
            .setMethodCallHandler { call, result ->
                if (call.method != "install") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                // 只接受私有缓存中的固定文件，安装前再核对 APK 自身的包名和版本。
                val file = File(cacheDir, "updates/Tenon-arm64.apk")
                val apk = packageManager.getPackageArchiveInfo(file.path, 0)
                val current = packageManager.getPackageInfo(packageName, 0)
                if (apk == null || apk.packageName != packageName ||
                    apk.versionName != call.argument<String>("version") ||
                    PackageInfoCompat.getLongVersionCode(apk) != call.argument<Int>("code")?.toLong() ||
                    PackageInfoCompat.getLongVersionCode(apk) <= PackageInfoCompat.getLongVersionCode(current)
                ) {
                    result.error("package", null, null)
                    return@setMethodCallHandler
                }
                // 授权、签名核对和最终安装由系统安装器完成。
                val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                try {
                    startActivity(Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    })
                    result.success(null)
                } catch (_: android.content.ActivityNotFoundException) {
                    result.error("installer", null, null)
                } catch (_: SecurityException) {
                    result.error("installer", null, null)
                }
            }
    }
}
