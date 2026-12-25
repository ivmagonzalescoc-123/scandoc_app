package com.scandoc.scandoc

import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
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
            if (call.method == "info") result.success(deviceInfo()) else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scandoc/codes").setMethodCallHandler { call, result ->
            if (call.method == "scan") scanCode(result) else result.notImplemented()
        }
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
}
