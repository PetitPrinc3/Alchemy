package io.github.petitprinc3.alchemy.music

import com.metrolist.innertubex.InnerTube
import com.metrolist.innertubex.models.YouTubeClient
import com.metrolist.innertubex.models.YouTubeLocale
import com.metrolist.innertubex.pages.AlbumItem
import com.metrolist.innertubex.pages.ArtistItem
import com.metrolist.innertubex.pages.ArtistRef
import com.metrolist.innertubex.pages.BrowseLink
import com.metrolist.innertubex.pages.BrowsePage
import com.metrolist.innertubex.pages.EpisodeItem
import com.metrolist.innertubex.pages.ItemsPage
import com.metrolist.innertubex.pages.PageContinuation
import com.metrolist.innertubex.pages.PlaylistItem
import com.metrolist.innertubex.pages.PodcastItem
import com.metrolist.innertubex.pages.SearchFilter
import com.metrolist.innertubex.pages.Section
import com.metrolist.innertubex.pages.SongItem
import com.metrolist.innertubex.pages.YTItem
import com.metrolist.innertubex.pages.albumPage
import com.metrolist.innertubex.pages.artistPage
import com.metrolist.innertubex.pages.browsePage
import com.metrolist.innertubex.pages.moreEpisodes
import com.metrolist.innertubex.pages.moreItems
import com.metrolist.innertubex.pages.moreQueue
import com.metrolist.innertubex.pages.moreSections
import com.metrolist.innertubex.pages.playlistPage
import com.metrolist.innertubex.pages.podcastPage
import com.metrolist.innertubex.pages.searchPage
import com.metrolist.innertubex.pages.watchQueue
import io.ktor.client.HttpClient
import io.ktor.client.statement.bodyAsText
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Three hours, in nanoseconds. */
private const val VISIT = 3L * 60 * 60 * 1_000_000_000

/** The page exists, without what it should hold: YouTube changed, or it is gone. */
internal class EmptyPageException(message: String) : Exception(message)

/**
 * Asks InnerTubeX for the pages of YouTube Music, and hands them over as plain maps and lists.
 *
 * All that depends on the shape of these pages is in InnerTubeX. Here, only names are given to what it
 * finds, so that a new version of it is all it takes when YouTube changes.
 */
internal class MusicPages(private val http: HttpClient) {
    /** One session for each language: some pages are always asked in English. */
    private val sessions = LinkedHashMap<YouTubeLocale, InnerTube>()

    private var visitorSince = System.nanoTime()

    /** YouTube recognizes a visitor by a number that it gives: the next page is asked as somebody new. */
    fun forgetVisitor() {
        synchronized(sessions) {
            sessions.values.forEach { it.visitorData = null }
            visitorSince = System.nanoTime()
        }
    }

    private fun session(language: String, country: String): InnerTube {
        val locale = YouTubeLocale(gl = country, hl = language)
        // Android can keep the app open for days
        if (System.nanoTime() - visitorSince > VISIT) forgetVisitor()
        return synchronized(sessions) {
            sessions.getOrPut(locale) { InnerTube(http).also { it.locale = locale } }
        }
    }

    fun close() {
        synchronized(sessions) {
            sessions.values.forEach { it.close() }
            sessions.clear()
        }
    }

    suspend fun answer(page: String, about: Map<String, Any?>): Any {
        fun text(name: String) = about[name] as? String
        fun needed(name: String) = requireNotNull(text(name)) { "$page: no $name" }
        fun number(name: String, default: Int) = (about[name] as? Number)?.toInt() ?: default

        val music = session(needed("language"), needed("country"))
        return when (page) {
            "search" -> music.find(needed("query"), text("filter"))
            "suggestions" -> music.suggestions(needed("query"))
            "album" -> music.album(needed("id"))
            "artist" -> music.artist(needed("id"))
            "playlist" -> music.playlist(needed("id"), number("limit", 100))
            "podcast" -> music.podcast(needed("id"), number("limit", 100))
            "episode" -> music.episode(needed("id"))
            "sections" -> music.sections(
                needed("id"), text("params"), number("pages", 1), about["whole"] == true)
            "chips" -> music.browsePage(needed("id")).chips.mapNotNull(::itemOf)
            "queue" -> music.queue(text("track"), text("playlist"), number("limit", 50))
            else -> throw IllegalArgumentException("Unknown page: $page")
        }
    }

