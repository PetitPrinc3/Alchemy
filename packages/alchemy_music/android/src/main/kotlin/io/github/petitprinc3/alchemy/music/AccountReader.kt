package io.github.petitprinc3.alchemy.music

import com.metrolist.innertubex.InnerTube
import com.metrolist.innertubex.InnerTubeHttpException
import com.metrolist.innertubex.cipher.PlayerConfigRepository
import com.metrolist.innertubex.cipher.RemotePlayerConfigStore
import com.metrolist.innertubex.cipher.YouTubeCipherService
import com.metrolist.innertubex.extraction.PlayerConfig
import com.metrolist.innertubex.extraction.YtConfigParserImpl
import com.metrolist.innertubex.extraction.appendClientPlaybackNonce
import com.metrolist.innertubex.extraction.generateClientPlaybackNonce
import com.metrolist.innertubex.models.YouTubeClient
import com.metrolist.innertubex.models.YouTubeLocale
import com.metrolist.innertubex.models.response.AccountMenuResponse
import com.metrolist.innertubex.models.response.PlayerResponse
import com.metrolist.innertubex.models.response.PlayerResponse.StreamingData.Format
import com.metrolist.innertubex.sabr.ExperimentalSabrApi
import com.metrolist.innertubex.sabr.SabrAudioStream
import com.metrolist.innertubex.sabr.SabrProtocolException
import com.metrolist.innertubex.sabr.toSabrBootstrap
import io.ktor.client.HttpClient
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.statement.bodyAsBytes
import io.ktor.client.statement.bodyAsText
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.Url
import io.ktor.http.isSuccess
import io.ktor.serialization.kotlinx.json.json
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.asFlow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.map
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.File
import java.io.IOException

private const val PATIENCE = 500L
private const val ATTEMPTS = 3

/** Before each time that the list for Safari is asked for, in milliseconds */
private val WAITS = longArrayOf(0, 1_000, 2_000, 3_000, 4_000)
private const val TURN_OF_MUSIC = 2
private const val NO_LIST = "no list for Safari"

/** Parts of a list that are read at the same time */
private const val AHEAD = 4

/** Of a sound: lists round the length of their parts */
private const val ENOUGH = 0.97

/** Under this, music suffers too much: only when there is nothing else */
private const val DECENT = 60_000

private val JSON = Json { ignoreUnknownKeys = true }
private val CHALLENGE = Regex("[?&]n=")
private val CHALLENGE_IN_PATH = Regex("/n/([^/]+)")
private val ABOUT_AGE = Regex("\\b(age|inappropriate|mature)\\b|age-", RegexOption.IGNORE_CASE)
private val ABOUT_ROBOTS = Regex("not a bot|unusual traffic", RegexOption.IGNORE_CASE)

/**
 * Reads the sound of a video with the Google account of the user, for those that YouTube only gives to
 * adults. YouTube itself checks the age: nothing here gets around it.
 *
 * It asks what the site asks, and no more: when YouTube wants a proof that this is its own page, there
 * is none, and the track does not play.
 *
 * Only YouTube gets the cookies of the account: neither its media servers, nor anybody else.
 */
internal class AccountReader(private val http: HttpClient, cookie: String, country: String) {
    /** InnerTubeX leaves the requests of an account to the client that it is given */
    private val tube = InnerTube(http.config { install(ContentNegotiation) { json(JSON) } }).apply {
        // In English: the reasons of a refusal are read from its words
        locale = YouTubeLocale(gl = country, hl = "en")
        replaceSession(
            cookie = cookie,
            visitorData = null,
            dataSyncId = null,
            authUser = "0",
            useLoginForBrowse = false,
        )
    }
    private val changes = RemotePlayerConfigStore(http, PlayerChanges())
    private val player = YouTubeCipherService(http, changes)
    private val site = YtConfigParserImpl(http, tube, changes, cipherService = player)

    /** YouTube Music asked for a proof that this is its own page: no use in asking for each track */
    @Volatile
    private var wantsProof = false

    private class Answer(val text: String, val data: PlayerResponse)

