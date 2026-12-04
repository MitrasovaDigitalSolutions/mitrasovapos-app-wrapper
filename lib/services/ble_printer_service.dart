import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'classic_spp_service.dart';

enum ActivePrinterTransport { none, classicSpp, ble }

class BlePrinterDevice {
  final String id;
  final String name;
  final String transport;

  BlePrinterDevice({
    required this.id,
    required this.name,
    this.transport = 'ble',
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': transport == 'spp'
          ? '$id (Classic Fast)'
          : '$id (BLE)',
    };
  }
}

class BlePrinterService {
  final ClassicSppService _sppService = ClassicSppService();

  ActivePrinterTransport _activeTransport = ActivePrinterTransport.none;
  String? _connectedId;
  BluetoothDevice? _device;
  BluetoothCharacteristic? _writeCharacteristic;
  Future<void> _printQueue = Future<void>.value();

  Future<T> runExclusive<T>(Future<T> Function() action) {
    final Future<T> next = _printQueue.then((_) => action());
    _printQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  ActivePrinterTransport get activeTransport => _activeTransport;

  bool get isConnected {
    if (_activeTransport == ActivePrinterTransport.classicSpp) {
      return _connectedId != null;
    }
    if (_activeTransport == ActivePrinterTransport.ble) {
      return _device != null &&
          _device!.isConnected &&
          _writeCharacteristic != null;
    }
    return false;
  }

  Future<ActivePrinterTransport> ensureConnected(
    String deviceId,
  ) async {
    final normalizedId = deviceId.trim();

    if (_activeTransport == ActivePrinterTransport.classicSpp &&
        _connectedId != null &&
        _connectedId!.toUpperCase() == normalizedId.toUpperCase()) {
      final stillAlive = await _sppService.isConnected(normalizedId);
      if (stillAlive) {
        return ActivePrinterTransport.classicSpp;
      }
    }

    if (_activeTransport == ActivePrinterTransport.ble &&
        _device?.remoteId.str.toUpperCase() == normalizedId.toUpperCase() &&
        _device!.isConnected &&
        _writeCharacteristic != null) {
      return ActivePrinterTransport.ble;
    }

    await disconnect();
    await connect(normalizedId);
    return _activeTransport;
  }

  String? _macPrefix5(String mac) {
    final upper = mac.trim().toUpperCase();
    return upper.length >= 14 ? upper.substring(0, 14) : null;
  }

  Future<List<BlePrinterDevice>> scan({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final List<BlePrinterDevice> printers = [];
    final Set<String> seenIds = {};
    final List<BlePrinterDevice> bondedClassic = [];

    // 1. Ambil daftar printer Bluetooth Classic yang sudah dipair (tercepat & paling stabil)
    final bondedRaw = await _sppService.getBondedPrinters();
    for (final item in bondedRaw) {
      final id = item['id']?.toString().trim() ?? '';
      final name = item['name']?.toString().trim() ?? 'Bluetooth Printer';
      if (id.isEmpty) continue;
      final upperId = id.toUpperCase();
      if (seenIds.add(upperId)) {
        final dev = BlePrinterDevice(id: id, name: name, transport: 'spp');
        bondedClassic.add(dev);
        printers.add(dev);
      }
    }

    // 2. Scan BLE sebagai tambahan/fallback jika printer belum dipair atau murni BLE
    final Map<String, BluetoothDevice> devices = {};
    final Map<String, String> deviceNames = {};

    final adapterState = await FlutterBluePlus.adapterState.first;
    if (adapterState != BluetoothAdapterState.on) {
      if (printers.isNotEmpty) {
        return printers;
      }
      throw Exception(
        'Bluetooth HP belum aktif. Silakan nyalakan Bluetooth terlebih dahulu.',
      );
    }

    final subscription = FlutterBluePlus.scanResults.listen(
      (results) {
        for (final result in results) {
          final device = result.device;

          final name = result.advertisementData.advName.isNotEmpty
              ? result.advertisementData.advName
              : device.platformName;

          if (name.isEmpty) {
            continue;
          }

          devices[device.remoteId.str] = device;
          deviceNames[device.remoteId.str] = name;
        }
      },
    );

    try {
      await FlutterBluePlus.startScan(
        timeout: timeout,
      );

      await Future.delayed(
        timeout,
      );
    } finally {
      await FlutterBluePlus.stopScan();
      await subscription.cancel();
    }

    for (final device in devices.values) {
      final upperId = device.remoteId.str.toUpperCase();
      if (seenIds.contains(upperId)) {
        continue;
      }

      final name = deviceNames[device.remoteId.str] ?? device.platformName;
      final displayName = name.isNotEmpty ? name : 'Unknown BLE Device';
      final blePrefix = _macPrefix5(upperId);

      // Hindari duplikasi entri BLE dari printer dual-mode yang sudah ada versi Classic-nya
      final bool isDuplicateDualMode = blePrefix != null &&
          bondedClassic.any(
            (b) =>
                _macPrefix5(b.id) == blePrefix &&
                b.name.trim().toLowerCase() == displayName.trim().toLowerCase(),
          );
      if (isDuplicateDualMode) {
        continue;
      }

      seenIds.add(upperId);
      printers.add(
        BlePrinterDevice(
          id: device.remoteId.str,
          name: displayName,
          transport: 'ble',
        ),
      );
    }

    return printers;
  }

  Future<void> _connectOnce(
    BluetoothDevice device,
  ) async {
    await device.connect(
      timeout: const Duration(
        seconds: 15,
      ),
      mtu: null,
      autoConnect: false,
      license: License.free,
    );
  }

  Future<void> connect(
    String deviceId,
  ) async {
    final adapterState = await FlutterBluePlus.adapterState.first;
    if (adapterState != BluetoothAdapterState.on) {
      throw Exception(
        'Bluetooth HP belum aktif. Silakan nyalakan Bluetooth terlebih dahulu.',
      );
    }

    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }

    // Prioritaskan jalur Bluetooth Classic SPP (jauh lebih cepat & tidak terbatasi paket 20 byte)
    if (Platform.isAndroid) {
      final sppConnected = await _sppService.connect(deviceId);
      if (sppConnected) {
        _activeTransport = ActivePrinterTransport.classicSpp;
        _connectedId = deviceId;
        print('Printer connected via Classic SPP => $deviceId');
        return;
      }
    }

    // Fallback ke BLE yang sudah dioptimalkan
    await _connectBle(deviceId);
  }

  Future<void> _connectBle(String deviceId) async {
    final device = BluetoothDevice.fromId(
      deviceId,
    );

    print(
      'BLE connect => ${device.remoteId.str}',
    );

    try {
      await _connectOnce(device);
    } catch (firstError) {
      print(
        'BLE first connect failed ($firstError), quick scanning before retry => $deviceId',
      );

      try {
        await FlutterBluePlus.startScan(
          timeout: const Duration(seconds: 3),
        );
        await Future.delayed(
          const Duration(seconds: 3),
        );
      } finally {
        await FlutterBluePlus.stopScan();
      }

      await Future.delayed(
        const Duration(milliseconds: 200),
      );

      await _connectOnce(device);
    }

    await Future.delayed(
      const Duration(milliseconds: 120),
    );

    if (!device.isConnected) {
      throw Exception(
        'Koneksi BLE terputus sebelum layanan printer ditemukan',
      );
    }

    _device = device;

    print(
      'BLE connected => ${device.remoteId.str}',
    );

    final services = await device.discoverServices();

    print(
      'BLE services found: ${services.length}',
    );

    if (Platform.isAndroid) {
      try {
        await device.requestConnectionPriority(
          connectionPriorityRequest: ConnectionPriority.high,
        );
      } catch (_) {}
    }

    BluetoothCharacteristic? preferredReliable;
    BluetoothCharacteristic? fallbackFast;

    for (final service in services) {
      for (final characteristic in service.characteristics) {
        if (preferredReliable == null && characteristic.properties.write) {
          preferredReliable = characteristic;
        } else if (fallbackFast == null &&
            characteristic.properties.writeWithoutResponse) {
          fallbackFast = characteristic;
        }
      }
    }

    final writable = preferredReliable ?? fallbackFast;

    if (writable == null) {
      await disconnect();

      throw Exception(
        'Tidak ditemukan BLE characteristic untuk write printer',
      );
    }

    _writeCharacteristic = writable;
    _activeTransport = ActivePrinterTransport.ble;
    _connectedId = deviceId;

    print(
      'BLE WRITE CHARACTERISTIC => ${writable.uuid} '
      '(write=${writable.properties.write}, writeWithoutResponse=${writable.properties.writeWithoutResponse})',
    );

    // Beri jeda stabilisasi sebelum chunk pertama dikirim.
    await Future.delayed(
      const Duration(milliseconds: 220),
    );
  }

  Future<void> disconnect() async {
    _activeTransport = ActivePrinterTransport.none;
    _connectedId = null;

    await _sppService.disconnect();

    final device = _device;

    _writeCharacteristic = null;
    _device = null;

    if (device != null) {
      try {
        await device.disconnect();
      } catch (_) {}
      await Future.delayed(
        const Duration(milliseconds: 250),
      );
    }
  }

  List<int> _encodeStyledReceiptBytes(
    String text,
  ) {
    final normalizedText = text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00A0', ' ')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2014', '-')
        .replaceAll('\u2018', "'")
        .replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"')
        .replaceAll('\u201D', '"');

    final bytes = <int>[
      // ESC @ - Reset printer
      0x1B, 0x40,
      // Font A (32 kolom) sebagai fallback aman untuk semua printer 58mm
      0x1B, 0x4D, 0x00,
      0x1B, 0x21, 0x00,
      0x0A,
    ];

    final lines = normalizedText.split('\n');

    for (final rawLine in lines) {
      if (rawLine.startsWith('[[TITLE]]')) {
        final content = rawLine.substring(9);
        bytes.addAll([
          0x1B, 0x61, 0x01, // Center
          0x1B, 0x21, 0x08, // Bold
          0x1B, 0x45, 0x01, // Emphasized ON
          ...utf8.encode(content),
          0x0A,
        ]);
      } else if (rawLine.startsWith('[[TOTAL]]')) {
        final content = rawLine.substring(9);
        bytes.addAll([
          0x1B, 0x61, 0x00, // Left
          0x1B, 0x21, 0x08, // Bold
          0x1B, 0x45, 0x01, // Emphasized ON
          ...utf8.encode(content),
          0x0A,
        ]);
      } else if (rawLine.startsWith('[[CB]]')) {
        final content = rawLine.substring(6);
        bytes.addAll([
          0x1B, 0x61, 0x01, // Center
          0x1B, 0x21, 0x08, // Bold
          0x1B, 0x45, 0x01, // Emphasized ON
          ...utf8.encode(content),
          0x0A,
        ]);
      } else if (rawLine.startsWith('[[C]]')) {
        final content = rawLine.substring(5);
        bytes.addAll([
          0x1B, 0x61, 0x01, // Center
          0x1B, 0x21, 0x00, // Normal
          0x1B, 0x45, 0x00, // Emphasized OFF
          ...utf8.encode(content),
          0x0A,
        ]);
      } else if (rawLine.startsWith('[[B]]')) {
        final content = rawLine.substring(5);
        bytes.addAll([
          0x1B, 0x61, 0x00, // Left
          0x1B, 0x21, 0x08, // Bold
          0x1B, 0x45, 0x01, // Emphasized ON
          ...utf8.encode(content),
          0x0A,
        ]);
      } else {
        bytes.addAll([
          0x1B, 0x61, 0x00, // Left
          0x1B, 0x21, 0x00, // Normal
          0x1B, 0x45, 0x00, // Emphasized OFF
          ...utf8.encode(rawLine),
          0x0A,
        ]);
      }
    }

    // Reset alignment/style lalu beri feed bawah agar footer aman dari tear bar
    bytes.addAll([
      0x1B, 0x61, 0x00,
      0x1B, 0x45, 0x00,
      0x1B, 0x4D, 0x00,
      0x0A, 0x0A, 0x0A, 0x0A,
    ]);

    return bytes;
  }