    // ---- Search ----

    private suspend fun InnerTube.find(query: String, filter: String?): List<Any> {
        val only = when (filter) {
            null -> null
            "songs" -> SearchFilter.SONGS
            "videos" -> SearchFilter.VIDEOS
            "albums" -> SearchFilter.ALBUMS
            "artists" -> SearchFilter.ARTISTS
            "playlists" -> SearchFilter.COMMUNITY_PLAYLISTS
            "podcasts" -> SearchFilter.PODCASTS
            "episodes" -> SearchFilter.EPISODES
            else -> throw IllegalArgumentException("Unknown filter: $filter")
        }
        return searchPage(query, only).items.mapNotNull(::itemOf)
    }

    private suspend fun InnerTube.suggestions(query: String): List<String> {
        val answer = getSearchSuggestions(YouTubeClient.WEB_REMIX, query).bodyAsText()
        val found = LinkedHashSet<String>()
        fun walk(element: JsonElement?) {
            when (element) {
                is JsonArray -> element.forEach(::walk)
                is JsonObject -> {
                    val endpoint = element["searchEndpoint"] as? JsonObject
                    (endpoint?.get("query") as? JsonPrimitive)?.takeIf { it.isString }
                        ?.let { found += it.content }
                    element.values.forEach(::walk)
                }
                else -> Unit
            }
        }
        walk((Json.parseToJsonElement(answer) as? JsonObject)?.get("contents"))
        return found.toList()
    }

    // ---- Pages ----

    private suspend fun InnerTube.album(id: String): Map<String, Any?> {
        val page = albumPage(id) ?: throw EmptyPageException("album $id")
        val songs = everything(ItemsPage(page.songs, page.songsContinuation), MOST_TRACKS) { next ->
            val more = moreItems(next)
            ItemsPage(more.items.filterIsInstance<SongItem>(), more.continuation)
        }
        return itemOf(page.album).orEmpty() + mapOf(
            "description" to page.description,
            "songs" to songs.items.map { song ->
                // Rows of an album leave the artist out, and "155M plays" gets their place
                val isKnown = song.artists.any { it.id != null || it.name.firstOrNull()?.isDigit() == false }
                itemOf(if (isKnown) song else song.copy(artists = page.album.artists))
            },
        )
    }

    private suspend fun InnerTube.artist(id: String): Map<String, Any?> {
        val page = artistPage(id) ?: throw EmptyPageException("artist $id")
        return itemOf(page.artist).orEmpty() + mapOf(
            "description" to page.description,
            "fans" to page.subscriberCountText,
            "sections" to page.sections.map(::sectionOf),
        )
    }

    private suspend fun InnerTube.playlist(id: String, limit: Int): Map<String, Any?> {
        val page = playlistPage(id) ?: throw EmptyPageException("playlist $id")
        val rows = everything(page.items, limit) { moreItems(it) }
        return itemOf(page.playlist).orEmpty() + mapOf(
            "description" to page.description,
            "count" to page.countText,
            "isWhole" to (rows.continuation == null),
            "songs" to rows.items.filterIsInstance<SongItem>().map(::itemOf),
        )
    }

    private suspend fun InnerTube.podcast(id: String, limit: Int): Map<String, Any?> {
        val page = podcastPage(id) ?: throw EmptyPageException("podcast $id")
        val rows = everything(page.episodes, limit) { moreEpisodes(it) }
        return itemOf(page.podcast).orEmpty() + mapOf(
            "description" to page.description,
            "isWhole" to (rows.continuation == null),
            "episodes" to rows.items.map(::itemOf),
        )
    }

    /** What is said about an episode. The lists only have the first words of it. */
    private suspend fun InnerTube.episode(video: String): Map<String, Any?> = mapOf(
        "id" to video,
        "description" to descriptionIn(
            browse(YouTubeClient.WEB_REMIX, browseId = "MPED$video").bodyAsText()),
    )

