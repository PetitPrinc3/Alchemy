package io.github.petitprinc3.alchemy.music

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.TextUtils
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.window.OnBackInvokedDispatcher
import kotlin.concurrent.thread

/**
 * The page where Google asks who the user is. The password only goes to Google: once it is over, the
 * session that YouTube Music got is kept by [AccountStore], and nothing stays in the page.
 */
class SignInActivity : Activity() {
    companion object {
        /** This phone cannot show a page */
        const val RESULT_NO_PAGE = RESULT_FIRST_USER
        const val RESULT_NOT_KEPT = RESULT_FIRST_USER + 1

        private const val TAG = "SignInActivity"
        private const val MUSIC = "https://music.youtube.com/"
        private val START: String =
            "https://accounts.google.com/ServiceLogin?continue=" + Uri.encode(MUSIC)
        private val GOOGLE = Regex("(.+\\.)?google\\.(com|[a-z]{2}|com?\\.[a-z]{2})")

        fun intent(context: Context, about: Map<String, Any?>): Intent =
            Intent(context, SignInActivity::class.java).apply {
                for (word in listOf("title", "close", "wait")) putExtra(word, about[word] as? String)
                for (color in listOf("background", "text", "secondary", "accent")) {
                    putExtra(color, (about[color] as? Number)?.toInt() ?: Color.GRAY)
                }
                putExtra("isDark", about["isDark"] != false)
            }

        /** The pages that a sign-in goes through. The address stays on the screen in any case. */
        private fun isOfGoogle(address: Uri): Boolean {
            val host = address.host?.lowercase() ?: return false
            return address.scheme == "https" &&
                (host == "youtube.com" || host.endsWith(".youtube.com") || GOOGLE.matches(host))
        }

        private fun isMusic(address: String?): Boolean = address != null &&
            Uri.parse(address).let { it.scheme == "https" && it.host == "music.youtube.com" }

        private fun has(cookie: String, name: String) = cookie.split(';')
            .any { it.trim().startsWith("$name=") && it.trim().length > name.length + 1 }
    }

