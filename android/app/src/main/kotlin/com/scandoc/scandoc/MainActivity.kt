package com.scandoc.scandoc

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.Settings
import android.telephony.TelephonyManager
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.Locale
import java.util.TimeZone
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    /** The file that waits for the user to choose a folder. */
    private var saving: Pair<File, MethodChannel.Result>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Flutter draws the same picture as Android's start screen and goes on from
        // there, so that one must go at once instead of fading away.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { it.remove() }
        }
    }

    override fun onResume() {
        super.onResume()
        useFastestScreen()
    }

    /**
     * Many phones keep apps at 60 Hz unless they ask for more. This asks for the
     * fastest rate the screen has at its resolution, up to 120 Hz. The phone can
     * still choose a slower one, such as in battery saver.
     */
    private fun useFastestScreen() {
        val screen = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        } ?: return
        val now = screen.mode
        val best = screen.supportedModes
            // Rates are reported like 119.88 or 120.00001.
            .filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight && it.refreshRate < 121 }
            .maxByOrNull { it.refreshRate } ?: return
        val attributes = window.attributes
        if (attributes.preferredDisplayModeId == best.modeId) return
        attributes.preferredDisplayModeId = best.modeId
        window.attributes = attributes
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scandoc/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> result.success(deviceInfo())
                "country" -> result.success(country())
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scandoc/codes").setMethodCallHandler { call, result ->
            if (call.method == "scan") scanCode(result) else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scandoc/files").setMethodCallHandler { call, result ->
            if (call.method == "save") saveFile(call, result) else result.notImplemented()
        }
    }

    /**
     * Lets the user choose a folder, and copies the file there piece by piece.
     * A long PDF can be larger than the memory Android gives an app.
     */
    private fun saveFile(call: MethodCall, result: MethodChannel.Result) {
        saving?.second?.success(false)
        saving = File(call.argument<String>("path")!!) to result
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(call.argument<String>("type"))
            .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
        try {
            startActivityForResult(intent, SAVE_FILE)
        } catch (e: ActivityNotFoundException) {
            saving = null
            result.error("no_files_app", "This phone has no app to choose a folder with. Share the file instead.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != SAVE_FILE) return super.onActivityResult(requestCode, resultCode, data)
        val (file, result) = saving ?: return
        saving = null
        val target = data?.data
        if (resultCode != RESULT_OK || target == null) return result.success(false)
        thread {
            val problem = copy(file, target)
            runOnUiThread {
                if (problem == null) result.success(true) else result.error("save_failed", problem, null)
            }
        }
    }

    /** Returns what went wrong, or null. Doesn't leave half a file behind. */
    private fun copy(file: File, target: Uri): String? = try {
        // "wt" empties a file that is replaced; "w" can leave its old end.
        val output = contentResolver.openOutputStream(target, "wt") ?: throw IOException("The folder can't be opened")
        output.use { out -> file.inputStream().use { it.copyTo(out, 1 shl 16) } }
        null
    } catch (e: Exception) {
        try {
            DocumentsContract.deleteDocument(contentResolver, target)
        } catch (_: Exception) {
        }
        e.message ?: "The file could not be saved"
    }

    /**
     * Describes this phone and the installed app. Android gives every app signed
     * with another key its own ID for the phone; it survives installing again.
     */
    @SuppressLint("HardwareIds")
    private fun deviceInfo(): Map<String, String> {
        val id = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID) ?: ""
        val maker = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
        val model = if (Build.MODEL.startsWith(maker, ignoreCase = true)) Build.MODEL else "$maker ${Build.MODEL}"
        return mapOf(
            "id" to if (id.isEmpty()) "" else sha256("$packageName:$id".toByteArray()),
            "name" to "$model, Android ${Build.VERSION.RELEASE}",
            "version" to (packageManager.getPackageInfo(packageName, 0).versionName ?: ""),
            "signature" to signature(),
        )
    }

    /**
     * Where this phone is, as two letters like PH, or empty. It asks the mobile
     * network, the SIM and the time zone, so it needs no permission. The language
     * comes last: many phones here are set to English (United States).
     */
    private fun country(): String {
        val phone = getSystemService(TelephonyManager::class.java)
        val zone = try {
            android.icu.util.TimeZone.getRegion(TimeZone.getDefault().id)
        } catch (_: IllegalArgumentException) {
            null
        }
        return listOf(phone?.networkCountryIso, phone?.simCountryIso, zone, Locale.getDefault().country)
            .firstOrNull { it?.length == 2 }.orEmpty().uppercase(Locale.ROOT)
    }

    /** The certificate this copy of the app is signed with. A changed copy has another one. */
    private fun signature(): String {
        val certificates = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                .signingInfo?.apkContentsSigners
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES).signatures
        }
        return certificates?.firstOrNull()?.let { sha256(it.toByteArray()) } ?: ""
    }

    private fun sha256(bytes: ByteArray) =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    /** Google Play services shows the camera, so the app needs no camera permission. */
    private fun scanCode(result: MethodChannel.Result) {
        val options = GmsBarcodeScannerOptions.Builder().enableAutoZoom().build()
        GmsBarcodeScanning.getClient(this, options).startScan()
            .addOnSuccessListener { result.success(it.rawValue ?: "") }
            .addOnCanceledListener { result.success(null) }
            .addOnFailureListener { result.error("scan_failed", it.message, null) }
    }

    private companion object {
        const val SAVE_FILE = 0x5D0C
    }
}
