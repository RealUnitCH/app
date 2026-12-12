package swiss.realunit.app

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.spec.MGF1ParameterSpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.AEADBadTagException
import javax.crypto.BadPaddingException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource

/** A failure the Dart side maps onto `SeedKeyHardwareFailure` by [code]. */
class SeedKeyStoreException(val code: String, message: String, cause: Throwable? = null) :
    Exception(message, cause)

/**
 * The Android Keystore keys that protect the seed key.
 *
 * - Device key: AES-256-GCM in the Android Keystore, StrongBox when the device has one, no
 *   user authentication. It never leaves the secure hardware; it wraps the PIN-encrypted seed
 *   key.
 * - Biometric key: an RSA key pair whose private key needs a strong biometric check for every
 *   use and is invalidated when the enrolled biometrics change. The seed key is encrypted with
 *   the public key (no prompt) and decrypted through `BiometricPrompt` with a `CryptoObject`.
 */
class SeedKeyStore(private val context: Context) {
    companion object {
        private const val KEYSTORE = "AndroidKeyStore"
        const val DEVICE_ALIAS = "swiss.realunit.app.seedkey.device.v1"
        const val BIOMETRIC_ALIAS = "swiss.realunit.app.seedkey.biometric.v1"
        private const val PREFS = "swiss.realunit.app.seedkey"
        private const val PREF_BIOMETRIC_COPY = "biometric_copy_v1"
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128
        private const val RSA_TRANSFORMATION = "RSA/ECB/OAEPWithSHA-256AndMGF1Padding"
        private val OAEP_SPEC =
            OAEPParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA1, PSource.PSpecified.DEFAULT)

        /**
         * The failure code of a final decryption step: `crypto` only for a failed authentication
         * tag, `unavailable` for any other failure (Keystore busy, provider error, ...).
         */
        fun unwrapFailureCode(e: Exception): String =
            if (e is AEADBadTagException) "crypto" else "unavailable"
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    private fun prefs() = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    // Device key

