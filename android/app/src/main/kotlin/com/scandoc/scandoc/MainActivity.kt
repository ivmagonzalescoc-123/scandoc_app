package com.scandoc.scandoc

import android.Manifest
import android.annotation.SuppressLint
import android.app.DownloadManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import android.telephony.TelephonyManager
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.FloatBuffer
import java.security.MessageDigest
import java.util.Locale
import java.util.TimeZone
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    /** The file that waits for the user to choose a folder. */
    private var saving: Pair<File, MethodChannel.Result>? = null

    /** The scanner that waits until someone allows the camera, with its request code. */
    private var scanning: Pair<Intent, Int>? = null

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
                "settings" -> result.success(openSettings())
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scandoc/codes").setMethodCallHandler { call, result ->
            if (call.method == "scan") scanCode(result) else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scandoc/files").setMethodCallHandler { call, result ->
            when (call.method) {
                "save" -> saveFile(call, result)
                "download" -> download(call, result)
                "showDownloads" -> showDownloads(result)
                "print" -> printFile(call, result)
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scandoc/model").setMethodCallHandler { call, result ->
            if (call.method == "run") runModel(call, result) else result.notImplemented()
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
        inBackground(result) { copy(file, target) { DocumentsContract.deleteDocument(contentResolver, target) } }
    }

    /**
     * On phones without Google's scanner, the document scanner opens the camera app
     * of the phone. Android refuses that until someone allows ScanDoc to use the
     * camera, so this asks first. All other phones never get this question.
     */
    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) {
        val asks = intent.component?.className?.startsWith(SCANNER_WITHOUT_GOOGLE) == true &&
            checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED
        if (!asks) return super.startActivityForResult(intent, requestCode, options)
        scanning = intent to requestCode
        requestPermissions(arrayOf(Manifest.permission.CAMERA), ASK_CAMERA)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode != ASK_CAMERA) return super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val (intent, code) = scanning ?: return
        scanning = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            super.startActivityForResult(intent, code, null)
        } else {
            // The scanner still waits for an answer. scanner.dart knows this one.
            super.onActivityResult(code, RESULT_OK, Intent().putExtra("error", "camera_denied"))
        }
    }

    /** Opens the page about ScanDoc in the phone's own settings, to allow the camera. */
    private fun openSettings(): Boolean = try {
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        true
    } catch (_: ActivityNotFoundException) {
        false
    }

    /** Runs [work] while the screen goes on, and tells the app how it ended. */
    private fun inBackground(result: MethodChannel.Result, work: () -> Unit) {
        thread {
            val problem = try {
                work()
                null
            } catch (e: Exception) {
                e.message ?: "The file could not be saved"
            }
            runOnUiThread {
                if (problem == null) result.success(true) else result.error("save_failed", problem, null)
            }
        }
    }

    /**
     * Lets a model look at numbers made from a photo, and gives back what it found.
     * It is closed again right after: it needs about 150 MB while it works.
     */
    private fun runModel(call: MethodCall, result: MethodChannel.Result) {
        val asset = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(call.argument<String>("model")!!)
        val input = FloatBuffer.wrap(call.argument<FloatArray>("input")!!)
        val shape = call.argument<LongArray>("shape")!!
        thread {
            var found: FloatArray? = null
            val problem = try {
                val environment = OrtEnvironment.getEnvironment()
                OrtSession.SessionOptions().use { options ->
                    options.setIntraOpNumThreads(Runtime.getRuntime().availableProcessors().coerceIn(1, 4))
                    // Slower by a little, but it gives memory back at once.
                    options.setCPUArenaAllocator(false)
                    environment.createSession(assets.open(asset).use { it.readBytes() }, options).use { session ->
                        OnnxTensor.createTensor(environment, input, shape).use { tensor ->
                            session.run(mapOf(session.inputNames.first() to tensor)).use { answer ->
                                val numbers = (answer.get(0) as OnnxTensor).floatBuffer
                                found = FloatArray(numbers.remaining()).also { numbers.get(it) }
                            }
                        }
                    }
                }
                null
            } catch (_: OutOfMemoryError) {
                "The phone has too little free memory. Close other apps and try again."
            } catch (e: Throwable) {
                // Also when the library can't be loaded, which is not an Exception.
                e.message ?: "The photo could not be read"
            }
            runOnUiThread {
                if (problem == null) result.success(found) else result.error("model_failed", problem, null)
            }
        }
    }

    /** Doesn't leave half a file behind: [discard] deletes it. */
    private fun copy(file: File, target: Uri, discard: () -> Unit) {
        try {
            // "wt" empties a file that is replaced; "w" can leave its old end.
            val output = contentResolver.openOutputStream(target, "wt") ?: throw IOException("The folder can't be opened")
            output.use { out -> file.inputStream().use { it.copyTo(out, 1 shl 16) } }
        } catch (e: Exception) {
            try {
                discard()
            } catch (_: Exception) {
            }
            throw e
        }
    }

    /**
     * Saves a file in Downloads > ScanDoc without asking where. A new file never
     * replaces another one: it gets a number behind its name.
     */
    private fun download(call: MethodCall, result: MethodChannel.Result) {
        val file = File(call.argument<String>("path")!!)
        val name = call.argument<String>("name")!!
        val type = call.argument<String>("type")!!
        inBackground(result) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val target = newDownload(name, type)
                copy(file, target) { contentResolver.delete(target, null, null) }
            } else {
                // The app has asked for the storage permission by now.
                @Suppress("DEPRECATION")
                val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                val folder = File(downloads, FOLDER)
                if (!folder.isDirectory && !folder.mkdirs()) throw IOException("The Downloads folder can't be opened")
                val target = generateSequence(1) { it + 1 }.map { File(folder, numbered(name, it)) }.first { !it.exists() }
                copy(file, Uri.fromFile(target)) { target.delete() }
                MediaScannerConnection.scanFile(this, arrayOf(target.path), arrayOf(type), null)
            }
        }
    }

    /** Android numbers files with the same name itself, but gives up after 32. */
    private fun newDownload(name: String, type: String): Uri {
        var number = 1
        while (true) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, numbered(name, number))
                put(MediaStore.MediaColumns.MIME_TYPE, type)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER")
            }
            try {
                return contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: throw IOException("The Downloads folder can't be opened")
            } catch (e: IllegalStateException) {
                if (e.message?.contains("unique file") != true) throw e
                number++
            }
        }
    }

    private fun numbered(name: String, number: Int): String {
        if (number == 1) return name
        val file = File(name)
        return "${file.nameWithoutExtension} ($number).${file.extension}"
    }

    /**
     * Opens that folder in the phone's own file manager. If it can't, the list of
     * downloads, which on some phones only has those of the browser.
     */
    private fun showDownloads(result: MethodChannel.Result) {
        val folder = DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents",
            "primary:${Environment.DIRECTORY_DOWNLOADS}/$FOLDER",
        )
        val ways = listOf(
            Intent(Intent.ACTION_VIEW).setDataAndType(folder, DocumentsContract.Document.MIME_TYPE_DIR),
            Intent(DownloadManager.ACTION_VIEW_DOWNLOADS),
        )
        result.success(
            ways.any {
                try {
                    startActivity(it)
                    true
                } catch (_: RuntimeException) {
                    false
                }
            },
        )
    }

    /**
     * Opens Android's print window for a PDF, which can be larger than the memory
     * Android gives an app. The file is deleted when that window is closed.
     */
    private fun printFile(call: MethodCall, result: MethodChannel.Result) {
        val file = File(call.argument<String>("path")!!)
        val name = call.argument<String>("name")!!
        val pages = call.argument<Int>("pages")!!
        val adapter = object : PrintDocumentAdapter() {
            override fun onLayout(
                before: PrintAttributes?,
                now: PrintAttributes?,
                stop: CancellationSignal?,
                callback: LayoutResultCallback,
                extras: Bundle?,
            ) {
                // The pages stay the same on any paper: Android makes them fit.
                val info = PrintDocumentInfo.Builder(name)
                    .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                    .setPageCount(pages)
                    .build()
                callback.onLayoutFinished(info, true)
            }

            override fun onWrite(
                ranges: Array<out PageRange>?,
                target: ParcelFileDescriptor,
                stop: CancellationSignal?,
                callback: WriteResultCallback,
            ) {
                thread {
                    val problem = try {
                        FileOutputStream(target.fileDescriptor).use { out ->
                            file.inputStream().use { it.copyTo(out, 1 shl 16) }
                        }
                        null
                    } catch (e: IOException) {
                        e.message ?: "The pages could not be read"
                    }
                    runOnUiThread {
                        when {
                            stop?.isCanceled == true -> callback.onWriteCancelled()
                            problem == null -> callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
                            else -> callback.onWriteFailed(problem)
                        }
                    }
                }
            }

            override fun onFinish() {
                file.delete()
            }
        }
        try {
            getSystemService(PrintManager::class.java).print(name, adapter, null)
            result.success(true)
        } catch (e: RuntimeException) {
            result.error("print_failed", e.message ?: "This phone can't print", null)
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

    /** Google Play services shows the camera, with its own permission. */
    private fun scanCode(result: MethodChannel.Result) {
        val options = GmsBarcodeScannerOptions.Builder().enableAutoZoom().build()
        GmsBarcodeScanning.getClient(this, options).startScan()
            .addOnSuccessListener { result.success(it.rawValue ?: "") }
            .addOnCanceledListener { result.success(null) }
            .addOnFailureListener { result.error("scan_failed", it.message, null) }
    }

    private companion object {
        const val SAVE_FILE = 0x5D0C
        const val ASK_CAMERA = 0x5D0D

        /** The screens of cunning_document_scanner for phones without Google's scanner. */
        const val SCANNER_WITHOUT_GOOGLE = "biz.cunning.cunning_document_scanner.fallback"

        /** In Downloads. */
        const val FOLDER = "ScanDoc"
    }
}
