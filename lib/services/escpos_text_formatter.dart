import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

class EscPosTextFormatter {
  static const int cols = 32;
  static const String divider = '--------------------------------';

  static String _sanitizeAscii(String raw) {
    final String replaced = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00A0', ' ')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2014', '-')
        .replaceAll('\u2018', "'")
        .replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"')
        .replaceAll('\u201D', '"')
        .replaceAll('\u2022', '*')
        .replaceAll('\u2026', '...');

    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < replaced.length; i++) {
      final int code = replaced.codeUnitAt(i);
      if (code == 0x0A || (code >= 0x20 && code <= 0x7E)) {
        sb.writeCharCode(code);
      } else {
        sb.write(' ');
      }
    }
    return sb.toString();
  }

  static String _cleanText(dynamic value, String fallback) {
    if (value == null) return _sanitizeAscii(fallback);
    final String str = _sanitizeAscii(value.toString()).trim();
    return str.isEmpty ? _sanitizeAscii(fallback) : str;
  }

  static String? _optionalText(dynamic value) {
    if (value == null) return null;
    final String str = _sanitizeAscii(value.toString()).trim();
    return str.isEmpty ? null : str;
  }

  static List<String> _wrap(
    String rawText, {
    int width = cols,
    String indent = '',
  }) {
    final String text = _sanitizeAscii(rawText).trim();
    if (text.isEmpty) return const [];

    final int avail = max(8, width - indent.length);
    final List<String> words = text.split(RegExp(r'\s+'));
    final List<String> lines = [];
    String current = '';

    for (final String word in words) {
      if (word.isEmpty) continue;

      if (word.length > avail) {
        if (current.isNotEmpty) {
          lines.add('$indent$current');
          current = '';
        }
        for (int i = 0; i < word.length; i += avail) {
          final int end = min(i + avail, word.length);
          final String chunk = word.substring(i, end);
          if (end == word.length) {
            current = chunk;
          } else {
            lines.add('$indent$chunk');
          }
        }
        continue;
      }

      if (current.isEmpty) {
        current = word;
      } else if (current.length + 1 + word.length <= avail) {
        current = '$current $word';
      } else {
        lines.add('$indent$current');
        current = word;
      }
    }

    if (current.isNotEmpty) {
      lines.add('$indent$current');
    }
    return lines;
  }

  static String _leftRight(
    String rawLeft,
    String rawRight, {
    int width = cols,
    String indent = '',
  }) {
    final String l = _sanitizeAscii(rawLeft).trim();
    final String r = _sanitizeAscii(rawRight).trim();
    final int avail = max(4, width - indent.length);

    if (r.length >= avail) {
      return '$indent${r.substring(0, avail)}';
    }

    final int gap = avail - l.length - r.length;
    if (gap < 1) {
      final int maxLeft = max(0, avail - r.length - 1);
      final String clippedLeft = l.substring(0, min(l.length, maxLeft));
      final int pad = max(1, avail - clippedLeft.length - r.length);
      return '$indent$clippedLeft${' ' * pad}$r';
    }

    return '$indent$l${' ' * gap}$r';
  }

  static String _compactDate(String dateFormatted) {
    final String clean = _sanitizeAscii(dateFormatted).trim();
    // "04/12/2026, 09.16" -> "04/12 09.16"
    final Match? m = RegExp(
      r'^(\d{2}/\d{2})/\d{4},?\s+(\d{2}[.:]\d{2})$',
    ).firstMatch(clean);
    if (m != null) {
      return '${m.group(1)} ${m.group(2)}';
    }
    return clean;
  }

  static Uint8List formatPayload(Map<String, dynamic> payload) {
    final String type = payload['type']?.toString() ?? 'sale';
    if (type == 'deposit') {
      return _formatDepositPayload(payload);
    }
    return _formatSalePayload(payload);
  }

  static Uint8List _formatSalePayload(Map<String, dynamic> payload) {
    final writer = _EscPosStreamWriter();

    final String storeName = _cleanText(payload['store_name'], 'MSDS POS');
    final String? storeAddress = _optionalText(payload['store_address']);
    final String? storePhone = _optionalText(payload['store_phone']);
    final bool isOffline = payload['is_offline'] == true;
    final String cashierName = _cleanText(payload['cashier_name'], '-');
    final String terminal = _cleanText(payload['terminal'], 'POS-01');
    final String trxNumber = _cleanText(payload['trx_number'], '-');
    final String dateFormatted = _cleanText(payload['date_formatted'], '-');
    final String? memberDisplay = _optionalText(payload['member_display']);

    // Header
    for (final line in _wrap(storeName.toUpperCase())) {
      writer.writeTitle(line);
    }
    if (storeAddress != null) {
      for (final line in _wrap(storeAddress)) {
        writer.writeCenter(line);
      }
    }
    if (storePhone != null) {
      for (final line in _wrap('TELP: $storePhone')) {
        writer.writeCenterBold(line);
      }
    }

    writer.writeNormal(divider);

    // Offline Banner
    if (isOffline) {
      writer.writeCenterBold('*** OFFLINE DRAFT ***');
      writer.writeCenterBold('BELUM DISINKRONISASI');
      writer.writeNormal(divider);
    }

    // Transaction Meta
    writer.writeNormal(_leftRight('Kasir: $cashierName', terminal));

    final String compactDate = _compactDate(dateFormatted);
    if (trxNumber.length + 1 + dateFormatted.length <= cols) {
      writer.writeNormal(_leftRight(trxNumber, dateFormatted));
    } else if (trxNumber.length + 1 + compactDate.length <= cols) {
      writer.writeNormal(_leftRight(trxNumber, compactDate));
    } else {
      for (final line in _wrap(trxNumber)) {
        writer.writeNormal(line);
      }
      writer.writeNormal(_leftRight('Tgl:', dateFormatted));
    }

    if (memberDisplay != null) {
      writer.writeBold(_leftRight('Member:', memberDisplay));
    }

    writer.writeNormal(divider);

    // Regular Items
    final dynamic rawItems = payload['items'];
    if (rawItems is List) {
      for (final rawItem in rawItems) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        final String productName = _cleanText(item['nama_produk'], '-');
        final String qtyText = _cleanText(item['qty'], '0');
        final String unitPrice = _cleanText(
          item['harga_satuan_formatted'],
          'Rp 0',
        );
        final String itemSubtotal = _cleanText(
          item['subtotal_formatted'],
          'Rp 0',
        );
        final String? wholesaleDiscount = _optionalText(
          item['potongan_grosir_formatted'],
        );

        for (final line in _wrap(productName)) {
          writer.writeNormal(line);
        }
        writer.writeNormal(
          _leftRight(
            '$qtyText x $unitPrice',
            itemSubtotal,
            indent: '  ',
          ),
        );
        if (wholesaleDiscount != null) {
          writer.writeBold(
            _leftRight(
              '*Potongan Grosir:',
              wholesaleDiscount,
              indent: ' ',
            ),
          );
        }
      }
    }

    // Compounded Items (Racikan) — nama, jumlah, & signa (tanpa komposisi)
    final dynamic rawCompounded = payload['compounded_items'];
    if (rawCompounded is List) {
      final RegExp legacyQtyPattern = RegExp(r'^(.+?)\s*\(([^)]+)\)$');
      for (final rawComp in rawCompounded) {
        if (rawComp is! Map) continue;
        final comp = Map<String, dynamic>.from(rawComp);
        String displayTitle = _cleanText(comp['title'], '[RACIKAN]');
        String? qtyLabel = _optionalText(comp['qty_label']);
        final String? signa = _optionalText(comp['signa']);
        final String totalRacikan = _cleanText(comp['total_formatted'], 'Rp 0');

        if (qtyLabel == null) {
          final Match? match = legacyQtyPattern.firstMatch(displayTitle);
          if (match != null) {
            displayTitle = match.group(1)!.trim();
            qtyLabel = match.group(2)!.trim();
          } else {
            qtyLabel = '1 bungkus';
          }
        }

        for (final line in _wrap(displayTitle)) {
          writer.writeBold(line);
        }
        writer.writeNormal(
          _leftRight(
            qtyLabel,
            totalRacikan,
            indent: '  ',
          ),
        );
        if (signa != null) {
          for (final line in _wrap(signa, indent: '  ')) {
            writer.writeNormal(line);
          }
        }
      }
    }

    writer.writeNormal(divider);

    // Totals
    writer.writeNormal(
      _leftRight(
        'Subtotal:',
        _cleanText(payload['subtotal_formatted'], 'Rp 0'),
      ),
    );

    final String? diskon = _optionalText(payload['diskon_formatted']);
    if (diskon != null) {
      writer.writeNormal(_leftRight('Diskon:', diskon));
    }

    final String? diskonGrosir = _optionalText(
      payload['diskon_grosir_formatted'],
    );
    if (diskonGrosir != null) {
      writer.writeNormal(_leftRight('Diskon Grosir:', diskonGrosir));
    }

    final String? pajak = _optionalText(payload['pajak_formatted']);
    if (pajak != null) {
      writer.writeNormal(_leftRight('Pajak:', pajak));
    }

    writer.writeBold(
      _leftRight(
        'TOTAL:',
        _cleanText(payload['total_formatted'], 'Rp 0'),
      ),
    );

    writer.writeNormal(divider);

    // Payment Rows
    final dynamic rawPayments = payload['payment_rows'];
    if (rawPayments is List) {
      for (final rawRow in rawPayments) {
        if (rawRow is! Map) continue;
        final row = Map<String, dynamic>.from(rawRow);
        final String label = _cleanText(row['label'], '');
        final String value = _cleanText(row['value'], '');
        final bool isSubNote = row['sub_note'] == true;
        final bool isBold = row['bold'] == true;

        final String line = _leftRight(
          label,
          value,
          indent: isSubNote ? '  ' : '',
        );

        if (isBold && !isSubNote) {
          writer.writeBold(line);
        } else {
          writer.writeNormal(line);
        }
      }
    }

    writer.writeNormal(divider);

    // Footer
    final dynamic rawFooter = payload['footer_lines'];
    final List<String> footerLines = rawFooter is List
        ? rawFooter
            .map((e) => _sanitizeAscii(e.toString()).trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : const [
            'Terima Kasih Atas Kunjungan Anda',
            'Barang yang sudah dibeli',
            'tidak dapat ditukar/dikembalikan',
          ];

    for (final rawLine in footerLines) {
      for (final line in _wrap(rawLine)) {
        writer.writeCenter(line);
      }
    }

    return writer.build();
  }

  static Uint8List _formatDepositPayload(Map<String, dynamic> payload) {
    final writer = _EscPosStreamWriter();

    final String storeName = _cleanText(payload['store_name'], 'MSDS POS');
    final String? storeAddress = _optionalText(payload['store_address']);
    final String title = _cleanText(payload['title'], 'STRUK SETORAN KASIR');
    final String waktu = _cleanText(payload['waktu_formatted'], '-');
    final String cashier = _cleanText(payload['cashier_name'], 'Kasir');
    final String footer = _cleanText(payload['footer'], 'Selamat Istirahat');

    for (final line in _wrap(storeName.toUpperCase())) {
      writer.writeTitle(line);
    }
    if (storeAddress != null) {
      for (final line in _wrap(storeAddress)) {
        writer.writeCenter(line);
      }
    }
    for (final line in _wrap(title)) {
      writer.writeCenterBold(line);
    }

    writer.writeNormal(divider);
    writer.writeNormal(_leftRight('Waktu', waktu));
    writer.writeNormal(_leftRight('Kasir', cashier));
    writer.writeNormal(divider);

    final dynamic rawSections = payload['sections'];
    if (rawSections is List) {
      for (final rawSection in rawSections) {
        if (rawSection is! Map) continue;
        final sec = Map<String, dynamic>.from(rawSection);
        final String label = _cleanText(sec['label'], '');
        final String amount = _cleanText(sec['amount_formatted'], 'Rp 0');

        writer.writeCenterBold(label);
        writer.writeTitle(amount);
        writer.writeNormal(divider);
      }
    }

    for (final line in _wrap(footer)) {
      writer.writeCenter(line);
    }

    return writer.build();
  }

  static Uint8List formatTaggedText(String rawText) {
    final writer = _EscPosStreamWriter();
    final String normalized = _sanitizeAscii(rawText);
    final RegExp dividerPattern = RegExp(r'^[-=]{10,}$');
    final RegExp leftRightPattern = RegExp(r'^(.+?)\s{2,}(.+)$');

    for (final String rawLine in normalized.split('\n')) {
      String content = rawLine;
      _LineStyle style = _LineStyle.normal;

      if (content.startsWith('[[TITLE]]')) {
        content = content.substring(9);
        style = _LineStyle.title;
      } else if (content.startsWith('[[TOTAL]]')) {
        content = content.substring(9);
        style = _LineStyle.bold;
      } else if (content.startsWith('[[CB]]')) {
        content = content.substring(6);
        style = _LineStyle.centerBold;
      } else if (content.startsWith('[[C]]')) {
        content = content.substring(5);
        style = _LineStyle.center;
      } else if (content.startsWith('[[B]]')) {
        content = content.substring(5);
        style = _LineStyle.bold;
      }

      final String trimmed = content.trim();
      if (trimmed.isEmpty) {
        continue;
      }

      if (dividerPattern.hasMatch(trimmed)) {
        writer.writeNormal(divider);
        continue;
      }

      if (style == _LineStyle.title) {
        for (final line in _wrap(trimmed)) {
          writer.writeTitle(line);
        }
        continue;
      }
      if (style == _LineStyle.centerBold) {
        for (final line in _wrap(trimmed)) {
          writer.writeCenterBold(line);
        }
        continue;
      }
      if (style == _LineStyle.center) {
        for (final line in _wrap(trimmed)) {
          writer.writeCenter(line);
        }
        continue;
      }

      final int leadingSpaces = content.length - content.trimLeft().length;
      final String indent = ' ' * min(2, leadingSpaces);
      final String leftTrimmed = content.trim();
      final Match? lrMatch = leftRightPattern.firstMatch(leftTrimmed);

      if (lrMatch != null) {
        final String lr = _leftRight(
          lrMatch.group(1)!.trimRight(),
          lrMatch.group(2)!.trimLeft(),
          indent: indent,
        );
        if (style == _LineStyle.bold) {
          writer.writeBold(lr);
        } else {
          writer.writeNormal(lr);
        }
      } else {
        for (final line in _wrap(leftTrimmed, indent: indent)) {
          if (style == _LineStyle.bold) {
            writer.writeBold(line);
          } else {
            writer.writeNormal(line);
          }
        }
      }
    }

    return writer.build();
  }
}