  Future<void> printText(
    String text, {
    String? deviceId,
  }) async {
    final bytes = _encodeStyledReceiptBytes(
      text,
    );

    if (_activeTransport == ActivePrinterTransport.classicSpp) {
      await _sppService.writeBytes(
        Uint8List.fromList(bytes),
        address: deviceId ?? _connectedId,
      );
      return;
    }

    final characteristic = _writeCharacteristic;

    if (characteristic == null) {
      throw Exception(
        'Printer belum terhubung',
      );
    }

    print(
      'BLE print text bytes=${bytes.length}',
    );

    try {
      await _writeBytes(
        characteristic,
        bytes,
      );
    } catch (e) {
      if (deviceId == null || deviceId.isEmpty) {
        rethrow;
      }

      print(
        'BLE write failed ($e), retrying reconnect => $deviceId',
      );

      await disconnect();
      await connect(deviceId);

      if (_activeTransport == ActivePrinterTransport.classicSpp) {
        await _sppService.writeBytes(
          Uint8List.fromList(bytes),
          address: deviceId,
        );
        return;
      }

      final retryCharacteristic = _writeCharacteristic;
      if (retryCharacteristic == null) {
        rethrow;
      }

      await _writeBytes(
        retryCharacteristic,
        bytes,
      );
    }
  }

