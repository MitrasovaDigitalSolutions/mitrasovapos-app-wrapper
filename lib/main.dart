import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'services/ble_printer_service.dart';

void main() {
  runApp(
    const MitrasovaPOSApp(),
  );
}

class MitrasovaPOSApp extends StatelessWidget {
  const MitrasovaPOSApp({
    super.key,
  });

  @override
  Widget build(
    BuildContext context,
  ) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'LattePOS',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blue,
        ),
        useMaterial3: true,
      ),
      home: const WebViewPage(),
    );
  }
}

class WebViewPage extends StatefulWidget {
  const WebViewPage({
    super.key,
  });

  @override
  State<WebViewPage> createState() =>
      _WebViewPageState();
}

class _WebViewPageState
    extends State<WebViewPage> {
  late final WebViewController controller;

  final BlePrinterService _printerService =
      BlePrinterService();

  @override
  void initState() {
    super.initState();

    controller = WebViewController()
      ..setJavaScriptMode(
        JavaScriptMode.unrestricted,
      )
      ..addJavaScriptChannel(
        'FlutterBridge',
        onMessageReceived: (message) {
          _handleMessage(
            message.message,
          );
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            debugPrint(
              'Page started: $url',
            );
          },
          onPageFinished: (url) {
            debugPrint(
              'Page finished: $url',
            );
          },
          onWebResourceError: (error) {
            debugPrint(
              'WebView error: ${error.description}',
            );
          },
        ),
      )
      ..loadRequest(
        Uri.parse(
          'https://devdemomulti.mitrasovapos.web.id',
        ),
      );
  }

  Future<void> _handleMessage(
    String message,
  ) async {
    try {
      final Map<String, dynamic> data =
          jsonDecode(message);

      final String action =
          data['action']?.toString() ?? '';

      final String requestId =
          data['requestId']?.toString() ?? '';

      final dynamic payload =
          data['data'];

      debugPrint(
        'Flutter request: $data',
      );

      switch (action) {
        case 'printer_scan':
          await _handlePrinterScan(
            requestId,
          );
          break;

        case 'printer_connect':
          await _handlePrinterConnect(
            requestId,
            payload,
          );
          break;

        case 'printer_disconnect':
          await _handlePrinterDisconnect(
            requestId,
          );
          break;

        case 'print':
          await _handlePrint(
            requestId,
            payload,
          );
          break;

        default:
          await _sendResponse(
            requestId: requestId,
            success: false,
            message:
                'Unknown action: $action',
          );
      }
    } catch (e) {
      debugPrint(
        'Bridge error: $e',
      );
    }
  }

  Future<void> _sendResponse({
    required String requestId,
    required bool success,
    dynamic data,
    String? message,
  }) async {
    final Map<String, dynamic> response = {
      'requestId': requestId,
      'success': success,
      'data': data,
      'message': message,
    };

    final String responseJson =
        jsonEncode(response);

    final String javascript = '''
      if (typeof window.FlutterPrinterCallback === 'function') {
        window.FlutterPrinterCallback(
          ${jsonEncode(responseJson)}
        );
      }
    ''';

    try {
      await controller.runJavaScript(
        javascript,
      );
    } catch (e) {
      debugPrint(
        'Failed to send callback to WebView: $e',
      );
    }
  }

  Future<void> _handlePrinterScan(
    String requestId,
  ) async {
    try {
      debugPrint(
        'BLE scan started',
      );

      final printers =
          await _printerService.scan();

      final result = printers
          .map(
            (printer) {
              return printer.toJson();
            },
          )
          .toList();

      debugPrint(
        'BLE Printers: $result',
      );

      await _sendResponse(
        requestId: requestId,
        success: true,
        data: result,
      );
    } catch (e) {
      debugPrint(
        'BLE scan error: $e',
      );

      await _sendResponse(
        requestId: requestId,
        success: false,
        message: e.toString(),
      );
    }
  }

  Future<void> _handlePrinterConnect(
    String requestId,
    dynamic payload,
  ) async {
    try {
      if (payload is! Map) {
        throw Exception(
          'Payload printer tidak valid',
        );
      }

      final String? printer =
          payload['printer']?.toString();

      if (printer == null ||
          printer.isEmpty) {
        throw Exception(
          'Printer ID tidak diberikan',
        );
      }

      debugPrint(
        'BLE connecting => $printer',
      );

      await _printerService.connect(
        printer,
      );

      debugPrint(
        'BLE connect success => $printer',
      );

      await _sendResponse(
        requestId: requestId,
        success: true,
        data: {
          'printer': printer,
        },
      );
    } catch (e) {
      debugPrint(
        'BLE connect error: $e',
      );

      await _sendResponse(
        requestId: requestId,
        success: false,
        message: e.toString(),
      );
    }
  }

  Future<void> _handlePrinterDisconnect(
    String requestId,
  ) async {
    try {
      await _printerService.disconnect();

      debugPrint(
        'BLE printer disconnected',
      );

      await _sendResponse(
        requestId: requestId,
        success: true,
      );
    } catch (e) {
      debugPrint(
        'BLE disconnect error: $e',
      );

      await _sendResponse(
        requestId: requestId,
        success: false,
        message: e.toString(),
      );
    }
  }

  Future<void> _handlePrint(
    String requestId,
    dynamic payload,
  ) async {
    try {
      if (payload is! Map) {
        throw Exception(
          'Payload print tidak valid',
        );
      }

      final String? printer =
          payload['printer']?.toString();

      final String? text =
          payload['text']?.toString();

      if (printer == null ||
          printer.isEmpty) {
        throw Exception(
          'Printer ID tidak diberikan',
        );
      }

      if (text == null ||
          text.isEmpty) {
        throw Exception(
          'Receipt text tidak diberikan',
        );
      }

      debugPrint(
        'PRINT PRINTER => "$printer"',
      );

      // Connect jika belum terhubung.
      if (!_printerService.isConnected) {
        debugPrint(
          'Printer belum connected, connecting...',
        );

        await _printerService.connect(
          printer,
        );
      }

      // HTML -> PLAIN TEXT
      final String plainText =
          _htmlToPlainText(text);

      debugPrint(
        'BLE print text:\n$plainText',
      );

      // Kirim plain text langsung ke BLE.
      await _printerService.printText(
        plainText,
      );

      debugPrint(
        'BLE print success',
      );

      await _sendResponse(
        requestId: requestId,
        success: true,
        data: {
          'printer': printer,
        },
      );
    } catch (e) {
      debugPrint(
        'BLE print error: $e',
      );

      await _sendResponse(
        requestId: requestId,
        success: false,
        message: e.toString(),
      );
    }
  }

  String _htmlToPlainText(
    String html,
  ) {
    var text = html;
  
    // Hapus <style>...</style>
    text = text.replaceAll(
      RegExp(
        r'<style[^>]*>.*?</style>',
        caseSensitive: false,
        dotAll: true,
      ),
      '',
    );
  
    // Hapus <script>...</script>
    text = text.replaceAll(
      RegExp(
        r'<script[^>]*>.*?</script>',
        caseSensitive: false,
        dotAll: true,
      ),
      '',
    );
  
    // HTML line break.
    text = text.replaceAll(
      RegExp(
        r'<br\s*/?>',
        caseSensitive: false,
      ),
      '\n',
    );
  
    // Tutup div menjadi newline.
    text = text.replaceAll(
      RegExp(
        r'</div>',
        caseSensitive: false,
      ),
      '\n',
    );
  
    // Tutup paragraph menjadi newline.
    text = text.replaceAll(
      RegExp(
        r'</p>',
        caseSensitive: false,
      ),
      '\n',
    );
  
    // Tutup table row menjadi newline.
    text = text.replaceAll(
      RegExp(
        r'</tr>',
        caseSensitive: false,
      ),
      '\n',
    );
  
    // Tutup heading menjadi newline.
    text = text.replaceAll(
      RegExp(
        r'</h[1-6]>',
        caseSensitive: false,
      ),
      '\n',
    );
  
    // Hapus semua tag HTML.
    text = text.replaceAll(
      RegExp(r'<[^>]*>'),
      '',
    );
  
    // Decode HTML entities.
    text = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&#39;', "'")
        .replaceAll('&quot;', '"');
  
    // NBSP Unicode -> normal space.
    text = text.replaceAll(
      '\u00A0',
      ' ',
    );
    
    text = text.replaceAll(
      RegExp(r'[ \t]+\n'),
      '\n',
    );
    
    text = text.replaceAll(
      RegExp(r'\n\n\n+'),
      '\n\n',
    );
  
    return text
        .replaceFirst(
          RegExp(r'^\n+'),
          '',
        )
        .replaceFirst(
          RegExp(r'\n+$'),
          '',
        );
  }

  @override
  Widget build(
    BuildContext context,
  ) {
    return Scaffold(
      body: SafeArea(
        child: WebViewWidget(
          controller: controller,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _printerService.disconnect();
    super.dispose();
  }
}