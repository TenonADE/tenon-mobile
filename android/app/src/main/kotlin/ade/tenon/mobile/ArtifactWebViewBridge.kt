package ade.tenon.mobile

import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import java.io.ByteArrayInputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class ArtifactWebViewBridge : FlutterPlugin {
    private lateinit var channel: MethodChannel

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "ade.tenon.mobile/artifact")
        channel.setMethodCallHandler { call, result ->
            if (call.method != "attach") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val id = call.argument<Number>("id")?.toLong()
            val openId = call.argument<String>("openId")
            val view = id?.let { WebViewFlutterAndroidExternalApi.getWebView(binding, it) }
            if (view == null || openId == null || !openId.matches(Regex("[a-f0-9]{32}"))) {
                result.error("invalid_view", null, null)
                return@setMethodCallHandler
            }
            view.settings.apply {
                allowFileAccess = false
                allowContentAccess = false
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                domStorageEnabled = false
                setSupportMultipleWindows(false)
                javaScriptCanOpenWindowsAutomatically = false
                cacheMode = WebSettings.LOAD_NO_CACHE
            }
            view.setDownloadListener { _, _, _, _, _ -> }
            val files = MethodChannel(binding.binaryMessenger, "ade.tenon.mobile/artifact/$openId")
            view.webViewClient = ArtifactClient(openId, files)
            result.success(null)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }
}

private val headers = mapOf(
    "Content-Security-Policy" to "default-src 'none'; script-src 'self' 'unsafe-inline'; " +
        "style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; " +
        "media-src 'self' data: blob:; connect-src 'self'; worker-src 'none'; form-action 'none'; base-uri 'self'",
    "Cache-Control" to "no-store",
    "X-Content-Type-Options" to "nosniff",
)

private class ArtifactClient(private val openId: String, private val channel: MethodChannel) : WebViewClient() {
    private val main = Handler(Looper.getMainLooper())
    private val prefix = "/__a/$openId/"

    private fun path(uri: Uri): String? {
        if (uri.scheme != "https" || uri.encodedAuthority != "tenon-artifact.local") return null
        val raw = uri.encodedPath ?: return null
        if (!raw.startsWith(prefix)) return null
        val parts = raw.substring(prefix.length).split('/').map { Uri.decode(it) }
        if (parts.any { it.isEmpty() || it == "." || it == ".." || '/' in it || '\\' in it || ':' in it || '\u0000' in it }) return null
        return parts.joinToString("/")
    }

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
        request.method != "GET" || path(request.url) == null

    @Deprecated("Android 6")
    override fun shouldOverrideUrlLoading(view: WebView, url: String) = path(Uri.parse(url)) == null

    private fun missing() = WebResourceResponse(
        "text/plain", "utf-8", 404, "Not Found", headers, ByteArrayInputStream(ByteArray(0))
    )

    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse =
        if (request.method == "GET") intercept(request.url) else missing()

    @Deprecated("Use WebResourceRequest")
    override fun shouldInterceptRequest(view: WebView, url: String): WebResourceResponse = intercept(Uri.parse(url))

    // 只阻塞 WebView 的请求线程。MethodChannel 必须在主线程调用，任何失败都不能回落到网络。
    private fun intercept(uri: Uri): WebResourceResponse {
        if (Looper.myLooper() == Looper.getMainLooper()) return missing()
        val path = path(uri) ?: return missing()
        val done = CountDownLatch(1)
        var file: Map<*, *>? = null
        main.post {
            channel.invokeMethod("read", mapOf("openId" to openId, "path" to path), object : MethodChannel.Result {
                override fun success(result: Any?) {
                    file = result as? Map<*, *>
                    done.countDown()
                }
                override fun error(code: String, message: String?, details: Any?) = done.countDown()
                override fun notImplemented() = done.countDown()
            })
        }
        try {
            if (!done.await(60, TimeUnit.SECONDS)) return missing()
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return missing()
        }
        val bytes = file?.get("bytes") as? ByteArray ?: return missing()
        val type = file?.get("mimeType") as? String ?: return missing()
        val mime = type.substringBefore(';').trim()
        return WebResourceResponse(mime, if (mime.startsWith("text/")) "utf-8" else null,
            200, "OK", headers, ByteArrayInputStream(bytes))
    }

    override fun onPageFinished(view: WebView, url: String?) {
        channel.invokeMethod("loaded", null)
    }

    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
        if (request.isForMainFrame) channel.invokeMethod("failed", null)
    }

    override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) {
        if (request.isForMainFrame) channel.invokeMethod("failed", null)
    }
}
