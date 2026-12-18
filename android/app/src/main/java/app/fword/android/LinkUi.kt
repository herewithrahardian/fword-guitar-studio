package app.fword.android

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fword.core.GenerationRequest
import app.fword.core.LinkMetadata
import app.fword.core.LinkSource
import app.fword.core.LinkStyleMatcher
import app.fword.core.LinkStyleSuggestion
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException

/**
 * Reads a link's public title and author straight from the platform's oEmbed endpoint, on the
 * phone (no F WORD server needed). Only that small JSON reply is fetched: never the audio or video.
 */
object LinkLookup {
    data class Outcome(val source: LinkSource, val metadata: LinkMetadata?, val noDetails: String?)

    /** Blocking; call off the main thread. */
    fun lookUp(source: LinkSource): Outcome {
        val endpoint = source.oembedURL ?: return Outcome(source, null, source.noDetailsReason(false))
        return try {
            val c = URL(endpoint).openConnection() as HttpURLConnection
            c.connectTimeout = 8000
            c.readTimeout = 8000
            c.instanceFollowRedirects = true
            c.setRequestProperty("Accept", "application/json")
            c.setRequestProperty("User-Agent", "FWord/1.0 (oEmbed)")
            try {
                if (c.responseCode != 200) return Outcome(source, null, source.noDetailsReason(false))
                val body = c.inputStream.use { s ->
                    val out = java.io.ByteArrayOutputStream()
                    val buf = ByteArray(8192)
                    while (out.size() <= 256 * 1024) {
                        val n = s.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                    }
                    out.toString("UTF-8")
                }
                val meta = LinkMetadata.parseOEmbed(body, source)
                Outcome(source, meta, if (meta == null) source.noDetailsReason(false) else null)
            } finally {
                c.disconnect()
            }
        } catch (_: UnknownHostException) {
            Outcome(source, null, source.noDetailsReason(true))
        } catch (_: SocketTimeoutException) {
            Outcome(source, null, source.noDetailsReason(true))
        } catch (_: Exception) {
            Outcome(source, null, source.noDetailsReason(false))
        }
    }
}

private class LocalLinkResult(val lookup: LinkLookup.Outcome?, val suggestion: LinkStyleSuggestion)

/**
 * Paste a link and get settings for a NEW melody with a similar feel. Works without a server: the
 * phone reads the link's public title and author and F WORD's keyword and artist rules (not AI)
 * turn them, and the description, into settings with the reason for each. With an F WORD server
 * the user can ask Claude instead. The audio is never downloaded.
 */