enum _LineStyle { normal, bold, center, centerBold, title }

class _EscPosStreamWriter {
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  int _align = 0;
  bool _bold = false;
  int _size = 0;

  _EscPosStreamWriter() {
    _buffer.add(const [
      0x1B, 0x40, // ESC @ : Reset printer
      0x1C, 0x2E, // FS .  : Cancel Chinese/Kanji mode
      0x1B, 0x74, 0x00, // ESC t 0 : PC437 single-byte ASCII
      0x1B, 0x4D, 0x00, // ESC M 0 : Font A (32 cols universal)
      0x1B, 0x33, 0x1A, // ESC 3 26 : Compact 26-dot line spacing
      0x1B, 0x61, 0x00, // Left align
      0x1B, 0x45, 0x00, // Bold OFF
      0x1D, 0x21, 0x00, // Normal size (1x1)
    ]);
  }

  void _writeLine(
    String line, {
    required int align,
    required bool bold,
    required int size,
  }) {
    if (_align != align) {
      _buffer.add([0x1B, 0x61, align]);
      _align = align;
    }
    if (_bold != bold) {
      _buffer.add([0x1B, 0x45, bold ? 0x01 : 0x00]);
      _bold = bold;
    }
    if (_size != size) {
      _buffer.add([0x1D, 0x21, size]);
      _size = size;
    }
    _buffer.add(ascii.encode(line));
    _buffer.addByte(0x0A);
  }

  void writeNormal(String line) =>
      _writeLine(line, align: 0, bold: false, size: 0x00);

  void writeBold(String line) =>
      _writeLine(line, align: 0, bold: true, size: 0x00);

  void writeCenter(String line) =>
      _writeLine(line, align: 1, bold: false, size: 0x00);

  void writeCenterBold(String line) =>
      _writeLine(line, align: 1, bold: true, size: 0x00);

  void writeTitle(String line) =>
      _writeLine(line, align: 1, bold: true, size: 0x01);

  Uint8List build() {
    _buffer.add(const [
      0x1B, 0x61, 0x00, // Reset left align
      0x1B, 0x45, 0x00, // Reset bold OFF
      0x1D, 0x21, 0x00, // Reset normal size
      0x1B, 0x32, // ESC 2 : Restore default line spacing
      0x1B, 0x64, 0x04, // ESC d 4 : Feed 4 lines cleanly past tear bar
    ]);
    return _buffer.takeBytes();
  }
}
