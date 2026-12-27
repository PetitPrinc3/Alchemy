package io.github.petitprinc3.alchemy.music

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Log
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** @property problem why it no longer helps, or null. See [AccountException] */
internal data class Session(val cookie: String, val name: String? = null, val problem: String? = null) {
    override fun toString() = "Session" // Never in a log
}

/**
 * Keeps the session of the Google account on this phone: encrypted, with a key that Android does not
 * give to anybody, and out of any backup.
 *
 * A file, for all the processes of the app to agree: downloads have their own.
 */
internal class AccountStore(context: Context) {
    private val file = File(context.noBackupFilesDir, "google")
    private val use = File(context.noBackupFilesDir, "google.used")

    val isUsed: Boolean get() = file.exists() && use.exists()

    /** Whether the user chose it, for what YouTube refuses. The session stays in any case. */
    fun setUsed(value: Boolean) {
        if (value) use.createNewFile() else use.delete()
    }

    fun read(): Session? {
        val data = try {
            file.readBytes()
        } catch (e: IOException) {
            return null
        }
        return try {
            val cipher = Cipher.getInstance(KIND)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, data, 0, IV))
            val json = Json.parseToJsonElement(
                cipher.doFinal(data, IV, data.size - IV).decodeToString(),
            ) as JsonObject
            fun text(name: String) = (json[name] as? JsonPrimitive)?.contentOrNull
            Session(text("cookie")!!, text("name"), text("problem"))
        } catch (e: Exception) {
            // The key is gone: signing in again makes another one. Or Android is busy
            Log.w("AccountStore", "Session not read: ${e.javaClass.simpleName}")
            null
        }
    }

    @Throws(GeneralSecurityException::class, IOException::class)
    fun write(session: Session) {
        val json = JsonObject(
            mapOf("cookie" to session.cookie, "name" to session.name, "problem" to session.problem)
                .mapValues { JsonPrimitive(it.value) },
        )
        val cipher = Cipher.getInstance(KIND)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val data = cipher.iv + cipher.doFinal(json.toString().encodeToByteArray())
        // Whole or not at all: another process may be reading
        val part = File(file.path + "." + android.os.Process.myPid())
        part.writeBytes(data)
        if (!part.renameTo(file)) throw IOException("Cannot write $file")
    }

    /** Only for the [session] that was used: the user may have changed it in the meantime. */
    fun setProblem(session: Session, problem: String?) {
        if (session.problem == problem) return
        val now = read() ?: return
        if (now.cookie != session.cookie) return
        try {
            write(now.copy(problem = problem))
        } catch (e: Exception) {
            Log.w("AccountStore", "Not written: ${e.javaClass.simpleName}")
        }
    }

    fun delete() {
        file.delete()
        use.delete()
        try {
            KeyStore.getInstance(STORE).apply { load(null) }.deleteEntry(KEY)
        } catch (e: Exception) {
            Log.w("AccountStore", "Key not deleted: ${e.javaClass.simpleName}")
        }
    }

    private fun key(): SecretKey {
        val keys = KeyStore.getInstance(STORE).apply { load(null) }
        (keys.getKey(KEY, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run {
            init(
                KeyGenParameterSpec.Builder(
                    KEY,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            generateKey()
        }
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val KEY = "alchemy.google"
        const val KIND = "AES/GCM/NoPadding"
        const val IV = 12
        const val TAG_BITS = 128
    }
}
