package app.fword.android

import app.fword.core.AIContract
import app.fword.core.FWordJson
import app.fword.core.GenerationRequest
import app.fword.core.RawNote
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URLEncoder

/** Talks to the F WORD server (backend/, docs/BACKEND.md). The server holds the AI provider key; the app only sends an optional access token. */
class BackendClient(private val baseURL: String, private val accessToken: String?) {
    class Failure(message: String) : IOException(message)

    @Serializable private data class ServerError(val error: Body) { @Serializable data class Body(val code: String = "", val message: String = "") }
    @Serializable data class Health(val status: String, val model: String? = null, val contractVersion: Int? = null)
    /** `warnings` (e.g. vocals not removed without Demucs) and `bleedNotesRemoved` are missing from older servers. */
    @Serializable data class TranscribeResponse(
        val notes: List<RawNote>, val separation: String, val stem: String, val durationSeconds: Double, val noteEventsDetected: Int,
        val warnings: List<String> = emptyList(), val bleedNotesRemoved: Int = 0,
    )
    @Serializable data class LinkInfo(val metadata: Metadata, val metadataFound: Boolean, val suggestion: Suggestion, val model: String, val note: String) {
        @Serializable data class Metadata(val platform: String, val title: String? = null, val author: String? = null, val url: String)
        @Serializable data class Suggestion(
            val genre: String, val mood: String, val style: String, val key: Key, val scale: String, val bpm: Int,
            val timeSignature: Meter, val confidence: String, val reasoning: String,
        ) {
            @Serializable data class Key(val root: String, val mode: String)
            @Serializable data class Meter(val beats: Int, val beatUnit: Int)
        }
    }

    private fun open(path: String, method: String, timeoutMs: Int): HttpURLConnection {
        val c = URL(baseURL.trimEnd('/') + path).openConnection() as HttpURLConnection
        c.requestMethod = method
        c.connectTimeout = 15_000
        c.readTimeout = timeoutMs
        c.setRequestProperty("User-Agent", "FWord-Android/1.0")
        c.setRequestProperty("Accept", "application/json")
        if (!accessToken.isNullOrEmpty()) c.setRequestProperty("Authorization", "Bearer $accessToken")
        return c
    }

    private fun <T> exchange(c: HttpURLConnection, parse: (String) -> T): T {
        try {
            val code = c.responseCode
            val body = (if (code in 200..299) c.inputStream else c.errorStream)?.bufferedReader()?.use { it.readText() } ?: ""
            if (code !in 200..299) {
                val message = runCatching { FWordJson.decodeFromString(ServerError.serializer(), body).error.message }.getOrNull()
                    ?.takeIf { it.isNotEmpty() } ?: (c.responseMessage ?: "HTTP $code")
                throw Failure("Server error $code: $message")
            }
            return try { parse(body) } catch (e: Exception) { throw Failure("Unexpected server response: the answer did not have the expected fields (${e.message?.take(160)})") }
        } catch (e: SocketTimeoutException) {
            throw Failure("The server did not answer in time.")
        } finally { c.disconnect() }
    }

    private fun postJson(path: String, json: String, timeoutMs: Int): HttpURLConnection {
        val c = open(path, "POST", timeoutMs)
        c.doOutput = true
        c.setRequestProperty("Content-Type", "application/json")
        c.outputStream.use { it.write(json.toByteArray(Charsets.UTF_8)) }
        return c
    }

    // Composing with adaptive thinking (plus a possible repair round) can take a few minutes.
    fun generate(request: GenerationRequest): AIContract.Response {
        val body = FWordJson.encodeToString(AIContract.Request.serializer(), AIContract.Request.from(request))
        return exchange(postJson("/v1/generate", body, 300_000)) { FWordJson.decodeFromString(AIContract.Response.serializer(), it) }
    }

    fun health(): Health = exchange(open("/health", "GET", 10_000)) { FWordJson.decodeFromString(Health.serializer(), it) }

    fun linkInfo(url: String, description: String?): LinkInfo {
        val body = buildJsonObject { put("url", url); if (!description.isNullOrBlank()) put("description", description) }.toString()
        return exchange(postJson("/v1/link-info", body, 90_000)) { FWordJson.decodeFromString(LinkInfo.serializer(), it) }
    }

    /** Uploads an audio file; the server separates the melody stem and detects its notes (can take minutes). */
    fun transcribe(file: File, mimeType: String, stem: String): TranscribeResponse {
        val c = open("/v1/transcribe?stem=" + URLEncoder.encode(stem, "UTF-8"), "POST", 660_000)
        c.doOutput = true
        c.setRequestProperty("Content-Type", if (mimeType.startsWith("audio/")) mimeType else "application/octet-stream")
        c.setFixedLengthStreamingMode(file.length())
        file.inputStream().use { input -> c.outputStream.use { input.copyTo(it) } }
        return exchange(c) { FWordJson.decodeFromString(TranscribeResponse.serializer(), it) }
    }
}