  Future<void> printRawBytes(
    Uint8List bytes, {
    String? deviceId,
  }) async {
    if (bytes.isEmpty) {
      return;
    }

    if (_activeTransport == ActivePrinterTransport.classicSpp) {
      await _sppService.writeBytes(
        bytes,
        address: deviceId ?? _connectedId,
      );
      return;
    }

    final characteristic = _writeCharacteristic;

    if (characteristic == null) {
      throw Exception(
        'Printer belum terhubung',
      );
    }

    try {
      await _sendBleRawBytes(characteristic, bytes);
    } catch (e) {
      if (deviceId == null || deviceId.isEmpty) {
        rethrow;
      }

      print(
        'BLE raw write failed ($e), retrying reconnect => $deviceId',
      );

      await disconnect();
      await connect(deviceId);

      if (_activeTransport == ActivePrinterTransport.classicSpp) {
        await _sppService.writeBytes(
          bytes,
          address: deviceId,
        );
        return;
      }

      final retryCharacteristic = _writeCharacteristic;
      if (retryCharacteristic == null) {
        rethrow;
      }

      await _sendBleRawBytes(retryCharacteristic, bytes);
    }
  }

  Future<void> _sendBleRawBytes(
    BluetoothCharacteristic characteristic,
    Uint8List bytes,
  ) async {
    // Jika diawali ESC @ (0x1B 0x40), kirim dulu + jeda 60ms agar reset selesai bersih
    if (bytes.length > 2 && bytes[0] == 0x1B && bytes[1] == 0x40) {
      await _writeBytes(characteristic, const [0x1B, 0x40], paceDelayMs: 12);
      await Future.delayed(const Duration(milliseconds: 60));
      await _writeBytes(
        characteristic,
        bytes.sublist(2),
        paceDelayMs: 12,
        paceEveryChunks: 1,
      );
      return;
    }

    await _writeBytes(
      characteristic,
      bytes,
      paceDelayMs: 12,
      paceEveryChunks: 1,
    );
  }

