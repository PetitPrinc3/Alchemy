package io.github.petitprinc3.alchemy.music

import android.app.Activity
import android.content.Context
import android.content.Intent
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException

/** What the settings ask about the Google account. */
internal class AccountCalls(
    private val context: Context,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
) : MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private companion object {
        const val REQUEST = 0x600613
    }

    private val channel = MethodChannel(messenger, "alchemy/account")
    private val store = AccountStore(context)
    private var activity: ActivityPluginBinding? = null
    private var waiting: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() = channel.setMethodCallHandler(null)

    fun attach(binding: ActivityPluginBinding?) {
        activity?.removeActivityResultListener(this)
        activity = binding
        binding?.addActivityResultListener(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "state" -> answer(result) { state() }
            "use" -> answer(result) {
                store.setUsed(call.arguments == true)
                state()
            }
            "signIn" -> signIn(call.arguments<Map<String, Any?>>().orEmpty(), result)
            "signOut" -> answer(result) {
                store.delete()
                state()
            }
            "check" -> answer(result) {
                try {
                    GoogleAccount.check(context, call.arguments as String)
                    null
                } catch (e: AccountException) {
                    e.reason
                } catch (e: IOException) {
                    "network"
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun answer(result: MethodChannel.Result, block: () -> Any?) {
        scope.launch {
            runCatching { withContext(Dispatchers.IO) { block() } }.fold(
                onSuccess = result::success,
                onFailure = { result.error("ACCOUNT", it.javaClass.simpleName, null) },
            )
        }
    }

    private fun state(): Map<String, Any?> {
        val session = store.read()
        return mapOf(
            "isSignedIn" to (session != null),
            "name" to session?.name,
            "problem" to session?.problem,
        )
    }

    private fun signIn(about: Map<String, Any?>, result: MethodChannel.Result) {
        val from = activity?.activity ?: return result.error("ACCOUNT", "no screen", null)
        waiting?.success("cancelled")
        waiting = result
        from.startActivityForResult(SignInActivity.intent(from, about), REQUEST)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val result = waiting ?: return true
        waiting = null
        if (resultCode != Activity.RESULT_OK) {
            result.success(
                when (resultCode) {
                    SignInActivity.RESULT_NO_PAGE -> "noPage"
                    SignInActivity.RESULT_NOT_KEPT -> "notKept"
                    else -> "cancelled"
                },
            )
            return true
        }
        answer(result) {
            // Without its name, the account works as well
            runCatching { GoogleAccount.learnName(context) }
            null
        }
        return true
    }
}
