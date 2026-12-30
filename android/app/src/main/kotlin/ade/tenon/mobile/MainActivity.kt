package ade.tenon.mobile

import android.content.Intent
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateProvider : FileProvider()

class MainActivity : FlutterActivity() {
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
