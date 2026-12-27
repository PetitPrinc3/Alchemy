package io.github.petitprinc3.alchemy.music

import android.content.Context
import io.ktor.client.HttpClient
import io.ktor.client.engine.okhttp.OkHttp
import io.ktor.client.plugins.HttpTimeout
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.SerializationException
import java.io.File
import java.io.IOException
import java.util.Locale

enum class AccountQuality { HIGH, LOW, AAC }

/** How far a file is: [total] is 0 as long as it is unknown. */
fun interface AccountProgress {
    fun onRead(received: Long, total: Long)
}

/**
 * What was read.
 *
 * @property isPlain false for a file that players do not read well: the sound has to be taken out of it
 * @property answer the one of YouTube, for what else it says
 */
class AccountSound internal constructor(
    @JvmField val mimeType: String,
    @JvmField val kbps: Int,
    @JvmField val isPlain: Boolean,
    @JvmField val answer: String,
)

/** The account did not help. */
class AccountException internal constructor(
    @JvmField val reason: String,
    internal val details: String,
    cause: Throwable? = null,
) : Exception("$reason: $details", cause) {
    companion object {
        /** The session is over: the user has to sign in again */
        const val SIGNED_OUT = "signedOut"

        /** YouTube still wants to know the age of the user */
        const val UNVERIFIED = "unverified"

        /** This network */
        const val BLOCKED = "blocked"

        /** This video, even with an account */
        const val REFUSED = "refused"

        /** Not understood: YouTube is not what it was */
        const val CHANGED = "changed"
    }
}

/**
 * The Google account of the user, for the tracks that YouTube only gives to adults. Everything else is
 * asked without an account, elsewhere: nothing here is called for it.
 *
 * Can be used from any process of the app. Waits for the network: not for the main thread.
 */
object GoogleAccount {
    private var http: HttpClient? = null
    private var reader: Pair<Session, AccountReader>? = null

    /** Whether the user signed in, and still wants it to be used. Quick. */
    @JvmStatic
    fun isUsed(context: Context): Boolean = AccountStore(context).isUsed

    /** Reads the whole sound of [video] into [to]. */
    @JvmStatic
    @Throws(AccountException::class, IOException::class, InterruptedException::class)
    fun read(
        context: Context,
        video: String,
        quality: AccountQuality,
        to: File,
        progress: AccountProgress,
    ): AccountSound = ask(context) { it.read(video, quality, to, progress) }

    /** Throws an [AccountException] if the account does not give [video]. */
    internal fun check(context: Context, video: String) = ask(context) { it.check(video) }

    /** Asks for the name of the account, and keeps it. */
    internal fun learnName(context: Context) {
        val store = AccountStore(context)
        val session = store.read() ?: return
        val name = runBlocking(Dispatchers.IO) { readerOf(session).name() } ?: return
        store.write(session.copy(name = name))
    }

    private fun <T> ask(context: Context, question: suspend (AccountReader) -> T): T {
        val store = AccountStore(context)
        val session = store.read()
            ?: throw AccountException(AccountException.SIGNED_OUT, "nobody is signed in")
        // It does not come back to life: no use in insisting
        if (session.problem == AccountException.SIGNED_OUT) {
            throw AccountException(AccountException.SIGNED_OUT, "the session is over")
        }
        try {
            val answer = runBlocking(Dispatchers.IO) { question(readerOf(session)) }
            store.setProblem(session, null)
            return answer
        } catch (e: AccountException) {
            if (e.reason == AccountException.SIGNED_OUT || e.reason == AccountException.UNVERIFIED) {
                store.setProblem(session, e.reason)
            }
            throw e
        } catch (e: IOException) {
            throw e
        } catch (e: InterruptedException) {
            throw e
        } catch (e: SerializationException) {
            throw AccountException(AccountException.CHANGED, "an unknown answer", e)
        } catch (e: RuntimeException) {
            throw AccountException(AccountException.CHANGED, e.toString(), e)
        }
    }

    /** One for as long as the session is the same: understanding the player of YouTube takes a while. */
    @Synchronized
    private fun readerOf(session: Session): AccountReader {
        reader?.let { (known, reader) -> if (known.cookie == session.cookie) return reader }
        val client = http ?: HttpClient(OkHttp) {
            install(HttpTimeout) {
                connectTimeoutMillis = 10_000
                requestTimeoutMillis = 60_000
                socketTimeoutMillis = 20_000
            }
        }.also { http = it }
        val country = Locale.getDefault().country.takeIf { it.length == 2 } ?: "US"
        return AccountReader(client, session.cookie, country).also { reader = session to it }
    }
}
