package swiss.realunit.app

import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Method channel `swiss.realunit.app/seed_key` (Dart: `SeedKeyChannelAdapter`). Errors carry
 * the codes the Dart side maps onto `SeedKeyHardwareFailure`; messages never contain key
 * material.
 */
class SeedKeyChannel(private val activity: FragmentActivity) : MethodChannel.MethodCallHandler {
    companion object {
        const val NAME = "swiss.realunit.app/seed_key"
    }

    private val store = SeedKeyStore(activity.applicationContext)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "deviceWrap" -> result.success(store.deviceWrap(bytes(call)))
                "deviceUnwrap" -> result.success(store.deviceUnwrap(bytes(call)))
                "storeBiometricCopy" -> {
                    store.storeBiometricCopy(bytes(call))
                    result.success(null)
                }
                "hasBiometricCopy" -> result.success(store.hasBiometricCopy())
                "readBiometricCopy" -> readBiometricCopy(call, result)
                "deleteBiometricCopy" -> {
                    store.deleteBiometricCopy()
                    result.success(null)
                }
                "deleteAll" -> {
                    store.deleteAll()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: SeedKeyStoreException) {
            result.error(e.code, e.message, null)
        } catch (e: Exception) {
            // Not classified by the store: never reported as a lost key or a failed check.
            result.error("unavailable", e.javaClass.simpleName, null)
        }
    }

    private fun bytes(call: MethodCall): ByteArray =
        call.argument<ByteArray>("data") ?: throw SeedKeyStoreException("unavailable", "missing data")

    private fun readBiometricCopy(call: MethodCall, result: MethodChannel.Result) {
        when (BiometricManager.from(activity).canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)) {
            BiometricManager.BIOMETRIC_SUCCESS -> Unit
            BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> {
                result.error("not_enrolled", "no biometrics enrolled", null)
                return
            }
            else -> {
                result.error("unavailable", "biometrics unavailable", null)
                return
            }
        }
        val cipher = store.biometricDecryptCipher()
        var replied = false
        fun reply(block: () -> Unit) {
            if (replied) return
            replied = true
            block()
        }

        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                val authenticated = authResult.cryptoObject?.cipher
                reply {
                    if (authenticated == null) {
                        result.error("crypto", "no authenticated cipher", null)
                        return@reply
                    }
                    try {
                        result.success(store.openBiometricCopy(authenticated))
                    } catch (e: SeedKeyStoreException) {
                        result.error(e.code, e.message, null)
                    }
                }
            }

            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                reply { result.error(errorCodeFor(errorCode), errString.toString(), null) }
            }

            // A single non-matching scan; the prompt stays open for another try.
            override fun onAuthenticationFailed() = Unit
        }

        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(call.argument<String>("title") ?: "")
            .setSubtitle(call.argument<String>("reason"))
            .setNegativeButtonText(call.argument<String>("cancelLabel") ?: "Cancel")
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .setConfirmationRequired(false)
            .build()
        BiometricPrompt(activity, ContextCompat.getMainExecutor(activity), callback)
            .authenticate(info, BiometricPrompt.CryptoObject(cipher))
    }

    private fun errorCodeFor(errorCode: Int): String = when (errorCode) {
        BiometricPrompt.ERROR_USER_CANCELED,
        BiometricPrompt.ERROR_NEGATIVE_BUTTON,
        BiometricPrompt.ERROR_CANCELED,
        BiometricPrompt.ERROR_TIMEOUT -> "cancelled"
        BiometricPrompt.ERROR_LOCKOUT -> "locked_out"
        BiometricPrompt.ERROR_LOCKOUT_PERMANENT -> "locked_out_permanently"
        BiometricPrompt.ERROR_NO_BIOMETRICS -> "not_enrolled"
        else -> "unavailable"
    }
}
