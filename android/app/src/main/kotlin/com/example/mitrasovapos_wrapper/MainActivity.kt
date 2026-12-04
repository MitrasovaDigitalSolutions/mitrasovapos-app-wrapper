package com.example.mitrasovapos_wrapper

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.io.OutputStream
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.msdspos.wrapper/classic_printer"
        private const val REQUEST_BT_PERMISSIONS = 4102
        private val SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
        private const val WRITE_CHUNK_SIZE = 512
        private const val FLUSH_INTERVAL_BYTES = 2048
        private val PRINTER_NAME_HINTS = listOf(
            "print", "pos", "rpp", "mtp", "mpt", "epp", "zj", "thermal", "bt-",
            "panda", "vsc", "iware", "kassen", "xprinter", "epson", "gprinter"
        )
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val socketLock = Any()
    private var activeSocket: BluetoothSocket? = null
    private var activeOutputStream: OutputStream? = null
    private var activeAddress: String? = null
    private var pendingPermissionCallback: ((Boolean) -> Unit)? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME
        ).setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
            when (call.method) {
                "getBondedPrinters" -> handleGetBondedPrinters(result)
                "isConnected" -> handleIsConnected(call, result)
                "connect" -> handleConnect(call, result)
                "writeBytes" -> handleWriteBytes(call, result)
                "printRasterJob" -> handlePrintRasterJob(call, result)
                "disconnect" -> handleDisconnect(result)
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        closeSocketQuietly()
        executor.shutdownNow()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_BT_PERMISSIONS) {
            val callback = pendingPermissionCallback
            pendingPermissionCallback = null
            val granted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            callback?.invoke(granted)
        }
    }

    private fun getBluetoothAdapter(): BluetoothAdapter? {
        val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        return manager?.adapter
    }

    private fun ensureBluetoothPermissions(onComplete: (Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            onComplete(true)
            return
        }

        val missing = mutableListOf<String>()
        if (checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
            missing.add(Manifest.permission.BLUETOOTH_CONNECT)
        }
        if (checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) != PackageManager.PERMISSION_GRANTED) {
            missing.add(Manifest.permission.BLUETOOTH_SCAN)
        }

        if (missing.isEmpty()) {
            onComplete(true)
            return
        }

        pendingPermissionCallback = onComplete
        requestPermissions(missing.toTypedArray(), REQUEST_BT_PERMISSIONS)
    }

    private fun isPrinterCandidate(device: BluetoothDevice): Boolean {
        @SuppressLint("MissingPermission")
        val majorClass = try {
            device.bluetoothClass?.majorDeviceClass
        } catch (_: Throwable) {
            null
        }

        @SuppressLint("MissingPermission")
        val lowerName = try {
            (device.name ?: "").lowercase(Locale.US)
        } catch (_: Throwable) {
            ""
        }

        val nameLooksLikePrinter = PRINTER_NAME_HINTS.any { lowerName.contains(it) }
        if (nameLooksLikePrinter) {
            return true
        }

        return when (majorClass) {
            BluetoothClass.Device.Major.AUDIO_VIDEO,
            BluetoothClass.Device.Major.PHONE,
            BluetoothClass.Device.Major.WEARABLE,
            BluetoothClass.Device.Major.HEALTH,
            BluetoothClass.Device.Major.TOY -> false
            else -> true
        }
    }

    private fun handleGetBondedPrinters(result: MethodChannel.Result) {
        ensureBluetoothPermissions { granted ->
            if (!granted) {
                runOnUiThread { result.success(emptyList<Map<String, Any>>()) }
                return@ensureBluetoothPermissions
            }

            executor.execute {
                try {
                    val adapter = getBluetoothAdapter()
                    if (adapter == null || !adapter.isEnabled) {
                        runOnUiThread { result.success(emptyList<Map<String, Any>>()) }
                        return@execute
                    }

                    @SuppressLint("MissingPermission")
                    val bonded = adapter.bondedDevices ?: emptySet()
                    val printers = mutableListOf<Map<String, Any>>()

                    for (device in bonded) {
                        if (!isPrinterCandidate(device)) continue
                        @SuppressLint("MissingPermission")
                        val name = device.name?.takeIf { it.isNotBlank() } ?: "Bluetooth Printer"
                        printers.add(
                            mapOf(
                                "id" to device.address,
                                "name" to name,
                                "bonded" to true
                            )
                        )
                    }

                    runOnUiThread { result.success(printers) }
                } catch (_: Throwable) {
                    runOnUiThread { result.success(emptyList<Map<String, Any>>()) }
                }
            }
        }
    }

    private fun handleIsConnected(call: MethodCall, result: MethodChannel.Result) {
        val address = call.argument<String>("address")?.trim()?.uppercase(Locale.US)
        val connected = synchronized(socketLock) {
            !address.isNullOrEmpty() &&
                activeAddress.equals(address, ignoreCase = true) &&
                activeSocket?.isConnected == true &&
                activeOutputStream != null
        }
        result.success(connected)
    }

    private fun handleConnect(call: MethodCall, result: MethodChannel.Result) {
        val rawAddress = call.argument<String>("address")?.trim()
        if (rawAddress.isNullOrEmpty()) {
            result.success(false)
            return
        }

        val upperAddr = rawAddress.uppercase(Locale.US)
        if (!BluetoothAdapter.checkBluetoothAddress(upperAddr)) {
            result.success(false)
            return
        }

        ensureBluetoothPermissions { granted ->
            if (!granted) {
                runOnUiThread { result.success(false) }
                return@ensureBluetoothPermissions
            }

            executor.execute {
                val ok = connectInternal(upperAddr)
                runOnUiThread { result.success(ok) }
            }
        }
    }

    private fun connectInternal(upperAddr: String): Boolean {
        synchronized(socketLock) {
            if (activeAddress.equals(upperAddr, ignoreCase = true) &&
                activeSocket?.isConnected == true &&
                activeOutputStream != null
            ) {
                return true
            }

            closeSocketLocked()

            val adapter = getBluetoothAdapter() ?: return false
            if (!adapter.isEnabled) return false

            try {
                @SuppressLint("MissingPermission")
                val ignored = adapter.cancelDiscovery()
            } catch (_: Throwable) {
            }

            var targetDevice = try {
                adapter.getRemoteDevice(upperAddr)
            } catch (_: Throwable) {
                return false
            }

            @SuppressLint("MissingPermission")
            var isBonded = targetDevice.bondState == BluetoothDevice.BOND_BONDED

            if (!isBonded && upperAddr.length >= 14) {
                // Jika user pernah menyimpan MAC BLE dari printer dual-mode yang sudah dipair,
                // cocokkan saudara Classical SPP yang berbagi 5 oktet awal MAC.
                val prefix = upperAddr.substring(0, 14)
                @SuppressLint("MissingPermission")
                val siblings = try {
                    (adapter.bondedDevices ?: emptySet()).filter { d ->
                        d.address.uppercase(Locale.US).startsWith(prefix) && isPrinterCandidate(d)
                    }
                } catch (_: Throwable) {
                    emptyList()
                }
                if (siblings.size == 1) {
                    targetDevice = siblings[0]
                    isBonded = true
                }
            }

            if (isBonded) {
                if (tryOpenSocket(targetDevice, secure = true, requestedAddress = upperAddr)) {
                    return true
                }
                return tryOpenSocket(targetDevice, secure = false, requestedAddress = upperAddr)
            }

            // Belum ter-pair: coba insecure RFCOMM sekali; jika gagal (BLE-only / butuh PIN),
            // kembalikan false agar Dart langsung fallback ke jalur BLE.
            return tryOpenSocket(targetDevice, secure = false, requestedAddress = upperAddr)
        }
    }

    @SuppressLint("MissingPermission")
    private fun tryOpenSocket(
        device: BluetoothDevice,
        secure: Boolean,
        requestedAddress: String
    ): Boolean {
        var socket: BluetoothSocket? = null
        return try {
            socket = if (secure) {
                device.createRfcommSocketToServiceRecord(SPP_UUID)
            } else {
                device.createInsecureRfcommSocketToServiceRecord(SPP_UUID)
            }
            socket.connect()
            try {
                Thread.sleep(200)
            } catch (_: InterruptedException) {
            }
            val stream = socket.outputStream
            activeSocket = socket
            activeOutputStream = stream
            activeAddress = requestedAddress
            true
        } catch (_: Throwable) {
            try {
                socket?.close()
            } catch (_: Throwable) {
            }
            false
        }
    }

    private fun handleWriteBytes(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        val rawAddress = call.argument<String>("address")?.trim()?.uppercase(Locale.US)

        if (bytes == null) {
            result.error("INVALID_ARGS", "Data bytes tidak valid", null)
            return
        }
        if (bytes.isEmpty()) {
            result.success(true)
            return
        }

        ensureBluetoothPermissions { granted ->
            if (!granted) {
                runOnUiThread {
                    result.error("PERMISSION_DENIED", "Izin Bluetooth tidak diberikan", null)
                }
                return@ensureBluetoothPermissions
            }

            executor.execute {
                try {
                    writeBytesWithRetry(bytes, rawAddress)
                    runOnUiThread { result.success(true) }
                } catch (e: Throwable) {
                    runOnUiThread {
                        result.error(
                            "SPP_WRITE_FAILED",
                            e.message ?: "Gagal mengirim data ke printer Bluetooth Classic",
                            null
                        )
                    }
                }
            }
        }
    }

    private fun writeBytesWithRetry(bytes: ByteArray, requestedAddress: String?) {
        val targetAddr = requestedAddress?.takeIf { it.isNotEmpty() } ?: activeAddress
            ?: throw IOException("Alamat printer Classic SPP tidak tersedia")

        try {
            writeBytesOnce(bytes, targetAddr)
        } catch (firstErr: IOException) {
            closeSocketQuietly()
            if (!connectInternal(targetAddr)) {
                throw firstErr
            }
            writeBytesOnce(bytes, targetAddr)
        }
    }

    private fun writeBytesOnce(bytes: ByteArray, targetAddr: String) {
        synchronized(socketLock) {
            if (activeSocket == null ||
                activeSocket?.isConnected != true ||
                activeOutputStream == null ||
                !activeAddress.equals(targetAddr, ignoreCase = true)
            ) {
                if (!connectInternal(targetAddr)) {
                    throw IOException("Gagal terhubung ke printer Classic SPP ($targetAddr)")
                }
            }

            val stream = activeOutputStream
                ?: throw IOException("OutputStream printer Classic SPP belum siap")

            var offset = 0
            // Jika diawali ESC @ (0x1B 0x40), pisahkan dulu dan beri jeda 60ms agar reset selesai bersih
            if (bytes.size > 2 && bytes[0] == 0x1B.toByte() && bytes[1] == 0x40.toByte()) {
                stream.write(bytes, 0, 2)
                stream.flush()
                try {
                    Thread.sleep(60)
                } catch (_: InterruptedException) {
                }
                offset = 2
            }

            val textChunkSize = 256
            while (offset < bytes.size) {
                val len = minOf(textChunkSize, bytes.size - offset)
                stream.write(bytes, offset, len)
                offset += len
            }

            stream.flush()
            try {
                Thread.sleep(30)
            } catch (_: InterruptedException) {
            }
        }
    }

    private fun handlePrintRasterJob(call: MethodCall, result: MethodChannel.Result) {
        val rawStrips = call.argument<List<*>>("strips")
        val rawAddress = call.argument<String>("address")?.trim()?.uppercase(Locale.US)

        if (rawStrips == null) {
            result.error("INVALID_ARGS", "Data raster strips tidak valid", null)
            return
        }

        val strips = rawStrips.mapNotNull { item ->
            val bytes = item as? ByteArray
            if (bytes != null && bytes.isNotEmpty()) bytes else null
        }

        if (strips.isEmpty()) {
            result.success(true)
            return
        }

        ensureBluetoothPermissions { granted ->
            if (!granted) {
                runOnUiThread {
                    result.error("PERMISSION_DENIED", "Izin Bluetooth tidak diberikan", null)
                }
                return@ensureBluetoothPermissions
            }

            executor.execute {
                try {
                    printRasterJobWithRetry(strips, rawAddress)
                    runOnUiThread { result.success(true) }
                } catch (e: Throwable) {
                    runOnUiThread {
                        result.error(
                            "SPP_RASTER_FAILED",
                            e.message ?: "Gagal mencetak struk raster via Bluetooth Classic",
                            null
                        )
                    }
                }
            }
        }
    }

    private fun printRasterJobWithRetry(strips: List<ByteArray>, requestedAddress: String?) {
        val targetAddr = requestedAddress?.takeIf { it.isNotEmpty() } ?: activeAddress
            ?: throw IOException("Alamat printer Classic SPP tidak tersedia")

        try {
            printRasterJobOnce(strips, targetAddr)
        } catch (firstErr: IOException) {
            closeSocketQuietly()
            if (!connectInternal(targetAddr)) {
                throw firstErr
            }
            printRasterJobOnce(strips, targetAddr)
        }
    }

    private fun printRasterJobOnce(strips: List<ByteArray>, targetAddr: String) {
        synchronized(socketLock) {
            if (activeSocket == null ||
                activeSocket?.isConnected != true ||
                activeOutputStream == null ||
                !activeAddress.equals(targetAddr, ignoreCase = true)
            ) {
                if (!connectInternal(targetAddr)) {
                    throw IOException("Gagal terhubung ke printer Classic SPP ($targetAddr)")
                }
            }

            val stream = activeOutputStream
                ?: throw IOException("OutputStream printer Classic SPP belum siap")

            // Stage A: Bangunkan UART printer jika sedang sleep dengan 12x NUL
            stream.write(ByteArray(12))
            stream.flush()
            try {
                Thread.sleep(80)
            } catch (_: InterruptedException) {
            }

            // Stage B: Reset hardware ESC @ terisolasi lalu tunggu MCU selesai inisialisasi
            stream.write(byteArrayOf(0x1B, 0x40))
            stream.flush()
            try {
                Thread.sleep(150)
            } catch (_: InterruptedException) {
            }

            // Stage C: Matikan mode Kanji/China (FS .), set codepage PC437 (ESC t 0), rata kiri
            stream.write(byteArrayOf(0x1C, 0x2E, 0x1B, 0x74, 0x00, 0x1B, 0x61, 0x00))
            stream.flush()
            try {
                Thread.sleep(40)
            } catch (_: InterruptedException) {
            }

            // Stage D: Kirim setiap strip raster <= 24 baris per chunk 512B + jeda FIFO 15ms
            for (strip in strips) {
                var offset = 0
                while (offset < strip.size) {
                    val len = minOf(WRITE_CHUNK_SIZE, strip.size - offset)
                    stream.write(strip, offset, len)
                    offset += len
                }
                stream.flush()

                if (strip.size > 8) {
                    try {
                        Thread.sleep(15)
                    } catch (_: InterruptedException) {
                    }
                }
            }

            // Stage E: Feed kertas bawah secukupnya
            stream.write(byteArrayOf(0x1B, 0x64, 0x04, 0x0A))
            stream.flush()
            try {
                Thread.sleep(40)
            } catch (_: InterruptedException) {
            }
        }
    }

    private fun handleDisconnect(result: MethodChannel.Result) {
        executor.execute {
            closeSocketQuietly()
            runOnUiThread { result.success(true) }
        }
    }

    private fun closeSocketQuietly() {
        synchronized(socketLock) {
            closeSocketLocked()
        }
    }

    private fun closeSocketLocked() {
        try {
            activeOutputStream?.close()
        } catch (_: Throwable) {
        }
        try {
            activeSocket?.close()
        } catch (_: Throwable) {
        }
        activeOutputStream = null
        activeSocket = null
        activeAddress = null
    }
}