  Future<void> printRasterStrips(
    List<List<int>> strips, {
    String? deviceId,
  }) async {
    if (strips.isEmpty) {
      return;
    }

    // 1. Jalur utama: Classic SPP dengan reset terisolasi + wakeup + kontrol FIFO
    if (_activeTransport == ActivePrinterTransport.classicSpp) {
      final List<Uint8List> byteStrips = strips
          .where((s) => s.isNotEmpty)
          .map((s) => Uint8List.fromList(s))
          .toList();
      print(
        'Classic SPP raster print strips=${byteStrips.length}',
      );
      await _sppService.printRasterJob(
        byteStrips,
        address: deviceId ?? _connectedId,
      );
      return;
    }

    // 2. Jalur cadangan: BLE yang dioptimalkan
    final characteristic = _writeCharacteristic;

    if (characteristic == null) {
      throw Exception(
        'Printer belum terhubung',
      );
    }

    try {
      await _sendBleRasterJob(
        characteristic,
        strips,
      );
    } catch (e) {
      if (deviceId == null || deviceId.isEmpty) {
        rethrow;
      }

      print(
        'BLE raster write failed ($e), retrying reconnect => $deviceId',
      );

      await disconnect();
      await connect(deviceId);

      if (_activeTransport == ActivePrinterTransport.classicSpp) {
        final List<Uint8List> byteStrips = strips
            .where((s) => s.isNotEmpty)
            .map((s) => Uint8List.fromList(s))
            .toList();
        await _sppService.printRasterJob(
          byteStrips,
          address: deviceId,
        );
        return;
      }

      final retryCharacteristic = _writeCharacteristic;
      if (retryCharacteristic == null) {
        rethrow;
      }

      await _sendBleRasterJob(
        retryCharacteristic,
        strips,
      );
    }
  }