    fun deviceWrap(plaintext: ByteArray): ByteArray = transient("device key did not wrap") {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, deviceKey(create = true))
        val iv = cipher.iv
        if (iv.size != GCM_IV_BYTES) throw SeedKeyStoreException("unavailable", "unexpected IV length")
        iv + cipher.doFinal(plaintext)
    }

    /**
     * Opens data of [deviceWrap]. Failure codes: `key_unavailable` only when the device key does
     * not exist, `crypto` only when the data fails the GCM authentication (or is too short to
     * carry a tag at all), `unavailable` for everything else.
     */
    fun deviceUnwrap(wrapped: ByteArray): ByteArray {
        if (wrapped.size < GCM_IV_BYTES + GCM_TAG_BITS / 8) {
            throw SeedKeyStoreException("crypto", "wrapped data too short for a tag")
        }
        val key = transient("device key not readable") { deviceKey(create = false) }
            ?: throw SeedKeyStoreException("key_unavailable", "device key missing")
        val cipher = transient("cipher not initialised") {
            Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(
                    Cipher.DECRYPT_MODE,
                    key,
                    GCMParameterSpec(GCM_TAG_BITS, wrapped.copyOfRange(0, GCM_IV_BYTES)),
                )
            }
        }
        try {
            return cipher.doFinal(wrapped.copyOfRange(GCM_IV_BYTES, wrapped.size))
        } catch (e: Exception) {
            throw SeedKeyStoreException(unwrapFailureCode(e), "device key did not open the data", e)
        }
    }

    /** Runs [block]; any failure that is not already classified becomes `unavailable`. */
    private inline fun <T> transient(message: String, block: () -> T): T {
        try {
            return block()
        } catch (e: SeedKeyStoreException) {
            throw e
        } catch (e: Exception) {
            throw SeedKeyStoreException("unavailable", message, e)
        }
    }

    private fun deviceKey(create: Boolean): SecretKey? {
        (keyStore().getKey(DEVICE_ALIAS, null) as? SecretKey)?.let { return it }
        if (!create) return null
        val strongBox = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)
        return try {
            generateDeviceKey(strongBox)
        } catch (e: Exception) {
            // StrongBox listed but not usable for this key: fall back to the TEE.
            if (!strongBox) throw e
            generateDeviceKey(false)
        }
    }

    private fun generateDeviceKey(strongBox: Boolean): SecretKey {
        val builder = KeyGenParameterSpec.Builder(
            DEVICE_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
        if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) builder.setIsStrongBoxBacked(true)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(builder.build())
        return generator.generateKey()
    }

    // Biometric copy

    /** Replaces the biometric copy with [seedKey] under a freshly generated key pair. */
    fun storeBiometricCopy(seedKey: ByteArray) {
        deleteBiometricCopy()
        val builder = KeyGenParameterSpec.Builder(
            BIOMETRIC_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setKeySize(2048)
            .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA1)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
        }
        val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_RSA, KEYSTORE)
        try {
            generator.initialize(builder.build())
        } catch (e: Exception) {
            // Typically: no biometrics enrolled.
            throw SeedKeyStoreException("not_enrolled", "biometric key not created", e)
        }
        val keyStorePublic = generator.generateKeyPair().public
        // Encrypting with the public key needs no authentication; an unrestricted copy avoids
        // the Keystore's purpose checks on the public half.
        val publicKey = KeyFactory.getInstance(keyStorePublic.algorithm)
            .generatePublic(X509EncodedKeySpec(keyStorePublic.encoded))
        val cipher = Cipher.getInstance(RSA_TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, publicKey, OAEP_SPEC)
        val sealed = cipher.doFinal(seedKey)
        prefs().edit().putString(PREF_BIOMETRIC_COPY, Base64.encodeToString(sealed, Base64.NO_WRAP)).commit()
    }

    fun hasBiometricCopy(): Boolean =
        prefs().contains(PREF_BIOMETRIC_COPY) && keyStore().containsAlias(BIOMETRIC_ALIAS)

    /**
     * The cipher to hand to `BiometricPrompt`. Throws `key_unavailable` when there is no copy
     * or the enrolled biometrics changed (the copy is removed then).
     */
    fun biometricDecryptCipher(): Cipher {
        if (!hasBiometricCopy()) throw SeedKeyStoreException("key_unavailable", "no biometric copy")
        val privateKey = keyStore().getKey(BIOMETRIC_ALIAS, null) as? PrivateKey
            ?: throw SeedKeyStoreException("key_unavailable", "biometric key missing")
        val cipher = Cipher.getInstance(RSA_TRANSFORMATION)
        try {
            cipher.init(Cipher.DECRYPT_MODE, privateKey, OAEP_SPEC)
        } catch (e: KeyPermanentlyInvalidatedException) {
            deleteBiometricCopy()
            throw SeedKeyStoreException("key_unavailable", "biometric enrollment changed", e)
        }
        return cipher
    }

    /** Decrypts the biometric copy with the cipher `BiometricPrompt` authenticated. */
    fun openBiometricCopy(authenticatedCipher: Cipher): ByteArray {
        val stored = prefs().getString(PREF_BIOMETRIC_COPY, null)
            ?: throw SeedKeyStoreException("key_unavailable", "no biometric copy")
        try {
            return authenticatedCipher.doFinal(Base64.decode(stored, Base64.NO_WRAP))
        } catch (e: BadPaddingException) {
            // OAEP check failed: the stored copy does not belong to this key.
            throw SeedKeyStoreException("crypto", "biometric copy did not open", e)
        } catch (e: Exception) {
            throw SeedKeyStoreException("unavailable", "biometric copy not readable now", e)
        }
    }

    fun deleteBiometricCopy() {
        prefs().edit().remove(PREF_BIOMETRIC_COPY).commit()
        val store = keyStore()
        if (store.containsAlias(BIOMETRIC_ALIAS)) store.deleteEntry(BIOMETRIC_ALIAS)
    }

    fun deleteAll() {
        deleteBiometricCopy()
        val store = keyStore()
        if (store.containsAlias(DEVICE_ALIAS)) store.deleteEntry(DEVICE_ALIAS)
    }
}
