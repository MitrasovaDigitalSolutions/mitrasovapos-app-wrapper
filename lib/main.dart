import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'services/ble_printer_service.dart';
import 'services/receipt_raster_renderer.dart';

const String posUrl = String.fromEnvironment(
  'POS_URL',
  defaultValue: 'https://apotek-mitrasova.vercel.app',
);

void main() {
  runApp(
    const MsdsPosApp(),
  );
}

class MsdsPosApp extends StatelessWidget {
  const MsdsPosApp({
    super.key,
  });

  @override
  Widget build(
    BuildContext context,
  ) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'MSDS POS',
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

  bool _hasError = false;
  String _errorMessage = '';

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

            if (_hasError) {
              setState(() {
                _hasError = false;
                _errorMessage = '';
              });
            }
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

            if (error.isForMainFrame != false &&
                mounted) {
              setState(() {
                _hasError = true;
                _errorMessage =
                    error.description;
              });
            }
          },
        ),
      )
      ..loadRequest(
        Uri.parse(
          posUrl,
        ),
      );
  }

  Future<void> _handleMessage(
    String message,
  ) async {
    String requestId = '';

    try {
      final Map<String, dynamic> data =
          jsonDecode(message);

      final String action =
          data['action']?.toString() ?? '';

      requestId =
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

      if (requestId.isNotEmpty) {
        await _sendResponse(
          requestId: requestId,
          success: false,
          message: e.toString(),
        );
      }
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

      await _printerService.ensureConnected(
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

      final dynamic receiptData =
          payload['receiptData'];

      if (printer == null ||
          printer.isEmpty) {
        throw Exception(
          'Printer ID tidak diberikan',
        );
      }

      final bool hasStructuredReceipt =
          receiptData is Map;

      if (!hasStructuredReceipt &&
          (text == null || text.isEmpty)) {
        throw Exception(
          'Receipt text tidak diberikan',
        );
      }

      debugPrint(
        'PRINT PRINTER => "$printer"',
      );

      // Kunci urutan cetak dengan mutex + gunakan strip aman <= 24 baris
      // agar FIFO buffer 2KB printer tidak pernah overflow.
      await _printerService.runExclusive(() async {
        final ActivePrinterTransport transport =
            await _printerService.ensureConnected(
          printer,
        );

        if (hasStructuredReceipt) {
          final strips =
              await ReceiptRasterRenderer.renderPayloadToStrips(
            Map<String, dynamic>.from(receiptData),
            compactBleMode: true,
          );

          debugPrint(
            'Printer raster (${transport.name}): strips=${strips.length}',
          );

          await _printerService.printRasterStrips(
            strips,
            deviceId: printer,
          );
        } else {
          // Hanya konversi HTML -> plain text jika payload memang HTML.
          final String plainText = _looksLikeHtml(text!)
              ? _htmlToPlainText(text)
              : text;

          final strips =
              await ReceiptRasterRenderer.renderTaggedTextToStrips(
            plainText,
            compactBleMode: true,
          );

          debugPrint(
            'Printer raster tagged (${transport.name}): strips=${strips.length}',
          );

          await _printerService.printRasterStrips(
            strips,
            deviceId: printer,
          );
        }
      });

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

  bool _looksLikeHtml(String text) {
    return RegExp(
      r'<(?:!doctype|html|head|body|div|p|br|table|tr|td|span|style)\b',
      caseSensitive: false,
    ).hasMatch(text);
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

  Future<void> _reload() async {
    setState(() {
      _hasError = false;
      _errorMessage = '';
    });

    await controller.loadRequest(
      Uri.parse(posUrl),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.wifi_off,
              size: 48,
            ),
            const SizedBox(height: 12),
            const Text(
              'Gagal memuat aplikasi',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _reload,
              child: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(
    BuildContext context,
  ) {
    if (_hasError) {
      return Scaffold(
        body: SafeArea(
          child: _buildErrorView(),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) {
          return;
        }

        if (await controller.canGoBack()) {
          await controller.goBack();
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: WebViewWidget(
            controller: controller,
          ),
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