  Future<void> _sendBleRasterJob(
    BluetoothCharacteristic characteristic,
    List<List<int>> strips,
  ) async {
    final bool withoutResponse = characteristic.properties.writeWithoutResponse;

    // Stage A: Bangunkan printer jika dalam mode sleep
    await _writeBytes(
      characteristic,
      List<int>.filled(12, 0),
      paceDelayMs: 5,
      paceEveryChunks: 2,
    );
    await Future.delayed(const Duration(milliseconds: 80));

    // Stage B: Reset ESC @ terisolasi lalu tunggu MCU selesai inisialisasi
    await _writeBytes(
      characteristic,
      const [0x1B, 0x40],
      paceDelayMs: 5,
      paceEveryChunks: 2,
    );
    await Future.delayed(const Duration(milliseconds: 160));

    // Stage C: Matikan mode Kanji/China (FS .), set codepage PC437 (ESC t 0), rata kiri
    await _writeBytes(
      characteristic,
      const [0x1C, 0x2E, 0x1B, 0x74, 0x00, 0x1B, 0x61, 0x00],
      paceDelayMs: 5,
      paceEveryChunks: 2,
    );
    await Future.delayed(const Duration(milliseconds: 40));

    // Stage D: Kirim strip raster <= 24 baris dengan jeda aman FIFO
    final int interStripDelay = withoutResponse ? 20 : 10;
    for (final strip in strips) {
      if (strip.isEmpty) continue;
      await _writeBytes(
        characteristic,
        strip,
        paceDelayMs: 5,
        paceEveryChunks: 2,
      );
      await Future.delayed(Duration(milliseconds: interStripDelay));
    }

    // Stage E: Feed kertas secukupnya setelah selesai
    await _writeBytes(
      characteristic,
      const [0x1B, 0x64, 0x04, 0x0A],
      paceDelayMs: 5,
      paceEveryChunks: 2,
    );
  }

  Future<void> _writeBytes(
    BluetoothCharacteristic characteristic,
    List<int> bytes, {
    int paceDelayMs = 4,
    int paceEveryChunks = 3,
  }) async {
    final int mtu = _device?.mtuNow ?? 23;

    final int chunkSize = min(
      500,
      max(20, mtu - 3),
    );

    // Gunakan mode Reliable Write (ACK) apabila didukung characteristic agar 0% packet loss.
    final bool withoutResponse =
        !characteristic.properties.write &&
        characteristic.properties.writeWithoutResponse;

    int chunkIndex = 0;
    for (int offset = 0; offset < bytes.length; offset += chunkSize) {
      final int end = min(
        offset + chunkSize,
        bytes.length,
      );

      final chunk = bytes.sublist(
        offset,
        end,
      );

      await characteristic.write(
        chunk,
        withoutResponse: withoutResponse,
      );

      chunkIndex++;
      if (withoutResponse &&
          end < bytes.length &&
          chunkIndex % paceEveryChunks == 0) {
        await Future.delayed(
          Duration(milliseconds: paceDelayMs),
        );
      }
    }
  }
}
