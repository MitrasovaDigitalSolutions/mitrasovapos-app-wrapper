import 'dart:convert';
import 'dart:math';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class BlePrinterDevice {
  final String id;
  final String name;

  BlePrinterDevice({
    required this.id,
    required this.name,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': id,
    };
  }
}

class BlePrinterService {
  BluetoothDevice? _device;
  BluetoothCharacteristic? _writeCharacteristic;

  bool get isConnected =>
      _device != null &&
      _device!.isConnected &&
      _writeCharacteristic != null;

  Future<void> ensureConnected(
    String deviceId,
  ) async {
    if (_device?.remoteId.str == deviceId &&
        _device!.isConnected &&
        _writeCharacteristic != null) {
      return;
    }

    await disconnect();
    await connect(deviceId);
  }

  Future<List<BlePrinterDevice>> scan({
    Duration timeout =
        const Duration(seconds: 5),
  }) async {
    final List<BlePrinterDevice> printers =
        [];

    final Map<String, BluetoothDevice>
        devices = {};
    final Map<String, String>
        deviceNames = {};

    final subscription =
        FlutterBluePlus.scanResults.listen(
      (results) {
        for (final result in results) {
          final device = result.device;

          final name = result
                  .advertisementData
                  .advName
                  .isNotEmpty
              ? result
                  .advertisementData
                  .advName
              : device.platformName;

          if (name.isEmpty) {
            continue;
          }

          devices[
              device.remoteId.str] = device;
          deviceNames[
              device.remoteId.str] = name;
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
      final name =
          deviceNames[device.remoteId.str] ??
              device.platformName;

      printers.add(
        BlePrinterDevice(
          id: device.remoteId.str,
          name: name.isNotEmpty
              ? name
              : 'Unknown BLE Device',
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
    final adapterState =
        await FlutterBluePlus.adapterState.first;
    if (adapterState != BluetoothAdapterState.on) {
      throw Exception(
        'Bluetooth HP belum aktif. Silakan nyalakan Bluetooth terlebih dahulu.',
      );
    }

    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }

    final device =
        BluetoothDevice.fromId(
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
        const Duration(milliseconds: 300),
      );

      await _connectOnce(device);
    }

    await Future.delayed(
      const Duration(milliseconds: 300),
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

    final services =
        await device.discoverServices();

    print(
      'BLE services found: ${services.length}',
    );

    BluetoothCharacteristic?
        writable;

    for (final service in services) {
      print(
        'SERVICE => ${service.uuid}',
      );

      for (final characteristic
          in service.characteristics) {
        print(
          '  CHARACTERISTIC => '
          '${characteristic.uuid} '
          'read=${characteristic.properties.read} '
          'write=${characteristic.properties.write} '
          'writeWithoutResponse=${characteristic.properties.writeWithoutResponse} '
          'notify=${characteristic.properties.notify}',
        );

        if (writable == null &&
            (characteristic
                    .properties.write ||
                characteristic.properties
                    .writeWithoutResponse)) {
          writable = characteristic;
        }
      }
    }

    if (writable == null) {
      await disconnect();

      throw Exception(
        'Tidak ditemukan BLE characteristic untuk write printer',
      );
    }

    _writeCharacteristic =
        writable;

    print(
      'BLE WRITE CHARACTERISTIC => ${writable.uuid}',
    );

    // Beri waktu printer siap sebelum chunk pertama dikirim.
    await Future.delayed(
      const Duration(milliseconds: 300),
    );
  }

  Future<void> disconnect() async {
    final device = _device;

    _writeCharacteristic = null;
    _device = null;

    if (device != null) {
      try {
        await device.disconnect();
      } catch (_) {}
      await Future.delayed(
        const Duration(milliseconds: 400),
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
    final characteristic =
        _writeCharacteristic;

    if (characteristic == null) {
      throw Exception(
        'Printer BLE belum terhubung',
      );
    }

    final bytes = _encodeStyledReceiptBytes(
      text,
    );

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

      final retryCharacteristic =
          _writeCharacteristic;
      if (retryCharacteristic == null) {
        rethrow;
      }

      await _writeBytes(
        retryCharacteristic,
        bytes,
      );
    }
  }

  Future<void> printRasterStrips(
    List<List<int>> strips, {
    String? deviceId,
  }) async {
    final characteristic = _writeCharacteristic;

    if (characteristic == null) {
      throw Exception(
        'Printer BLE belum terhubung',
      );
    }

    if (strips.isEmpty) {
      return;
    }

    try {
      await _sendRasterJob(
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

      final retryCharacteristic = _writeCharacteristic;
      if (retryCharacteristic == null) {
        rethrow;
      }

      await _sendRasterJob(
        retryCharacteristic,
        strips,
      );
    }
  }

  Future<void> _sendRasterJob(
    BluetoothCharacteristic characteristic,
    List<List<int>> strips,
  ) async {
    final bool withoutResponse =
        characteristic.properties.writeWithoutResponse &&
        !characteristic.properties.write;

    // Reset & set left align sebelum mengirim strip raster GS v 0
    await _writeBytes(
      characteristic,
      const [0x1B, 0x40, 0x1B, 0x61, 0x00],
      withoutResponseDelayMs: 10,
    );
    await Future.delayed(const Duration(milliseconds: 30));

    final int interStripDelay = withoutResponse ? 35 : 15;
    for (final strip in strips) {
      if (strip.isEmpty) continue;
      await _writeBytes(
        characteristic,
        strip,
        withoutResponseDelayMs: 10,
      );
      await Future.delayed(Duration(milliseconds: interStripDelay));
    }

    // Feed kertas secukupnya setelah selesai agar tidak terpotong tear bar
    await _writeBytes(
      characteristic,
      const [0x1B, 0x64, 0x04, 0x0A],
      withoutResponseDelayMs: 10,
    );
  }

  Future<void> _writeBytes(
    BluetoothCharacteristic characteristic,
    List<int> bytes, {
    int withoutResponseDelayMs = 15,
  }) async {
    final int mtu = _device?.mtuNow ?? 23;
  
    final int chunkSize = min(
      500,
      max(20, mtu - 3),
    );
  
    print(
      'BLE write bytes=${bytes.length}, '
      'mtu=$mtu, '
      'chunkSize=$chunkSize',
    );
  
    final bool withoutResponse =
        characteristic.properties.writeWithoutResponse &&
        !characteristic.properties.write;

    for (
      int offset = 0;
      offset < bytes.length;
      offset += chunkSize
    ) {
      final int end = min(
        offset + chunkSize,
        bytes.length,
      );
  
      final chunk = bytes.sublist(
        offset,
        end,
      );
  
      print(
        'BLE write chunk: '
        '$offset-$end '
        '(${chunk.length} bytes)',
      );
  
      await characteristic.write(
        chunk,
        withoutResponse: withoutResponse,
      );

      if (withoutResponse && end < bytes.length) {
        await Future.delayed(
          Duration(milliseconds: withoutResponseDelayMs),
        );
      }
    }
  }
}