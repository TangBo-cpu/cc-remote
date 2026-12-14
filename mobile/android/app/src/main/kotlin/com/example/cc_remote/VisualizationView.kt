package com.example.cc_remote

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.os.Build
import android.view.View
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream

class VisualizationViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val html = (args as? Map<*, *>)?.get("html") as? String ?: ""
        return VisualizationView(context, html)
    }
}

@SuppressLint("SetJavaScriptEnabled")
private class VisualizationView(context: Context, html: String) : PlatformView {
    private val webView = WebView(context).apply {
        setBackgroundColor(Color.TRANSPARENT)
        settings.apply {
            javaScriptEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            domStorageEnabled = false
            databaseEnabled = false
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(true)
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            mediaPlaybackRequiresUserGesture = true
            cacheMode = WebSettings.LOAD_NO_CACHE
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) safeBrowsingEnabled = true
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(this, false)
        // Serve the shell locally. WebView can route loadDataWithBaseURL through the blocked data: scheme.
        val documentUrl = "https://visualization.invalid/"
        val document = html.toByteArray()
        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val uri = request.url
                if (request.isForMainFrame && request.method == "GET" && uri.toString() == documentUrl) {
                    return WebResourceResponse("text/html", "utf-8", ByteArrayInputStream(document))
                }
                val allowedHost = uri.host in setOf(
                    "cdnjs.cloudflare.com", "cdn.jsdelivr.net", "esm.sh", "fonts.bunny.net",
                    "fonts.googleapis.com", "fonts.gstatic.com", "unpkg.com",
                ) || (uri.host == "persistent.oaistatic.com" && uri.path?.startsWith("/plugins/visualize/") == true)
                if (request.method == "GET" && uri.scheme == "https" && allowedHost &&
                    uri.userInfo == null && (uri.port == -1 || uri.port == 443) && !request.isForMainFrame) return null
                return WebResourceResponse("text/plain", "utf-8", 403, "Blocked", emptyMap(), ByteArrayInputStream(byteArrayOf()))
            }
        }
        // No native JS interface, file access, navigation, or authenticated app origin.
        loadUrl(documentUrl)
    }

    override fun getView(): View = webView

    override fun dispose() {
        webView.stopLoading()
        webView.loadUrl("about:blank")
        webView.removeAllViews()
        webView.destroy()
    }
}
