import 'dart:io';

import 'package:flutter/services.dart';

class ClassicSppService {
  static const MethodChannel _channel = MethodChannel(
    'com.msdspos.wrapper/classic_printer',
  );

  bool get _isSupported => Platform.isAndroid;

  Future<List<Map<String, dynamic>>> getBondedPrinters() async {
    if (!_isSupported) return const [];
    try {
      final List<dynamic>? raw = await _channel.invokeMethod<List<dynamic>>(
        'getBondedPrinters',
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<bool> isConnected(String address) async {
    if (!_isSupported) return false;
    try {
      final bool? connected = await _channel.invokeMethod<bool>(
        'isConnected',
        {'address': address},
      );
      return connected == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> connect(String address) async {
    if (!_isSupported) return false;
    try {
      final bool? connected = await _channel.invokeMethod<bool>(
        'connect',
        {'address': address},
      );
      return connected == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> writeBytes(Uint8List bytes, {String? address}) async {
    if (!_isSupported) {
      throw Exception('Bluetooth Classic SPP hanya didukung di Android');
    }
    await _channel.invokeMethod<bool>(
      'writeBytes',
      {
        'bytes': bytes,
        if (address != null && address.isNotEmpty) 'address': address,
      },
    );
  }

  Future<void> printRasterJob(
    List<Uint8List> strips, {
    String? address,
  }) async {
    if (!_isSupported) {
      throw Exception('Bluetooth Classic SPP hanya didukung di Android');
    }
    await _channel.invokeMethod<bool>(
      'printRasterJob',
      {
        'strips': strips,
        if (address != null && address.isNotEmpty) 'address': address,
      },
    );
  }

  Future<void> disconnect() async {
    if (!_isSupported) return;
    try {
      await _channel.invokeMethod<bool>('disconnect');
    } catch (_) {}
  }
}
