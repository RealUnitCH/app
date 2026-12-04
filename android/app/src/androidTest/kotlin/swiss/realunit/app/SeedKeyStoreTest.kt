package swiss.realunit.app

import android.security.keystore.KeyInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.security.KeyStore
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

// Runs on an emulator or device: the Android Keystore does not exist on the JVM.
@RunWith(AndroidJUnit4::class)
class SeedKeyStoreTest {
    private lateinit var store: SeedKeyStore

    @Before
    fun setUp() {
        store = SeedKeyStore(InstrumentationRegistry.getInstrumentation().targetContext)
        store.deleteAll()
    }

    @After
    fun tearDown() = store.deleteAll()

    private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    @Test
    fun deviceWrapRoundTrip() {
        val data = ByteArray(60) { it.toByte() }
        val wrapped = store.deviceWrap(data)

        assertFalse(wrapped.contentEquals(data))
        assertArrayEquals(data, store.deviceUnwrap(wrapped))
    }

    @Test
    fun deviceKeyIsNotExportableAndNeedsNoUserAuthentication() {
        store.deviceWrap(ByteArray(8))
        val key = keyStore().getKey(SeedKeyStore.DEVICE_ALIAS, null) as SecretKey

        assertNull("Keystore keys expose no key material", key.encoded)
        val info = SecretKeyFactory.getInstance(key.algorithm, "AndroidKeyStore")
            .getKeySpec(key, KeyInfo::class.java) as KeyInfo
        assertFalse(info.isUserAuthenticationRequired)
    }

    @Test
    fun tamperedDataIsRejected() {
        val wrapped = store.deviceWrap(ByteArray(32) { 7 })
        wrapped[wrapped.size - 1] = (wrapped[wrapped.size - 1].toInt() xor 1).toByte()

        expectCode("crypto") { store.deviceUnwrap(wrapped) }
    }

    @Test
    fun dataWrappedUnderADeletedDeviceKeyDoesNotOpen() {
        val wrapped = store.deviceWrap(ByteArray(32) { 3 })
        store.deleteAll()

        expectCode("key_unavailable") { store.deviceUnwrap(wrapped) }
        // A new device key does not open data of the old one either.
        store.deviceWrap(ByteArray(1))
        expectCode("crypto") { store.deviceUnwrap(wrapped) }
    }

    @Test
    fun biometricCopyNeedsAnAuthenticatedCipher() {
        try {
            store.storeBiometricCopy(ByteArray(32) { 9 })
        } catch (e: SeedKeyStoreException) {
            // An emulator without an enrolled fingerprint cannot create the key.
            assertEquals("not_enrolled", e.code)
            return
        }
        assertTrue(store.hasBiometricCopy())

        val cipher = store.biometricDecryptCipher()
        expectCode("crypto") { store.openBiometricCopy(cipher) }

        store.deleteBiometricCopy()
        assertFalse(store.hasBiometricCopy())
        expectCode("key_unavailable") { store.biometricDecryptCipher() }
    }

    @Test
    fun deleteAllRemovesBothKeys() {
        store.deviceWrap(ByteArray(1))
        store.deleteAll()

        assertFalse(keyStore().containsAlias(SeedKeyStore.DEVICE_ALIAS))
        assertFalse(keyStore().containsAlias(SeedKeyStore.BIOMETRIC_ALIAS))
        assertFalse(store.hasBiometricCopy())
    }

    private fun expectCode(code: String, block: () -> Unit) {
        try {
            block()
            fail("expected SeedKeyStoreException($code)")
        } catch (e: SeedKeyStoreException) {
            assertEquals(code, e.code)
        }
    }
}