    private lateinit var address: TextView
    private lateinit var progress: ProgressBar
    private lateinit var content: LinearLayout
    private var page: WebView? = null
    private var isOver = false
    private var appLinks = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        val isDark = intent.getBooleanExtra("isDark", true)
        setTheme(
            if (isDark) android.R.style.Theme_Material_NoActionBar
            else android.R.style.Theme_Material_Light_NoActionBar,
        )
        super.onCreate(savedInstanceState)
        val view = try {
            WebView(this)
        } catch (e: RuntimeException) {
            Log.w(TAG, "No page on this phone", e)
            setResult(RESULT_NO_PAGE)
            finish()
            return
        }
        page = view
        content = column(view)
        setContentView(content)
        underBars(content, isDark)
        listenToBack()
        prepare(view)
        // Signed out: whoever was there before is not who signs in now
        CookieManager.getInstance().removeAllCookies { if (!isOver) view.loadUrl(START) }
    }

    // ---- What it looks like ----

    private fun dp(value: Int) = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics,
    ).toInt()

    private fun color(name: String) = intent.getIntExtra(name, Color.GRAY)

    private fun column(view: WebView) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        setBackgroundColor(color("background"))
        addView(bar(), LinearLayout.LayoutParams(MATCH_PARENT, dp(64)))
        progress = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal).apply {
            progressTintList = android.content.res.ColorStateList.valueOf(color("accent"))
        }
        addView(progress, LinearLayout.LayoutParams(MATCH_PARENT, dp(3)))
        addView(view, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
    }

    private fun bar() = LinearLayout(this).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(
            TextView(context).apply {
                text = "\u2715"
                contentDescription = intent.getStringExtra("close")
                gravity = Gravity.CENTER
                textSize = 20f
                setTextColor(color("text"))
                isClickable = true
                isFocusable = true
                val touched = TypedValue()
                theme.resolveAttribute(
                    android.R.attr.selectableItemBackgroundBorderless, touched, true,
                )
                setBackgroundResource(touched.resourceId)
                setOnClickListener { finish() }
            },
            LinearLayout.LayoutParams(dp(56), dp(56)),
        )
        addView(
            LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                addView(line(17f, "text").apply {
                    text = intent.getStringExtra("title")
                    typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                })
                // Whose page this is, before anything is typed there
                address = line(13f, "secondary").apply { ellipsize = TextUtils.TruncateAt.START }
                addView(address)
            },
            LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f).apply { marginEnd = dp(20) },
        )
    }

    private fun line(size: Float, color: String) = TextView(this).apply {
        textSize = size
        maxLines = 1
        setTextColor(color(color))
    }

    /** Neither the bars of the system nor the keyboard hide the page. */
    @Suppress("DEPRECATION")
    private fun underBars(view: View, isDark: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            view.fitsSystemWindows = true
            return
        }
        window.setDecorFitsSystemWindows(false)
        val light = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
            WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
        window.insetsController?.setSystemBarsAppearance(if (isDark) 0 else light, light)
        view.setOnApplyWindowInsetsListener { _, insets ->
            val taken = insets.getInsets(
                WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or
                    WindowInsets.Type.ime(),
            )
            view.setPadding(taken.left, taken.top, taken.right, taken.bottom)
            WindowInsets.CONSUMED
        }
    }

    // ---- The page ----

    @SuppressLint("SetJavaScriptEnabled")
    private fun prepare(view: WebView) {
        view.settings.javaScriptEnabled = true
        view.settings.domStorageEnabled = true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // The password manager of the phone can fill it in
            view.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_YES
        }
        view.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView, value: Int) {
                progress.progress = value
                progress.visibility = if (value < 100 || isOver) View.VISIBLE else View.INVISIBLE
            }
        }
        view.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView,
                request: WebResourceRequest,
            ): Boolean {
                if (!request.isForMainFrame || isOfGoogle(request.url)) return false
                // The last page may want to open the app of YouTube Music instead, again and again
                if (request.url.scheme != "https" && appLinks++ < 2) view.loadUrl(MUSIC)
                else Log.i(TAG, "Not followed: ${request.url.scheme} ${request.url.host}")
                return true
            }

            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) = show(url)

            override fun doUpdateVisitedHistory(view: WebView, url: String?, isReload: Boolean) {
                show(url)
                look(url, isLoaded = false)
            }

            override fun onPageFinished(view: WebView, url: String?) = look(view.url, isLoaded = true)

            override fun onRenderProcessGone(
                view: WebView,
                detail: RenderProcessGoneDetail,
            ): Boolean {
                page = null
                setResult(RESULT_NO_PAGE)
                finish()
                return true
            }
        }
    }

    private fun show(url: String?) {
        if (isOver || url == null) return
        val shown = Uri.parse(url)
        address.text = if (shown.scheme == "https") "\uD83D\uDD12 ${shown.host}" else shown.host
    }

    /** Whether it is over: YouTube Music knows who the user is. */
    private fun look(url: String?, isLoaded: Boolean) {
        if (isOver || !isMusic(url)) return
        val cookie = CookieManager.getInstance().getCookie(MUSIC) ?: return
        if (!has(cookie, "SAPISID")) return
        // The last one to come. The page may do without it
        if (!isLoaded && !has(cookie, "LOGIN_INFO")) return
        isOver = true
        page?.stopLoading()
        page?.visibility = View.INVISIBLE
        progress.isIndeterminate = true
        progress.visibility = View.VISIBLE
        address.text = intent.getStringExtra("wait")
        val app = applicationContext
        thread(name = "sign-in") {
            val result = try {
                AccountStore(app).write(Session(cookie))
                RESULT_OK
            } catch (e: Exception) {
                Log.w(TAG, "Session not kept: ${e.javaClass.simpleName}")
                RESULT_NOT_KEPT
            }
            runOnUiThread {
                setResult(result)
                finish()
            }
        }
    }

    // ---- Leaving ----

    private fun listenToBack() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        onBackInvokedDispatcher.registerOnBackInvokedCallback(
            OnBackInvokedDispatcher.PRIORITY_DEFAULT,
        ) { goBack() }
    }

    @Deprecated("Android 12 and before")
    override fun onBackPressed() = goBack()

    private fun goBack() {
        val view = page
        if (!isOver && view != null && view.canGoBack()) view.goBack() else finish()
    }

    override fun onDestroy() {
        super.onDestroy()
        isOver = true
        page?.let {
            content.removeView(it)
            it.clearHistory()
            it.clearCache(true)
            it.destroy()
        }
        page = null
        // The account stays with Alchemy, and only there
        try {
            CookieManager.getInstance().apply {
                removeAllCookies(null)
                flush()
            }
            WebStorage.getInstance().deleteAllData()
        } catch (e: RuntimeException) {
            Log.w(TAG, "Nothing to erase", e)
        }
    }
}