    /** The name of the account, or null if YouTube no longer knows this session. */
    suspend fun name(): String? {
        val text = tube.accountMenu(YouTubeClient.WEB_REMIX).also {
            if (!it.status.isSuccess() && it.status != HttpStatusCode.Unauthorized) {
                throw IOException("HTTP ${it.status.value} for the account")
            }
        }.bodyAsText()
        val actions = runCatching { JSON.decodeFromString<AccountMenuResponse>(text).actions }
            .getOrDefault(emptyList())
        return actions.firstNotNullOfOrNull {
            it.openPopupAction?.popup?.multiPageMenuRenderer?.header?.activeAccountHeaderRenderer
        }?.toAccountInfo()?.name
    }

    /** Throws an [AccountException] if the account does not give this video. */
    suspend fun check(video: String) {
        ask(YouTubeClient.WEB_REMIX_SABR, video, site.fetchConfig(video, useLoginCookies = true))
    }

    /**
     * Reads the whole sound of [video] into [to].
     *
     * First from the list for Safari: YouTube forgets it now and then, and gives it to the same question a
     * few seconds later. What YouTube Music reads comes next: it plays without any proof for some accounts.
     */
    suspend fun read(
        video: String,
        quality: AccountQuality,
        to: File,
        progress: AccountProgress,
    ): AccountSound {
        val failures = mutableListOf<AccountException>()
        var config = site.fetchConfig(video, useLoginCookies = true)
        for ((turn, wait) in WAITS.withIndex()) {
            delay(wait)
            // As someone who loads the page again
            if (turn > 1) config = site.fetchConfig(video, useLoginCookies = true)
            try {
                return fromSite(video, config, quality, to, progress)
            } catch (e: AccountException) {
                if (e.reason != AccountException.CHANGED) throw e
                failures += e
            }
            // A list comes back. What is in it hardly changes: once more, in case the address was wrong
            val isHopeless = failures.count { it.details != NO_LIST } > 1
            if (!wantsProof && (isHopeless || turn == TURN_OF_MUSIC)) {
                try {
                    return fromMusic(video, config, quality, to, progress)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: AccountException) {
                    if (e.reason != AccountException.CHANGED) throw e
                    failures += e
                } catch (e: Exception) {
                    if (e is SabrProtocolException && "attestation" in e.message.orEmpty()) {
                        wantsProof = true
                    }
                    failures += changed("YouTube Music: ${e.message}", e)
                }
            }
            if (isHopeless) break
        }
        throw changed(
            failures.groupingBy { it.details }.eachCount()
                .map { (words, count) -> if (count > 1) "$words (x$count)" else words }
                .joinToString("; "),
            failures.last(),
        )
    }

    // ---- What YouTube answers ----

    private suspend fun ask(client: YouTubeClient, video: String, config: PlayerConfig): Answer {
        val text = try {
            tube.player(
                client,
                video,
                signatureTimestamp = config.signatureTimestamp,
                requestVisitorData = config.visitorData,
            ).bodyAsText()
        } catch (e: InnerTubeHttpException) {
            throw AccountException(
                if (e.status == HttpStatusCode.Unauthorized) AccountException.SIGNED_OUT
                else AccountException.CHANGED,
                "${client.friendlyName ?: client.clientName}: ${e.message}",
                e,
            )
        }
        val json = JSON.parseToJsonElement(text) as? JsonObject
            ?: throw changed("not an answer of the player")
        refusal(json)?.let { throw it }
        return Answer(text, JSON.decodeFromString(PlayerResponse.serializer(), text))
    }

    private fun refusal(answer: JsonObject): AccountException? {
        val status = answer.at("playabilityStatus", "status").text
        if (status == "OK") return null
        val words = listOfNotNull(
            status,
            answer.at("playabilityStatus", "reason").text,
            answer.at("playabilityStatus", "messages", "0").text,
        ).joinToString(": ")
        val reason = when {
            isSignedOut(answer) -> AccountException.SIGNED_OUT
            ABOUT_ROBOTS.containsMatchIn(words) -> AccountException.BLOCKED
            status.orEmpty().startsWith("AGE_") || status == "CONTENT_CHECK_REQUIRED" ||
                answer.at("playabilityStatus", "desktopLegacyAgeGateReason") != null ||
                ABOUT_AGE.containsMatchIn(words) -> AccountException.UNVERIFIED
            else -> AccountException.REFUSED
        }
        return AccountException(reason, words)
    }

