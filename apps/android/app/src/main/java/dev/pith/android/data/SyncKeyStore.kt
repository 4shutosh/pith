package dev.pith.android.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import dev.pith.android.theme.AccentPalette
import dev.pith.android.theme.SurfaceStyle
import dev.pith.android.theme.ThemeMode
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class SyncCredentials(
    val serverUrl: String,
    val token: String,
    val graphKey: String,
    val graphId: String?
)

data class AppPreferences(
    val themeMode: ThemeMode = ThemeMode.SYSTEM,
    val surfaceStyle: SurfaceStyle = SurfaceStyle.WARM,
    val accent: AccentPalette = AccentPalette.AMBER,
    val matchWallpaper: Boolean = false
)

class SyncKeyStore(context: Context) {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    @Volatile
    var treeId: String = Trees.DEFAULT_ID

    private fun scoped(key: String, tree: String = treeId): String = Trees.scopedKey(key, tree)

    fun hasSyncCredentials(tree: String): Boolean =
        prefs.getString(scoped(KEY_SERVER_URL, tree), null) != null && prefs.getString(scoped(KEY_GRAPH_KEY_ENC, tree), null) != null

    fun clearSyncCredentials(tree: String) {
        prefs.edit().apply {
            SYNC_KEYS.forEach { remove(scoped(it, tree)) }
        }.apply()
    }

    fun loadSyncCredentials(): SyncCredentials? {
        val url = prefs.getString(scoped(KEY_SERVER_URL), null) ?: return null
        val keyEnc = prefs.getString(scoped(KEY_GRAPH_KEY_ENC), null) ?: return null
        val keyIv = prefs.getString(scoped(KEY_GRAPH_KEY_IV), null) ?: return null
        val graphKey = decrypt(keyEnc, keyIv) ?: return null
        val tokenEnc = prefs.getString(scoped(KEY_TOKEN_ENC), null)
        val tokenIv = prefs.getString(scoped(KEY_TOKEN_IV), null)
        val token = if (tokenEnc != null && tokenIv != null) decrypt(tokenEnc, tokenIv) ?: "" else ""
        val graphId = prefs.getString(scoped(KEY_GRAPH_ID), null)
        return SyncCredentials(
            serverUrl = url,
            token = token,
            graphKey = graphKey,
            graphId = graphId
        )
    }

    fun saveSyncCredentials(serverUrl: String, token: String, graphKey: String, graphId: String?, tree: String = treeId) {
        val (keyCipher, keyIv) = encrypt(graphKey.trim())
        val (tokenCipher, tokenIv) = encrypt(token.trim())
        prefs.edit()
            .putString(scoped(KEY_SERVER_URL, tree), serverUrl.trim())
            .putString(scoped(KEY_GRAPH_KEY_ENC, tree), keyCipher)
            .putString(scoped(KEY_GRAPH_KEY_IV, tree), keyIv)
            .putString(scoped(KEY_TOKEN_ENC, tree), tokenCipher)
            .putString(scoped(KEY_TOKEN_IV, tree), tokenIv)
            .putString(scoped(KEY_GRAPH_ID, tree), graphId?.trim()?.ifEmpty { null })
            .apply()
    }

    fun clearSyncCredentials() {
        prefs.edit()
            .remove(scoped(KEY_SERVER_URL))
            .remove(scoped(KEY_GRAPH_KEY_ENC))
            .remove(scoped(KEY_GRAPH_KEY_IV))
            .remove(scoped(KEY_TOKEN_ENC))
            .remove(scoped(KEY_TOKEN_IV))
            .remove(scoped(KEY_GRAPH_ID))
            .apply()
    }

    fun loadPreferences(): AppPreferences {
        val theme = prefs.getString(KEY_THEME, null)
            ?.let { runCatching { ThemeMode.valueOf(it) }.getOrNull() }
            ?: ThemeMode.SYSTEM
        val surface = prefs.getString(KEY_SURFACE, null)
            ?.let { runCatching { SurfaceStyle.valueOf(it) }.getOrNull() }
            ?: SurfaceStyle.WARM
        val accent = prefs.getString(KEY_ACCENT, null)
            ?.let { runCatching { AccentPalette.valueOf(it) }.getOrNull() }
            ?: AccentPalette.AMBER
        return AppPreferences(theme, surface, accent, prefs.getBoolean(KEY_MATCH_WALLPAPER, false))
    }

    fun savePreferences(preferences: AppPreferences) {
        prefs.edit()
            .putString(KEY_THEME, preferences.themeMode.name)
            .putString(KEY_SURFACE, preferences.surfaceStyle.name)
            .putString(KEY_ACCENT, preferences.accent.name)
            .putBoolean(KEY_MATCH_WALLPAPER, preferences.matchWallpaper)
            .apply()
    }

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = keyStore.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    private fun encrypt(plaintext: String): Pair<String, String> {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val encrypted = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(encrypted, Base64.NO_WRAP) to
            Base64.encodeToString(cipher.iv, Base64.NO_WRAP)
    }

    private fun decrypt(encoded: String, ivEncoded: String): String? = runCatching {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        val iv = Base64.decode(ivEncoded, Base64.NO_WRAP)
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
        val plain = cipher.doFinal(Base64.decode(encoded, Base64.NO_WRAP))
        String(plain, Charsets.UTF_8)
    }.getOrNull()

    private companion object {
        const val PREFS_NAME = "pith_prefs"
        const val ANDROID_KEYSTORE = "AndroidKeyStore"
        const val KEY_ALIAS = "pith_graph_key_v1"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val KEY_SERVER_URL = "sync_server_url"
        const val KEY_GRAPH_KEY_ENC = "sync_graph_key_enc"
        const val KEY_GRAPH_KEY_IV = "sync_graph_key_iv"
        const val KEY_TOKEN_ENC = "sync_token_enc"
        const val KEY_TOKEN_IV = "sync_token_iv"
        const val KEY_GRAPH_ID = "sync_graph_id"
        val SYNC_KEYS = listOf(KEY_SERVER_URL, KEY_GRAPH_KEY_ENC, KEY_GRAPH_KEY_IV, KEY_TOKEN_ENC, KEY_TOKEN_IV, KEY_GRAPH_ID)
        const val KEY_THEME = "pref_theme"
        const val KEY_SURFACE = "pref_surface"
        const val KEY_ACCENT = "pref_accent"
        const val KEY_MATCH_WALLPAPER = "pref_match_wallpaper"
    }
}