@Composable
internal fun LinkPanel(vm: AppViewModel, onApply: (GenerationRequest, String) -> Unit) {
    val scope = rememberCoroutineScope()
    var url by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var local by remember { mutableStateOf<LocalLinkResult?>(null) }
    var cloud by remember { mutableStateOf<BackendClient.LinkInfo?>(null) }
    val request = vm.lastRequest
    val client = vm.backendClient

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        SectionHeader("Link")
        Card {
            OutlinedTextField(url, { url = it }, Modifier.fillMaxWidth().testTag("linkField"), placeholder = { Text("https://youtu.be/…") }, singleLine = true)
            OutlinedTextField(description, { description = it.take(300) }, Modifier.fillMaxWidth().testTag("linkDescription"),
                placeholder = { Text("Optional: describe it (e.g. slow sad acoustic, lagu galau)") })
            PrimaryButton(if (busy == "phone") "Reading the link…" else "Suggest settings", Modifier.testTag("suggestFromLink"),
                enabled = busy == null && (url.isNotBlank() || description.isNotBlank()), icon = Icons.Filled.AutoAwesome) {
                error = null; local = null; cloud = null
                val link = url.trim()
                val words = description.trim()
                if (link.isEmpty()) {
                    local = LocalLinkResult(null, LinkStyleMatcher.suggest(null, words))
                    return@PrimaryButton
                }
                when (val id = LinkSource.identify(link)) {
                    is LinkSource.Result.Err -> error = id.failure.message
                    is LinkSource.Result.Ok -> {
                        busy = "phone"
                        scope.launch {
                            val outcome = withContext(Dispatchers.IO) { LinkLookup.lookUp(id.source) }
                            local = LocalLinkResult(outcome, LinkStyleMatcher.suggest(outcome.metadata, words))
                            busy = null
                        }
                    }
                }
            }
            if (client != null) {
                Pill(if (busy == "ai") "Asking the AI…" else "Ask the AI instead (F WORD server)", Modifier.testTag("askAIFromLink"),
                    enabled = busy == null && url.isNotBlank()) {
                    busy = "ai"; error = null; local = null; cloud = null
                    scope.launch {
                        try {
                            cloud = withContext(Dispatchers.IO) { client.linkInfo(url.trim(), description.trim().ifEmpty { null }) }
                        } catch (e: Exception) {
                            error = describeError(e)
                        }
                        busy = null
                    }
                }
            }
            error?.let { Box(Modifier.testTag("linkError")) { Notice(it, icon = Icons.Filled.Warning) } }
        }
        Footnote(
            "Supported: YouTube, TikTok, Spotify, SoundCloud, Vimeo and Instagram. The phone reads only the link's public title and author — " +
                "the audio is not downloaded or analysed. F WORD's built-in keyword and artist list (not AI) turns them and your description " +
                "into settings, and shows why. " + (if (client != null) "Ask the AI uses the F WORD server instead. " else "") +
                "The melody you then generate is new, not a copy.",
        )

        local?.let { res ->
            val s = res.suggestion
            val after = s.appliedTo(request)
            SectionHeader("Suggestion (on this phone)")
            Card {
                res.lookup?.let { l ->
                    Column(Modifier.testTag("linkTitle")) {
                        Text(l.metadata?.title ?: "No title", fontWeight = FontWeight.Bold)
                        SmallLabel(listOfNotNull(l.metadata?.author, l.source.platform).joinToString(" · "))
                    }
                    l.noDetails?.let { why ->
                        Box(Modifier.testTag("linkNoDetails")) {
                            Notice(why + if (description.isBlank()) " Describe the music in a few words above." else " Using your description.",
                                FColors.textSecondary, Icons.Filled.Info)
                        }
                    }
                }
                if (s.isEmpty) {
                    Text(
                        "Nothing in the title, author or your description says what style this is. Add a few words above (for example “slow sad blues” " +
                            "or “lagu galau akustik”) and try again, or set the parameters yourself.",
                        Modifier.testTag("linkNothingMatched"), color = FColors.text, fontSize = 14.sp,
                    )
                } else {
                    Column(Modifier.testTag("linkReasons").semantics { contentDescription = s.reasons.joinToString("\n") }) {
                        SmallLabel("Why")
                        s.reasons.forEach { Text("• $it", color = FColors.text, fontSize = 14.sp) }
                    }
                    after.influence?.let { KeyValueRow("Phrasing", "${it.displayName} · ${it.inspiredBy}", true) }
                    KeyValueRow("Genre", after.genre.displayName, after.genre != request.genre)
                    KeyValueRow("Mood", after.mood.displayName, after.mood != request.mood)
                    KeyValueRow("Melody style", after.style.displayName, after.style != request.style)
                    KeyValueRow("Key", after.key.displayName, after.key != request.key)
                    KeyValueRow("Scale", after.scale.displayName, after.scale != request.scale)
                    KeyValueRow("Tempo", "${after.tempo} BPM · ${after.timeSignature.displayName}",
                        after.tempo != request.tempo || after.timeSignature != request.timeSignature)
                    KeyValueRow("Guitar", after.guitarType.displayName, after.guitarType != request.guitarType)
                    KeyValueRow("Confidence", s.confidence.raw.replaceFirstChar { it.uppercase() }, true)
                }
                SmallLabel(LinkStyleMatcher.NOTE)
                PrimaryButton("Use these settings", Modifier.testTag("useLinkSettings"), enabled = !s.isEmpty) {
                    onApply(after, inspirationLabel(res.lookup?.metadata, res.lookup?.source?.platform))
                }
            }
        }

        cloud?.let { i ->
            val s = i.suggestion
            SectionHeader("Suggestion (AI)")
            Card {
                Text(listOfNotNull(i.metadata.title, i.metadata.author?.let { "by $it" }).joinToString(" ").ifEmpty { i.metadata.platform }, fontWeight = FontWeight.Bold)
                if (!i.metadataFound) SmallLabel("No public metadata was found; the suggestion uses your description only.")
                Text("${s.genre} · ${s.mood} · ${s.style}", color = FColors.text)
                Text("${s.key.root} ${s.key.mode} · ${s.scale} · ${s.bpm} BPM · ${s.timeSignature.beats}/${s.timeSignature.beatUnit}", color = FColors.textSecondary)
                SmallLabel("Confidence: ${s.confidence}. ${s.reasoning}")
                SmallLabel(i.note)
                PrimaryButton("Use these settings", Modifier.testTag("useAILinkSettings")) {
                    val meta = LinkMetadata(i.metadata.platform, i.metadata.title, i.metadata.author, i.metadata.url)
                    onApply(s.applyTo(request), inspirationLabel(meta, i.metadata.platform))
                }
            }
        }
        Spacer(Modifier.height(24.dp))
    }
}

@Composable
private fun KeyValueRow(title: String, value: String, changed: Boolean) {
    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
        Text(title, Modifier.weight(1f), color = FColors.textSecondary, fontSize = 14.sp)
        Text(if (changed) value else "$value (unchanged)", color = if (changed) FColors.text else FColors.textSecondary, fontSize = 14.sp)
    }
}

/** "“Title” by Author on YouTube", or "your description" when there was no link. */
private fun inspirationLabel(meta: LinkMetadata?, platform: String?): String {
    if (platform == null) return "your description"
    val title = meta?.title ?: return "a $platform link"
    return listOfNotNull("“$title”", meta.author?.let { "by $it" }, "on $platform").joinToString(" ")
}