    /** Only when YouTube says so: it answers without an account rather than refusing a dead session. */
    private fun isSignedOut(answer: JsonObject): Boolean {
        val context = answer.at("responseContext")
        if (context.at("mainAppWebResponseContext", "loggedOut").text == "true") return true
        return (context.at("serviceTrackingParams") as? JsonArray).orEmpty().any { service ->
            (service.at("params") as? JsonArray).orEmpty().any {
                it.at("key").text == "logged_in" && it.at("value").text == "0"
            }
        }
    }

    /** The parameter "n" of an address, as the player of YouTube would send it back. */
    private suspend fun solve(config: PlayerConfig, address: String): String =
        player.processNParameter(config.playerUrl, address)
            ?: throw changed("the player of YouTube was not understood")

    // ---- As YouTube Music reads it ----

    @OptIn(ExperimentalSabrApi::class)
    private suspend fun fromMusic(
        video: String,
        config: PlayerConfig,
        quality: AccountQuality,
        to: File,
        progress: AccountProgress,
    ): AccountSound {
        val client = YouTubeClient.WEB_REMIX_SABR
        val answer = ask(client, video, config)
        val format = choose(answer.data.streamingData?.adaptiveFormats.orEmpty(), quality)
            ?: throw changed("no sound for YouTube Music")
        val address = answer.data.streamingData?.serverAbrStreamingUrl
            ?: throw changed("no address for YouTube Music")
        val start = try {
            answer.data.toSabrBootstrap(client, format)
        } catch (e: IllegalArgumentException) {
            throw changed("incomplete answer for YouTube Music", e)
        } catch (e: IllegalStateException) {
            throw changed("incomplete answer for YouTube Music", e)
        }
        val solved =
            if (CHALLENGE.containsMatchIn(address)) solve(config, address) else address
        val stream = SabrAudioStream(
            http,
            start.copy(
                serverAbrStreamingUrl =
                    appendClientPlaybackNonce(solved, generateClientPlaybackNonce()),
            ),
        )
        var received = 0L
        to.outputStream().use { out ->
            stream.bytes().collect {
                out.write(it)
                received += it.size
                progress.onRead(received, format.contentLength ?: 0)
            }
        }
        if (received == 0L) throw changed("nothing came for YouTube Music")
        return AccountSound(
            format.mimeType.substringBefore(';').trim(),
            format.rate / 1000,
            isPlain = true,
            answer = answer.text,
        )
    }

    private val Format.rate: Int get() = averageBitrate?.takeIf { it > 0 } ?: bitrate

    private fun choose(formats: List<Format>, quality: AccountQuality): Format? {
        val sounds = formats.filter {
            it.isAudio && it.mimeType.startsWith("audio/") && !it.isDrc &&
                (it.lastModified?.toLongOrNull() ?: 0) > 0
        }
        // Some videos also come dubbed
        val originals = sounds.filter { it.audioTrack?.audioIsDefault != false }.ifEmpty { sounds }
        val aac = originals.filter { it.mimeType.startsWith("audio/mp4") }
        return when (quality) {
            AccountQuality.HIGH -> originals.maxByOrNull { it.rate }
            AccountQuality.AAC -> aac.maxByOrNull { it.rate } ?: originals.maxByOrNull { it.rate }
            AccountQuality.LOW -> originals.filter { it.rate >= DECENT }.minByOrNull { it.rate }
                ?: originals.maxByOrNull { it.rate }
        }
    }

    // ---- As the site of YouTube reads it in Safari ----

