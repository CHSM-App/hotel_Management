package com.vengurlatech.checkin_karo

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Writes a downloaded report/receipt straight into the public Downloads
 * folder, the way Chrome or WhatsApp does — visible in any file manager and
 * in the Downloads app, not tucked away in this app's private storage — and
 * opens it back up again for the Snackbar's "Open" action.
 *
 * On Android 10+ [MediaStore.Downloads] is the sanctioned way in: no storage
 * permission needed, unlike the legacy public-directory write it replaces.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "checkin_karo/downloads"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, usbChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                "list" -> result.success(usbPrinters().map { mapOf("name" to (it.productName ?: "USB printer"), "id" to usbId(it)) })
                "write" -> usbWrite(call.argument<String>("id") ?: "", call.argument<ByteArray>("bytes") ?: ByteArray(0), result)
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "saveToDownloads" -> {
                        val fileName = call.argument<String>("fileName")
                            ?: throw IllegalArgumentException("fileName is required")
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        val bytes = call.argument<ByteArray>("bytes")
                            ?: throw IllegalArgumentException("bytes is required")
                        result.success(saveToDownloads(fileName, mimeType, bytes))
                    }
                    "openFile" -> {
                        val path = call.argument<String>("uri")
                            ?: throw IllegalArgumentException("uri is required")
                        val mimeType = call.argument<String>("mimeType") ?: "*/*"
                        openFile(path, mimeType)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("DOWNLOADS_CHANNEL_FAILED", e.message, null)
            }
        }
    }

    // ── USB printers (OTG) ────────────────────────────────────────────────
    private val usbChannel = "checkin_karo/usb_printer"
    private val usbAction = "com.vengurlatech.checkin_karo.USB_PERMISSION"

    private fun usbManager() = getSystemService(Context.USB_SERVICE) as UsbManager

    /** Device id is "vendorId:productId"; the first printer-class (7) interface marks a printer. */
    private fun usbId(d: UsbDevice) = "${d.vendorId}:${d.productId}"

    private fun usbPrinters(): List<UsbDevice> = usbManager().deviceList.values.filter { d ->
        (0 until d.interfaceCount).any { d.getInterface(it).interfaceClass == UsbConstants.USB_CLASS_PRINTER }
    }

    private fun usbWrite(id: String, bytes: ByteArray, result: MethodChannel.Result) {
        val dev = usbPrinters().firstOrNull { usbId(it) == id }
        if (dev == null) { result.error("USB", "USB printer not found. Is it plugged in?", null); return }
        val mgr = usbManager()
        if (mgr.hasPermission(dev)) { doUsbWrite(mgr, dev, bytes, result); return }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                unregisterReceiver(this)
                if (i.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)) doUsbWrite(mgr, dev, bytes, result)
                else result.error("USB", "USB permission was denied.", null)
            }
        }
        val flags = if (Build.VERSION.SDK_INT >= 33) Context.RECEIVER_NOT_EXPORTED else 0
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(receiver, IntentFilter(usbAction), flags)
        else registerReceiver(receiver, IntentFilter(usbAction))
        val pi = PendingIntent.getBroadcast(
            this, 0, Intent(usbAction).setPackage(packageName),
            if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0,
        )
        mgr.requestPermission(dev, pi)
    }

    private fun doUsbWrite(mgr: UsbManager, dev: UsbDevice, bytes: ByteArray, result: MethodChannel.Result) {
        Thread {
            var conn: android.hardware.usb.UsbDeviceConnection? = null
            try {
                val intf = (0 until dev.interfaceCount).map { dev.getInterface(it) }
                    .first { it.interfaceClass == UsbConstants.USB_CLASS_PRINTER }
                val out = (0 until intf.endpointCount).map { intf.getEndpoint(it) }
                    .first { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_OUT }
                conn = mgr.openDevice(dev) ?: throw IllegalStateException("Could not open the USB printer.")
                conn.claimInterface(intf, true)
                var i = 0
                while (i < bytes.size) {
                    val n = minOf(16384, bytes.size - i)
                    val sent = conn.bulkTransfer(out, bytes, i, n, 5000)
                    if (sent <= 0) throw IllegalStateException("The USB printer stopped accepting data.")
                    i += sent
                }
                runOnUiThread { result.success(null) }
            } catch (e: Exception) {
                runOnUiThread { result.error("USB", e.message ?: "USB print failed.", null) }
            } finally {
                conn?.close()
            }
        }.start()
    }

    private fun saveToDownloads(fileName: String, mimeType: String, bytes: ByteArray): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create the file in Downloads")
            resolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("Could not open the file for writing")
            return uri.toString()
        }

        // Pre-Android 10: no scoped storage, so a direct write to the public
        // Downloads directory needs no MediaStore ceremony.
        @Suppress("DEPRECATION")
        val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        if (!downloads.exists()) downloads.mkdirs()
        val file = File(downloads, fileName)
        file.writeBytes(bytes)
        return file.absolutePath
    }

    private fun openFile(path: String, mimeType: String) {
        // A MediaStore save (Android 10+) already hands back a content:// uri
        // with its own permission grant; a legacy plain file path needs the
        // FileProvider detour so the viewer app is allowed to read it at all.
        val uri = if (path.startsWith("content://")) {
            Uri.parse(path)
        } else {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", File(path))
        }
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeType)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
