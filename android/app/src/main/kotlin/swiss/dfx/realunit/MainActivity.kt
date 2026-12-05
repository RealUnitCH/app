package swiss.realunit.app

import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.core.content.FileProvider
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    private val installReferrerChannel = "swiss.realunit.app/install_referrer"
    private val documentsChannel = "swiss.realunit.app/documents"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, installReferrerChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "readInstallReferrer" -> readInstallReferrer(result)
                    "readInstallerPackage" -> readInstallerPackage(result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, documentsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "viewPdf" -> viewPdf(call.argument<String>("path"), result)
                    else -> result.notImplemented()
                }
            }
    }

    // Opens a PDF of the documents directory (lib/packages/io/pdf_document.dart)
    // in the viewer the user picks. The read grant travels with this one intent
    // only, so no other app can read the file, and no app can write it.
    private fun viewPdf(path: String?, result: MethodChannel.Result) {
        try {
            val documents = File(cacheDir, "documents").canonicalFile
            val file = path?.let { File(it).canonicalFile }
            if (file == null || file.parentFile != documents || !file.isFile) {
                result.error("invalid_path", "Not a document of this app", null)
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.documents", file)
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/pdf")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(intent)
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.success(false)
        } catch (e: Exception) {
            result.error("view_failed", e.message, null)
        }
    }

    private fun readInstallReferrer(result: MethodChannel.Result) {
        val client = InstallReferrerClient.newBuilder(this).build()
        val main = Handler(Looper.getMainLooper())
        var replied = false

        fun reply(value: String?) {
            if (replied) return
            replied = true
            result.success(value)
            try {
                client.endConnection()
            } catch (_: Exception) {
            }
        }

        main.postDelayed({ reply(null) }, 3000)
        try {
            client.startConnection(
                object : InstallReferrerStateListener {
                    override fun onInstallReferrerSetupFinished(responseCode: Int) {
                        if (responseCode != InstallReferrerClient.InstallReferrerResponse.OK) {
                            reply(null)
                            return
                        }
                        try {
                            reply(client.installReferrer.installReferrer)
                        } catch (_: Exception) {
                            reply(null)
                        }
                    }

                    override fun onInstallReferrerServiceDisconnected() {}
                },
            )
        } catch (_: Exception) {
            reply(null)
        }
    }

    private fun readInstallerPackage(result: MethodChannel.Result) {
        try {
            val pm = packageManager
            val name = if (android.os.Build.VERSION.SDK_INT >= 30) {
                pm.getInstallSourceInfo(packageName).installingPackageName
            } else {
                @Suppress("DEPRECATION")
                pm.getInstallerPackageName(packageName)
            }
            result.success(name)
        } catch (_: Exception) {
            result.success(null)
        }
    }
}
