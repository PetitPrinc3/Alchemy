package io.github.petitprinc3.alchemy.music

import java.net.URI

private val ATTRIBUTES = Regex("([A-Z0-9-]+)=(\"[^\"]*\"|[^,]*)")

/** Reads the lists (HLS) that the site of YouTube gives to Safari. */
internal object SoundLists {
    /**
     * @property isMp4 whether the parts make an MP4 file, one after the other
     * @property seconds how long the sound is, all together
     */
    class Parts(val addresses: List<String>, val isMp4: Boolean, val seconds: Double)

    fun isOfYouTube(address: String): Boolean = runCatching {
        val uri = URI(address)
        uri.scheme == "https" && uri.userInfo == null &&
            listOf(".googlevideo.com", ".youtube.com").any(uri.host.lowercase()::endsWith)
    }.getOrDefault(false)

    private fun attributes(line: String): Map<String, String> =
        ATTRIBUTES.findAll(line.substringAfter(':'))
            .associate { it.groupValues[1] to it.groupValues[2].trim('"') }

    private fun linesOf(list: String): List<String> {
        val lines = list.lines().map(String::trim).filter(String::isNotEmpty)
        if (lines.firstOrNull() != "#EXTM3U") {
            throw AccountException(AccountException.CHANGED, "not a list")
        }
        return lines
    }

    /** The address of the list of a sound, from the one of all that there is. */
    fun choose(list: String, base: String, isLow: Boolean): String {
        val lines = linesOf(list)
        val videos = lines.zipWithNext()
            .filter { it.first.startsWith("#EXT-X-STREAM-INF:") && !it.second.startsWith("#") }
            .map { attributes(it.first) to it.second }
            .sortedBy { it.first["BANDWIDTH"]?.toLongOrNull() ?: Long.MAX_VALUE }
        // What goes with each sound is only written with the videos
        val others = videos.map { it.first }.groupBy { it["AUDIO"] }
            .filterValues { same -> same.none { "mp4a" in (it["CODECS"] ?: "mp4a") } }.keys
        // YouTube numbers its sounds from the lightest: 233, then 234
        val sounds = lines.filter { it.startsWith("#EXT-X-MEDIA:") }
            .map(::attributes)
            .filter { it["TYPE"] == "AUDIO" && it["URI"] != null && it["GROUP-ID"] !in others }
            .sortedBy { it["GROUP-ID"]?.toIntOrNull() ?: 0 }
        val group = (if (isLow) sounds.firstOrNull() else sounds.lastOrNull())?.get("GROUP-ID")
        val sound = sounds.filter { it["GROUP-ID"] == group }
            .let { same -> same.firstOrNull { it["DEFAULT"] == "YES" } ?: same.firstOrNull() }
        if (sound != null) return URI(base).resolve(sound.getValue("URI")).toString()

        // With its picture: the lightest that has the sound that is wanted
        val video = videos.firstOrNull { isLow || "mp4a.40.2" in it.first["CODECS"].orEmpty() }
            ?: videos.lastOrNull()
            ?: throw AccountException(AccountException.CHANGED, "an empty list")
        return URI(base).resolve(video.second).toString()
    }

    fun parts(list: String, base: String): Parts {
        val lines = linesOf(list)
        // What is protected stays so
        if (lines.any { it.startsWith("#EXT-X-KEY:") && attributes(it)["METHOD"] != "NONE" }) {
            throw AccountException(AccountException.REFUSED, "a protected list")
        }
        if (lines.any { it.startsWith("#EXT-X-BYTERANGE:") } || "#EXT-X-ENDLIST" !in lines) {
            throw AccountException(AccountException.CHANGED, "a list of another kind")
        }
        val start = lines.firstOrNull { it.startsWith("#EXT-X-MAP:") }?.let { attributes(it)["URI"] }
        val parts = listOfNotNull(start) + lines.filterNot { it.startsWith("#") }
        return Parts(
            parts.map { URI(base).resolve(it).toString() },
            isMp4 = start != null,
            seconds = lines.filter { it.startsWith("#EXTINF:") }.sumOf {
                it.substringAfter(':').substringBefore(',').trim().toDoubleOrNull() ?: 0.0
            },
        )
    }
}