    private suspend fun fromSite(
        video: String,
        config: PlayerConfig,
        quality: AccountQuality,
        to: File,
        progress: AccountProgress,
    ): AccountSound {
        val client = YouTubeClient.WEB_SAFARI
        val answer = ask(client, video, config)
        var address = answer.data.streamingData?.hlsManifestUrl
            ?: throw changed(NO_LIST)
        CHALLENGE_IN_PATH.find(Url(address).encodedPath)?.groupValues?.get(1)?.let {
            // The player only knows how to do it for the address of a file
            val solved = solve(config, "https://a.googlevideo.com/videoplayback?n=$it")
            address = address.replace("/n/$it", "/n/" + Url(solved).parameters["n"])
        }
        val list = SoundLists.choose(text(client, address), address, isLow = quality == AccountQuality.LOW)
        val parts = SoundLists.parts(text(client, list), list)
        val frames = File(to.path + ".frames")
        try {
            val aac = frames.outputStream().buffered().use { out ->
                AacParts(out).also { aac ->
                    val add = if (parts.isMp4) out::write else aac::add
                    download(client, parts, progress, add)
                }
            }
            val kbps = (frames.length() * 8 / maxOf(parts.seconds, 1.0) / 1000).toInt()
            if (parts.isMp4) {
                if (!frames.renameTo(to)) throw IOException("Cannot write $to")
                return AccountSound("audio/mp4", kbps, isPlain = false, answer = answer.text)
            }
            // A song without its end is worse than none
            val kind = aac.kind
            if (kind == null || aac.seconds < parts.seconds * ENOUGH - 1) {
                throw changed(
                    "${aac.seconds.toInt()} s of ${parts.seconds.toInt()} in ${parts.addresses.size}" +
                        " parts for Safari, ${aac.oddity}",
                )
            }
            M4aFile.write(frames, kind, aac.sizes, to)
            return AccountSound("audio/mp4", kbps, isPlain = true, answer = answer.text)
        } finally {
            frames.delete()
        }
    }

    private suspend fun download(
        client: YouTubeClient,
        parts: SoundLists.Parts,
        progress: AccountProgress,
        add: (ByteArray) -> Unit,
    ) = coroutineScope {
        var read = 0
        var received = 0L
        parts.addresses.asFlow()
            .map { async { bytes(client, it) } }
            .buffer(AHEAD)
            .collect { waiting ->
                val part = waiting.await()
                add(part)
                read++
                received += part.size
                progress.onRead(received, received * parts.addresses.size / read)
            }
    }

    private suspend fun text(client: YouTubeClient, address: String) =
        bytes(client, address).decodeToString()

    private suspend fun bytes(client: YouTubeClient, address: String): ByteArray {
        if (!SoundLists.isOfYouTube(address)) throw changed("an address that is not of YouTube")
        var attempt = 1
        while (true) {
            val error = try {
                val response = http.get(address) { header(HttpHeaders.UserAgent, client.userAgent) }
                val data = response.bodyAsBytes()
                when {
                    // Empty the last time as well: the sound says whether something is missing
                    response.status.isSuccess() && (data.isNotEmpty() || attempt == ATTEMPTS) ->
                        return data
                    // Only another address can help
                    response.status == HttpStatusCode.Forbidden ->
                        changed("HTTP 403 for Safari")
                    else -> IOException("HTTP ${response.status.value} for Safari")
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: IOException) {
                e
            }
            if (attempt == ATTEMPTS) throw error
            delay(PATIENCE * attempt++)
        }
    }
}

/**
 * What changes in the player of YouTube, as the authors of InnerTubeX publish it on GitHub. Without it,
 * a new player is only understood once it looks like the former ones.
 */
private class PlayerChanges : PlayerConfigRepository {
    override val enabled = true
    override val defaultSourceUrl =
        "https://raw.githubusercontent.com/MetrolistGroup/faraday/main/player_configs.json"
    override val sourceUrl = defaultSourceUrl
    override var cachedJson = ""
    override var cachedAtMs = 0L
    override var cachedSourceUrl = ""
    override var cachedEtag = ""
}

private fun changed(message: String, cause: Throwable? = null) =
    AccountException(AccountException.CHANGED, message, cause)

private fun JsonElement?.at(vararg path: String): JsonElement? =
    path.fold(this) { element, key ->
        when (element) {
            is JsonObject -> element[key]
            is JsonArray -> key.toIntOrNull()?.let(element::getOrNull)
            else -> null
        }
    }

private val JsonElement?.text: String? get() = (this as? JsonPrimitive)?.content