    /** A page made of rows: home, new releases, a mood, the albums of an artist... */
    private suspend fun InnerTube.sections(
        id: String,
        params: String?,
        pages: Int,
        whole: Boolean,
    ): List<Map<String, Any?>> {
        var page: BrowsePage = browsePage(id, params)
        val sections = page.sections.toMutableList()
        for (i in 1 until pages) {
            page = moreSections(page.continuation ?: break)
            if (page.sections.isEmpty()) break
            sections += page.sections
        }
        return sections.map { section ->
            sectionOf(
                if (!whole) section
                else section.copy(items = everything(
                    ItemsPage(section.items, section.continuation), MOST_TRACKS) { moreItems(it) }.items)
            )
        }
    }

    // ---- Radio ----

    /** What to play around a track, itself first, or a mix that has no page. */
    private suspend fun InnerTube.queue(track: String?, playlist: String?, limit: Int): List<Any> {
        val list = playlist ?: track?.let { "RDAMVM$it" }
        // "Radio" rather than the queue of the album
        val first = watchQueue(videoId = track, playlistId = list, params = "wAEB")
        return everything(first.items, limit) { moreQueue(it, list) }.items.mapNotNull(::itemOf)
    }

    // ---- What is handed over ----

    private fun sectionOf(section: Section): Map<String, Any?> = mapOf(
        "title" to section.title,
        "items" to section.items.mapNotNull(::itemOf),
        "more" to section.more?.let { mapOf("id" to it.id, "params" to it.params) },
    )

    private fun itemOf(item: YTItem): Map<String, Any?>? {
        val common = mapOf("id" to item.id, "title" to item.title, "image" to item.thumbnail)
        return common + when (item) {
            is SongItem -> mapOf(
                "type" to "song",
                "artists" to artistsOf(item.artists),
                "album" to item.album?.let { mapOf("id" to it.id, "title" to it.name) },
                "seconds" to item.durationSeconds,
                "explicit" to item.explicit,
            )
            is AlbumItem -> mapOf(
                "type" to "album",
                "artists" to artistsOf(item.artists),
                "year" to item.year,
                "explicit" to item.explicit,
            )
            is ArtistItem -> mapOf("type" to "artist", "subtitle" to item.subtitle)
            is PlaylistItem -> mapOf(
                "type" to "playlist",
                "id" to item.playlistId,
                "author" to item.author?.name,
                "subtitle" to item.subtitle,
            )
            is BrowseLink -> mapOf("type" to "link", "params" to item.params, "color" to item.color)
            is PodcastItem -> mapOf("type" to "podcast", "author" to item.author?.name)
            is EpisodeItem -> mapOf(
                "type" to "episode",
                "author" to item.author?.name,
                "podcast" to item.podcastId,
                "seconds" to item.durationSeconds,
                "length" to item.durationText,
                "subtitle" to item.subtitle,
                "description" to item.description,
            )
        }
    }

    private fun artistsOf(artists: List<ArtistRef>): List<Map<String, Any?>> =
        artists.map { mapOf("id" to it.id, "title" to it.name) }

    internal companion object {
        /** The text of a page about one thing, or null. InnerTubeX does not read this one. */
        fun descriptionIn(page: String): String? {
            fun find(element: JsonElement?): JsonObject? = when (element) {
                is JsonArray -> element.firstNotNullOfOrNull(::find)
                is JsonObject -> element["musicDescriptionShelfRenderer"] as? JsonObject
                    ?: element.values.firstNotNullOfOrNull(::find)
                else -> null
            }
            val shelf = find(Json.parseToJsonElement(page))
            // In pieces: its links and its times are apart
            val pieces = (shelf?.get("description") as? JsonObject)?.get("runs") as? JsonArray
            return pieces
                ?.joinToString("") { ((it as? JsonObject)?.get("text") as? JsonPrimitive)?.content.orEmpty() }
                ?.takeIf { it.isNotBlank() }
        }

        const val MOST_TRACKS = 5000

        /** The rest of a list, until there are [limit] of them or no more. */
        suspend fun <T : YTItem> everything(
            first: ItemsPage<T>,
            limit: Int,
            next: suspend (PageContinuation) -> ItemsPage<T>,
        ): ItemsPage<T> {
            val items = first.items.toMutableList()
            val known = items.mapTo(HashSet()) { it.id }
            var continuation = first.continuation
            while (continuation != null && items.size < limit) {
                val page = next(continuation)
                val fresh = page.items.filter { known.add(it.id) }
                items += fresh
                // The same page again would never end
                continuation = if (fresh.isEmpty()) null else page.continuation
            }
            return ItemsPage(items, continuation)
        }
    }
}
