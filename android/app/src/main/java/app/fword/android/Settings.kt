package app.fword.android

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fword.core.GuitarVoice
import java.net.URI
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * User preferences (SharedPreferences). The optional F WORD server access token is encrypted with
 * an Android Keystore key. The app never holds an AI provider API key: that key lives on the server.
 */
class AppSettings(context: Context) {
    private val prefs = context.getSharedPreferences("fword", Context.MODE_PRIVATE)
    private val tokens = TokenStore(context)

    var backendURL by mutableStateOf(prefs.getString("backendURL", "") ?: "")
        private set
    var useCloudAI by mutableStateOf(prefs.getBoolean("useCloudAI", true))
        private set
    var defaultVoice by mutableStateOf(GuitarVoice.fromRaw(prefs.getString("defaultVoice", "") ?: "") ?: GuitarVoice.CLEAN)
        private set
    /** Playback uses the sound of the song's guitar type (Overdrive Electric → overdrive, …). */
    var voiceFollowsGuitar by mutableStateOf(prefs.getBoolean("voiceFollowsGuitar", true))
        private set
    var countInBars by mutableIntStateOf(prefs.getInt("countInBars", 1))
        private set
    var metronomeVolume by mutableDoubleStateOf(prefs.getFloat("metronomeVolume", 0.6f).toDouble())
        private set
    var autoScroll by mutableStateOf(prefs.getBoolean("autoScroll", true))
        private set
    var scoreZoom by mutableDoubleStateOf(prefs.getFloat("scoreZoom", 1f).toDouble())
        private set
    var hasToken by mutableStateOf(tokens.read() != null)
        private set
    /** Plays the song's chords as a keyboard pad under the guitar. */
    var chordPad by mutableStateOf(prefs.getBoolean("chordPad", true))
        private set

    fun updateBackendURL(v: String) { backendURL = v.trim(); prefs.edit().putString("backendURL", backendURL).apply() }
    fun updateUseCloudAI(v: Boolean) { useCloudAI = v; prefs.edit().putBoolean("useCloudAI", v).apply() }
    fun updateDefaultVoice(v: GuitarVoice) { defaultVoice = v; prefs.edit().putString("defaultVoice", v.raw).apply() }
    fun updateVoiceFollowsGuitar(v: Boolean) { voiceFollowsGuitar = v; prefs.edit().putBoolean("voiceFollowsGuitar", v).apply() }
    fun updateCountInBars(v: Int) { countInBars = v; prefs.edit().putInt("countInBars", v).apply() }
    fun updateMetronomeVolume(v: Double) { metronomeVolume = v; prefs.edit().putFloat("metronomeVolume", v.toFloat()).apply() }
    fun updateAutoScroll(v: Boolean) { autoScroll = v; prefs.edit().putBoolean("autoScroll", v).apply() }
    fun updateChordPad(v: Boolean) { chordPad = v; prefs.edit().putBoolean("chordPad", v).apply() }
    fun updateScoreZoom(v: Double) { scoreZoom = v.coerceIn(0.75, 1.5); prefs.edit().putFloat("scoreZoom", scoreZoom.toFloat()).apply() }

    val accessToken: String? get() = tokens.read()
    fun saveToken(token: String) { if (token.isBlank()) tokens.delete() else tokens.save(token.trim()); hasToken = tokens.read() != null }
    fun deleteToken() { tokens.delete(); hasToken = false }

    /** A usable https URL (or http for a development server on the local network), or null. */
    val backendBaseURL: String?
        get() {
            val v = backendURL.trimEnd('/')
            if (v.isEmpty()) return null
            return try {
                val u = URI(v)
                if ((u.scheme == "https" || u.scheme == "http") && !u.host.isNullOrEmpty()) v else null
            } catch (_: Exception) { null }
        }
}

/** One secret, AES-GCM encrypted with a non-exportable Android Keystore key. */
class TokenStore(context: Context) {
    private val prefs = context.getSharedPreferences("fword_secure", Context.MODE_PRIVATE)
    private val alias = "fword_server_token"

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getEntry(alias, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
        return gen.generateKey()
    }

    fun save(value: String) {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        val data = c.doFinal(value.toByteArray(Charsets.UTF_8))
        prefs.edit().putString("iv", Base64.encodeToString(c.iv, Base64.NO_WRAP))
            .putString("data", Base64.encodeToString(data, Base64.NO_WRAP)).apply()
    }

    fun read(): String? = try {
        val iv = prefs.getString("iv", null); val data = prefs.getString("data", null)
        if (iv == null || data == null) null else {
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, Base64.decode(iv, Base64.NO_WRAP)))
            String(c.doFinal(Base64.decode(data, Base64.NO_WRAP)), Charsets.UTF_8)
        }
    } catch (_: Exception) { null }

    fun delete() { prefs.edit().clear().apply() }
}
