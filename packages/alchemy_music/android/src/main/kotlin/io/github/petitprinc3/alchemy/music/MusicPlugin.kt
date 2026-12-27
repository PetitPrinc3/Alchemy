package io.github.petitprinc3.alchemy.music

import com.metrolist.innertubex.InnerTubeHttpException
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.ktor.client.HttpClient
import io.ktor.client.engine.okhttp.OkHttp
import io.ktor.client.plugins.HttpTimeout
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException

/** A plugin, and not a part of the activity: Android Auto opens the app without its screens. */
class MusicPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {
    private lateinit var channel: MethodChannel
    private lateinit var account: AccountCalls
    private lateinit var scope: CoroutineScope
    private var http: HttpClient? = null
    private var pages: MusicPages? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        channel = MethodChannel(binding.binaryMessenger, "alchemy/music")
        channel.setMethodCallHandler(this)
        account = AccountCalls(binding.applicationContext, binding.binaryMessenger, scope)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = account.attach(binding)

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        account.attach(binding)

    override fun onDetachedFromActivity() = account.attach(null)

    override fun onDetachedFromActivityForConfigChanges() = account.attach(null)

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        account.dispose()
        scope.cancel()
        pages?.close()
        http?.close()
        pages = null
        http = null
    }

    private fun ready(): MusicPages = pages ?: run {
        val client = HttpClient(OkHttp) {
            install(HttpTimeout) {
                connectTimeoutMillis = 10_000
                requestTimeoutMillis = 25_000
                socketTimeoutMillis = 15_000
            }
        }
        http = client
        MusicPages(client).also { pages = it }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "forgetVisitor") {
            pages?.forgetVisitor()
            result.success(null)
            return
        }
        val about = call.arguments<Map<String, Any?>>().orEmpty()
        scope.launch {
            // Whatever it is, Dart must hear about it: another reader is waiting there
            val answer = runCatching {
                val pages = ready()
                withContext(Dispatchers.Default) { pages.answer(call.method, about) }
            }
            answer.fold(
                onSuccess = result::success,
                onFailure = { result.error(kindOf(it), it.toString(), null) },
            )
        }
    }

    /** "network" when nothing was reached, "refused", "empty" or "changed" when YouTube is there. */
    private fun kindOf(error: Throwable): String = when {
        generateSequence(error) { it.cause }.take(8).any { it is InnerTubeHttpException } -> "refused"
        generateSequence(error) { it.cause }.take(8).any { it is IOException } -> "network"
        error is EmptyPageException -> "empty"
        else -> "changed"
    }
}
