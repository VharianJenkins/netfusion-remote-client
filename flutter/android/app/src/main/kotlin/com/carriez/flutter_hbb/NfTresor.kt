package com.carriez.flutter_hbb

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * NetFusion Remote, Techniker-App: verschlüsselte Ablage für Token und Geräte-Schlüssel.
 * Der AES-Schlüssel liegt im Android Keystore und ist nur kurz nach dem Entsperren mit
 * PIN, Muster oder Fingerabdruck benutzbar.
 */
class NfTresor(private val activity: Activity) {
    private var entsperrung: MethodChannel.Result? = null

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "nf_entsperren" -> entsperren(result)
            "nf_tresor_lesen" -> ausfuehren(result) { lesen() }
            "nf_tresor_schreiben" -> ausfuehren(result) { schreiben(call.arguments as String); true }
            "nf_tresor_loeschen" -> ausfuehren(result) { loeschen(); true }
            else -> return false
        }
        return true
    }

    fun onResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != REQUEST) return false
        entsperrung?.success(resultCode == Activity.RESULT_OK)
        entsperrung = null
        return true
    }

    @Suppress("DEPRECATION")
    private fun entsperren(result: MethodChannel.Result) {
        val keyguard = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        // null, wenn keine Bildschirmsperre eingerichtet ist: dann bleibt die App zu
        val intent: Intent? = if (keyguard.isDeviceSecure) {
            keyguard.createConfirmDeviceCredentialIntent("NetFusion Remote", "Techniker-App entsperren")
        } else null
        if (intent == null || entsperrung != null) {
            result.success(false)
            return
        }
        entsperrung = result
        activity.startActivityForResult(intent, REQUEST)
    }

    private fun ausfuehren(result: MethodChannel.Result, aktion: () -> Any?) {
        try {
            result.success(aktion())
        } catch (e: UserNotAuthenticatedException) {
            result.error("gesperrt", "Das Handy ist nicht entsperrt.", null)
        } catch (e: KeyPermanentlyInvalidatedException) {
            // Bildschirmsperre wurde entfernt: der Inhalt ist unwiederbringlich verloren
            loeschen()
            result.error("verloren", "Die Bildschirmsperre wurde geändert. Bitte den Code neu scannen.", null)
        } catch (e: Exception) {
            result.error("tresor", "Der Tresor ist nicht verfügbar: ${e.javaClass.simpleName}", null)
        }
    }

    private val prefs get() = activity.getSharedPreferences("nf_tresor", Context.MODE_PRIVATE)
    private val keystore: KeyStore get() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    @Suppress("DEPRECATION")
    private fun neuerSchluessel(): SecretKey =
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .setUserAuthenticationRequired(true)
                    .setUserAuthenticationValidityDurationSeconds(60)
                    .build()
            )
            generateKey()
        }

    private fun lesen(): String? {
        val (iv, inhalt) = (prefs.getString(FELD, null) ?: return null).split(":")
            .map { Base64.decode(it, Base64.NO_WRAP) }
        val key = keystore.getKey(ALIAS, null) as? SecretKey ?: return null
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
        return String(cipher.doFinal(inhalt), Charsets.UTF_8)
    }

    private fun schreiben(text: String) {
        val key = keystore.getKey(ALIAS, null) as? SecretKey ?: neuerSchluessel()
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val wert = listOf(cipher.iv, cipher.doFinal(text.toByteArray(Charsets.UTF_8)))
            .joinToString(":") { Base64.encodeToString(it, Base64.NO_WRAP) }
        check(prefs.edit().putString(FELD, wert).commit())
    }

    private fun loeschen() {
        prefs.edit().clear().commit()
        keystore.deleteEntry(ALIAS)
    }

    private companion object {
        const val REQUEST = 501
        const val ALIAS = "nf_tresor"
        const val FELD = "inhalt"
        const val CIPHER = "AES/GCM/NoPadding"
    }
}
