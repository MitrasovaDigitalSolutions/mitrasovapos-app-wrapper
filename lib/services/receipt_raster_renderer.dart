import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class ReceiptRasterRenderer {
  static const int paperWidth = 384;
  static const int bytesPerRow = paperWidth ~/ 8; // 48
  static const double paddingX = 6.0;
  static const double contentWidth = paperWidth - (paddingX * 2); // 372.0
  static const int maxStripHeight = 24;
  static const int maxSppStripHeight = 96;
  static const int minBlankSkipRows = 8;
  static const int lumaThreshold = 175;

  static const Color _inkColor = Color(0xFF000000);
  static const Color _paperColor = Color(0xFFFFFFFF);

  static const TextStyle _titleStyle = TextStyle(
    color: _inkColor,
    fontSize: 23.0,
    fontWeight: FontWeight.w800,
    letterSpacing: 1.0,
    height: 1.25,
  );

  static const TextStyle _bodyStyle = TextStyle(
    color: _inkColor,
    fontSize: 18.5,
    fontWeight: FontWeight.w500,
    height: 1.28,
  );

  static const TextStyle _boldStyle = TextStyle(
    color: _inkColor,
    fontSize: 18.5,
    fontWeight: FontWeight.w700,
    height: 1.28,
  );

  static const TextStyle _grandTotalStyle = TextStyle(
    color: _inkColor,
    fontSize: 21.0,
    fontWeight: FontWeight.w800,
    height: 1.25,
  );

  static const TextStyle _subNoteStyle = TextStyle(
    color: _inkColor,
    fontSize: 16.0,
    fontWeight: FontWeight.w500,
    height: 1.25,
  );

  static const TextStyle _bahanStyle = TextStyle(
    color: _inkColor,
    fontSize: 15.0,
    fontWeight: FontWeight.w500,
    height: 1.25,
  );

  static const TextStyle _depositStoreStyle = TextStyle(
    color: _inkColor,
    fontSize: 22.0,
    fontWeight: FontWeight.w800,
    height: 1.25,
  );

  static const TextStyle _depositTitleStyle = TextStyle(
    color: _inkColor,
    fontSize: 24.0,
    fontWeight: FontWeight.w800,
    height: 1.25,
  );

  static const TextStyle _depositLabelStyle = TextStyle(
    color: _inkColor,
    fontSize: 19.0,
    fontWeight: FontWeight.w700,
    height: 1.25,
  );

  static const TextStyle _depositAmountStyle = TextStyle(
    color: _inkColor,
    fontSize: 30.0,
    fontWeight: FontWeight.w800,
    height: 1.2,
  );

  static Future<List<List<int>>> renderPayloadToStrips(
    Map<String, dynamic> payload, {
    bool compactBleMode = false,
  }) async {
    final String type = payload['type']?.toString() ?? 'sale';
    if (type == 'deposit') {
      return _renderDepositPayload(
        payload,
        compactBleMode: compactBleMode,
      );
    }
    return _renderSalePayload(
      payload,
      compactBleMode: compactBleMode,
    );
  }

  static Future<List<List<int>>> _renderSalePayload(
    Map<String, dynamic> payload, {
    bool compactBleMode = false,
  }) async {
    final builder = _ReceiptCanvasBuilder();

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
    builder.addSpace(10.0);
    builder.addText(
      storeName.toUpperCase(),
      style: _titleStyle,
      textAlign: TextAlign.center,
      bottomMargin: 3.0,
    );
    if (storeAddress != null) {
      builder.addText(
        storeAddress,
        style: _bodyStyle,
        textAlign: TextAlign.center,
        bottomMargin: 2.0,
      );
    }
    if (storePhone != null) {
      builder.addText(
        'TELP: $storePhone',
        style: _boldStyle,
        textAlign: TextAlign.center,
        bottomMargin: 4.0,
      );
    }

    builder.addDashedHr();

    // Offline Banner
    if (isOffline) {
      builder.addBoxedBanner(
        const ['*** OFFLINE DRAFT ***', 'BELUM DISINKRONISASI'],
        style: _boldStyle,
      );
    }

    // Transaction Meta
    builder.addLeftRight(
      left: 'Kasir: $cashierName',
      right: terminal,
      leftStyle: _bodyStyle,
      rightStyle: _bodyStyle,
      bottomMargin: 2.0,
    );
    builder.addLeftRight(
      left: trxNumber,
      right: dateFormatted,
      leftStyle: _bodyStyle,
      rightStyle: _bodyStyle,
      bottomMargin: 2.0,
    );
    if (memberDisplay != null) {
      builder.addLeftRight(
        left: 'Member:',
        right: memberDisplay,
        leftStyle: _boldStyle,
        rightStyle: _boldStyle,
        bottomMargin: 2.0,
      );
    }

    builder.addDashedHr();

    // Items
    final dynamic rawItems = payload['items'];
    if (rawItems is List) {
      for (final rawItem in rawItems) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        final String productName = _cleanText(item['nama_produk'], '-');
        final String qtyText = item['qty']?.toString() ?? '0';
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

        builder.addText(
          productName,
          style: _bodyStyle,
          maxLines: 2,
          ellipsis: '...',
          bottomMargin: 2.0,
        );

        builder.addLeftRight(
          leftSpan: TextSpan(
            children: [
              TextSpan(text: '$qtyText x ', style: _boldStyle),
              TextSpan(text: unitPrice, style: _bodyStyle),
            ],
          ),
          right: itemSubtotal,
          rightStyle: _bodyStyle,
          indentLeft: 26.0,
          bottomMargin: wholesaleDiscount != null ? 2.0 : 7.0,
        );

        if (wholesaleDiscount != null) {
          builder.addLeftRight(
            left: '*Potongan Grosir :',
            right: wholesaleDiscount,
            leftStyle: _boldStyle,
            rightStyle: _boldStyle,
            indentLeft: 10.0,
            bottomMargin: 7.0,
          );
        }
      }
    }

    // Compounded Items (Racikan)
    final dynamic rawCompounded = payload['compounded_items'];
    if (rawCompounded is List) {
      for (final rawComp in rawCompounded) {
        if (rawComp is! Map) continue;
        final comp = Map<String, dynamic>.from(rawComp);
        final String title = _cleanText(comp['title'], '[RACIKAN]');
        final String? signa = _optionalText(comp['signa']);
        final String? bahan = _optionalText(comp['bahan']);
        final String fees = _cleanText(comp['fees_formatted'], 'Rp 0');
        final String totalRacikan = _cleanText(comp['total_formatted'], 'Rp 0');

        builder.addText(
          title,
          style: _boldStyle,
          maxLines: 2,
          ellipsis: '...',
          bottomMargin: 2.0,
        );
        if (signa != null) {
          builder.addText(
            signa,
            style: _subNoteStyle,
            indentLeft: 10.0,
            bottomMargin: 2.0,
          );
        }
        if (bahan != null) {
          builder.addText(
            bahan,
            style: _bahanStyle,
            indentLeft: 10.0,
            bottomMargin: 2.0,
          );
        }
        builder.addLeftRight(
          left: 'Tuslah & Embalase',
          right: fees,
          leftStyle: _subNoteStyle,
          rightStyle: _bodyStyle,
          indentLeft: 10.0,
          bottomMargin: 2.0,
        );
        builder.addLeftRight(
          left: 'Total Racikan',
          right: totalRacikan,
          leftStyle: _boldStyle,
          rightStyle: _boldStyle,
          indentLeft: 10.0,
          bottomMargin: 7.0,
        );
      }
    }

    builder.addDashedHr();

    // Totals
    builder.addLeftRight(
      left: 'Subtotal:',
      right: _cleanText(payload['subtotal_formatted'], 'Rp 0'),
      leftStyle: _bodyStyle,
      rightStyle: _bodyStyle,
      bottomMargin: 2.0,
    );

    final String? diskon = _optionalText(payload['diskon_formatted']);
    if (diskon != null) {
      builder.addLeftRight(
        left: 'Diskon:',
        right: diskon,
        leftStyle: _bodyStyle,
        rightStyle: _bodyStyle,
        bottomMargin: 2.0,
      );
    }

    final String? diskonGrosir = _optionalText(
      payload['diskon_grosir_formatted'],
    );
    if (diskonGrosir != null) {
      builder.addLeftRight(
        left: 'Diskon Grosir:',
        right: diskonGrosir,
        leftStyle: _bodyStyle,
        rightStyle: _bodyStyle,
        bottomMargin: 2.0,
      );
    }

    final String? pajak = _optionalText(payload['pajak_formatted']);
    if (pajak != null) {
      builder.addLeftRight(
        left: 'Pajak:',
        right: pajak,
        leftStyle: _bodyStyle,
        rightStyle: _bodyStyle,
        bottomMargin: 2.0,
      );
    }

    builder.addDottedHr(verticalMargin: 4.0);
    builder.addLeftRight(
      left: 'TOTAL:',
      right: _cleanText(payload['total_formatted'], 'Rp 0'),
      leftStyle: _grandTotalStyle,
      rightStyle: _grandTotalStyle,
      bottomMargin: 2.0,
    );

    builder.addDashedHr();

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

        final TextStyle style = isSubNote
            ? _subNoteStyle
            : (isBold ? _boldStyle : _bodyStyle);

        builder.addLeftRight(
          left: label,
          right: value,
          leftStyle: style,
          rightStyle: style,
          indentLeft: isSubNote ? 10.0 : 0.0,
          bottomMargin: 2.0,
        );
      }
    }

    builder.addDashedHr();

    // Footer
    builder.addSpace(4.0);
    final dynamic rawFooter = payload['footer_lines'];
    final List<String> footerLines = rawFooter is List
        ? rawFooter
            .map((e) => e.toString().replaceAll('\u00A0', ' ').trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : const [
            'Terima Kasih Atas Kunjungan Anda',
            'Barang yang sudah dibeli',
            'tidak dapat ditukar/dikembalikan',
          ];

    for (final line in footerLines) {
      builder.addText(
        line,
        style: _bodyStyle,
        textAlign: TextAlign.center,
        bottomMargin: 2.0,
      );
    }

    return builder.buildStrips(compactBleMode: compactBleMode);
  }

  static Future<List<List<int>>> _renderDepositPayload(
    Map<String, dynamic> payload, {
    bool compactBleMode = false,
  }) async {
    final builder = _ReceiptCanvasBuilder();

    final String storeName = _cleanText(payload['store_name'], 'MSDS POS');
    final String? storeAddress = _optionalText(payload['store_address']);
    final String title = _cleanText(payload['title'], 'STRUK SETORAN KASIR');
    final String waktu = _cleanText(payload['waktu_formatted'], '-');
    final String cashier = _cleanText(payload['cashier_name'], 'Kasir');
    final String footer = _cleanText(payload['footer'], 'Selamat Istirahat');

    builder.addSpace(10.0);
    builder.addText(
      storeName,
      style: _depositStoreStyle,
      textAlign: TextAlign.center,
      bottomMargin: 3.0,
    );
    if (storeAddress != null) {
      builder.addText(
        storeAddress,
        style: _bodyStyle,
        textAlign: TextAlign.center,
        bottomMargin: 4.0,
      );
    }

    builder.addSpace(4.0);
    builder.addText(
      title,
      style: _depositTitleStyle,
      textAlign: TextAlign.center,
      bottomMargin: 6.0,
    );

    builder.addDashedHr(verticalMargin: 8.0);

    builder.addLeftRight(
      left: 'Waktu',
      right: waktu,
      leftStyle: _bodyStyle,
      rightStyle: _bodyStyle,
      indentLeft: 6.0,
      bottomMargin: 4.0,
    );
    builder.addLeftRight(
      left: 'Kasir',
      right: cashier,
      leftStyle: _bodyStyle,
      rightStyle: _bodyStyle,
      indentLeft: 6.0,
      bottomMargin: 4.0,
    );

    builder.addDashedHr(verticalMargin: 8.0);

    final dynamic rawSections = payload['sections'];
    if (rawSections is List) {
      for (final rawSection in rawSections) {
        if (rawSection is! Map) continue;
        final sec = Map<String, dynamic>.from(rawSection);
        final String label = _cleanText(sec['label'], '');
        final String amount = _cleanText(sec['amount_formatted'], 'Rp 0');

        builder.addSpace(6.0);
        builder.addText(
          label,
          style: _depositLabelStyle,
          textAlign: TextAlign.center,
          bottomMargin: 4.0,
        );
        builder.addText(
          amount,
          style: _depositAmountStyle,
          textAlign: TextAlign.center,
          bottomMargin: 6.0,
        );
        builder.addDashedHr(verticalMargin: 8.0);
      }
    }

    builder.addSpace(4.0);
    builder.addText(
      footer,
      style: _bodyStyle,
      textAlign: TextAlign.center,
      bottomMargin: 6.0,
    );

    return builder.buildStrips(compactBleMode: compactBleMode);
  }

  static Future<List<List<int>>> renderTaggedTextToStrips(
    String text, {
    bool compactBleMode = false,
  }) async {
    final builder = _ReceiptCanvasBuilder();
    builder.addSpace(8.0);

    final normalized = text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00A0', ' ')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2014', '-');

    final RegExp dividerPattern = RegExp(r'^[-=]{10,}$');
    final RegExp leftRightPattern = RegExp(r'^(.+?)\s{2,}(.+)$');

    for (final rawLine in normalized.split('\n')) {
      String content = rawLine;
      TextAlign align = TextAlign.left;
      TextStyle style = _bodyStyle;
      bool isTotal = false;

      if (content.startsWith('[[TITLE]]')) {
        content = content.substring(9);
        align = TextAlign.center;
        style = _titleStyle;
      } else if (content.startsWith('[[TOTAL]]')) {
        content = content.substring(9);
        style = _grandTotalStyle;
        isTotal = true;
      } else if (content.startsWith('[[CB]]')) {
        content = content.substring(6);
        align = TextAlign.center;
        style = _boldStyle;
      } else if (content.startsWith('[[C]]')) {
        content = content.substring(5);
        align = TextAlign.center;
        style = _bodyStyle;
      } else if (content.startsWith('[[B]]')) {
        content = content.substring(5);
        style = _boldStyle;
      }

      final String trimmed = content.trim();
      if (trimmed.isEmpty) {
        builder.addSpace(6.0);
        continue;
      }

      if (dividerPattern.hasMatch(trimmed)) {
        builder.addDashedHr();
        continue;
      }

      if (isTotal) {
        builder.addDottedHr(verticalMargin: 4.0);
      }

      if (align == TextAlign.center) {
        builder.addText(
          trimmed,
          style: style,
          textAlign: TextAlign.center,
          bottomMargin: 3.0,
        );
        continue;
      }

      final int leadingSpaces = content.length - content.trimLeft().length;
      final double indentLeft = min(26.0, leadingSpaces * 10.0);
      final String leftTrimmed = content.trimLeft().trimRight();
      final Match? lrMatch = leftRightPattern.firstMatch(leftTrimmed);

      if (lrMatch != null) {
        builder.addLeftRight(
          left: lrMatch.group(1)!.trimRight(),
          right: lrMatch.group(2)!.trimLeft(),
          leftStyle: style,
          rightStyle: style,
          indentLeft: indentLeft,
          bottomMargin: 3.0,
        );
      } else {
        builder.addText(
          leftTrimmed,
          style: style,
          indentLeft: indentLeft,
          bottomMargin: 3.0,
        );
      }
    }

    return builder.buildStrips(compactBleMode: compactBleMode);
  }

  static String _cleanText(dynamic value, String fallback) {
    if (value == null) return fallback;
    final str = value.toString().replaceAll('\u00A0', ' ').trim();
    return str.isEmpty ? fallback : str;
  }

  static String? _optionalText(dynamic value) {
    if (value == null) return null;
    final str = value.toString().replaceAll('\u00A0', ' ').trim();
    return str.isEmpty ? null : str;
  }

  static List<List<int>> encodeRgbaToStrips(
    Uint8List rgbaBytes,
    int width,
    int height, {
    bool compactBleMode = false,
  }) {
    final int stripLimit = compactBleMode ? maxStripHeight : maxSppStripHeight;
    final int blankSkipLimit = compactBleMode ? 4 : 24;
    final int rowBytes = (width + 7) ~/ 8;
    final Uint8List monoRows = Uint8List(height * rowBytes);
    final List<bool> rowHasInk = List<bool>.filled(height, false);

    for (int y = 0; y < height; y++) {
      bool anyInk = false;
      final int rowByteBase = y * rowBytes;
      final int rgbaRowBase = y * width * 4;

      for (int byteX = 0; byteX < rowBytes; byteX++) {
        int packed = 0;
        for (int bit = 0; bit < 8; bit++) {
          final int pxX = (byteX * 8) + bit;
          if (pxX < width) {
            final int pOffset = rgbaRowBase + (pxX * 4);
            final int r = rgbaBytes[pOffset];
            final int g = rgbaBytes[pOffset + 1];
            final int b = rgbaBytes[pOffset + 2];
            final int luma = (299 * r + 587 * g + 114 * b) ~/ 1000;
            if (luma < lumaThreshold) {
              packed |= (1 << (7 - bit));
              anyInk = true;
            }
          }
        }
        monoRows[rowByteBase + byteX] = packed;
      }
      rowHasInk[y] = anyInk;
    }

    // Trim trailing white rows
    int lastInkRow = -1;
    for (int y = height - 1; y >= 0; y--) {
      if (rowHasInk[y]) {
        lastInkRow = y;
        break;
      }
    }
    if (lastInkRow < 0) {
      return const [];
    }

    final int effectiveHeight = lastInkRow + 1;
    final List<List<int>> strips = [];
    int y = 0;

    while (y < effectiveHeight) {
      if (!rowHasInk[y]) {
        int whiteRun = 0;
        while (y + whiteRun < effectiveHeight && !rowHasInk[y + whiteRun]) {
          whiteRun++;
        }
        if (whiteRun >= blankSkipLimit) {
          int remaining = whiteRun;
          while (remaining > 0) {
            final int feedDots = min(200, remaining);
            strips.add([0x1B, 0x4A, feedDots]); // ESC J n
            remaining -= feedDots;
          }
          y += whiteRun;
          continue;
        }
      }

      // Emit a raster strip up to stripLimit, ending early if a long blank gap starts
      int stripHeight = 0;
      while (stripHeight < stripLimit && y + stripHeight < effectiveHeight) {
        if (!rowHasInk[y + stripHeight]) {
          int aheadWhite = 0;
          while (y + stripHeight + aheadWhite < effectiveHeight &&
              !rowHasInk[y + stripHeight + aheadWhite]) {
            aheadWhite++;
          }
          if (aheadWhite >= blankSkipLimit && stripHeight > 0) {
            break;
          }
        }
        stripHeight++;
      }

      if (stripHeight <= 0) {
        stripHeight = 1;
      }

      final int xL = rowBytes % 256;
      final int xH = rowBytes ~/ 256;
      final int yL = stripHeight % 256;
      final int yH = stripHeight ~/ 256;

      final List<int> strip = List<int>.filled(
        8 + (stripHeight * rowBytes),
        0,
      );
      strip[0] = 0x1D;
      strip[1] = 0x76;
      strip[2] = 0x30;
      strip[3] = 0x00;
      strip[4] = xL;
      strip[5] = xH;
      strip[6] = yL;
      strip[7] = yH;

      final int srcStart = y * rowBytes;
      final int srcLen = stripHeight * rowBytes;
      strip.setRange(8, 8 + srcLen, monoRows, srcStart);
      strips.add(strip);

      y += stripHeight;
    }

    return strips;
  }
}

class _ReceiptCanvasBuilder {
  final List<void Function(Canvas)> _ops = [];
  double _y = 4.0;

  void addSpace(double height) {
    _y += height;
  }

  void addText(
    String text, {
    required TextStyle style,
    TextAlign textAlign = TextAlign.left,
    double indentLeft = 0.0,
    int? maxLines,
    String? ellipsis,
    double bottomMargin = 2.0,
  }) {
    final double availW = max(
      40.0,
      ReceiptRasterRenderer.contentWidth - indentLeft,
    );
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: textAlign,
      textDirection: TextDirection.ltr,
      maxLines: maxLines,
      ellipsis: ellipsis,
    );

    if (textAlign == TextAlign.center) {
      tp.layout(minWidth: availW, maxWidth: availW);
    } else {
      tp.layout(maxWidth: availW);
    }

    final Offset offset = Offset(
      ReceiptRasterRenderer.paddingX + indentLeft,
      _y,
    );
    _ops.add((canvas) => tp.paint(canvas, offset));
    _y += tp.height + bottomMargin;
  }

  void addLeftRight({
    String? left,
    InlineSpan? leftSpan,
    required String right,
    TextStyle? leftStyle,
    required TextStyle rightStyle,
    double indentLeft = 0.0,
    double bottomMargin = 2.0,
    bool wrapLeft = false,
  }) {
    final double availW = max(
      60.0,
      ReceiptRasterRenderer.contentWidth - indentLeft,
    );

    final rightTp = TextPainter(
      text: TextSpan(text: right, style: rightStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    rightTp.layout(maxWidth: availW * 0.65);

    final double leftMaxW = max(40.0, availW - rightTp.width - 8.0);
    final leftTp = TextPainter(
      text: leftSpan ?? TextSpan(text: left ?? '', style: leftStyle),
      textDirection: TextDirection.ltr,
      maxLines: wrapLeft ? null : 1,
      ellipsis: wrapLeft ? null : '...',
    );
    leftTp.layout(maxWidth: leftMaxW);

    final double rowHeight = max(leftTp.height, rightTp.height);
    final double startY = _y;
    final Offset leftOffset = Offset(
      ReceiptRasterRenderer.paddingX + indentLeft,
      startY,
    );
    final Offset rightOffset = Offset(
      ReceiptRasterRenderer.paperWidth -
          ReceiptRasterRenderer.paddingX -
          rightTp.width,
      startY,
    );

    _ops.add((canvas) {
      leftTp.paint(canvas, leftOffset);
      rightTp.paint(canvas, rightOffset);
    });

    _y += rowHeight + bottomMargin;
  }

  void addDashedHr({
    double verticalMargin = 7.0,
    double thickness = 2.0,
    double dashWidth = 6.0,
    double gapWidth = 4.0,
  }) {
    _addPatternRule(
      verticalMargin: verticalMargin,
      thickness: thickness,
      dashWidth: dashWidth,
      gapWidth: gapWidth,
    );
  }

  void addDottedHr({
    double verticalMargin = 4.0,
    double thickness = 2.0,
    double dotSize = 2.0,
    double gapWidth = 3.0,
  }) {
    _addPatternRule(
      verticalMargin: verticalMargin,
      thickness: thickness,
      dashWidth: dotSize,
      gapWidth: gapWidth,
    );
  }

  void _addPatternRule({
    required double verticalMargin,
    required double thickness,
    required double dashWidth,
    required double gapWidth,
  }) {
    _y += verticalMargin;
    final double lineY = _y + (thickness / 2.0);
    final double startX = ReceiptRasterRenderer.paddingX;
    final double endX =
        ReceiptRasterRenderer.paperWidth - ReceiptRasterRenderer.paddingX;

    _ops.add((canvas) {
      final paint = Paint()
        ..color = ReceiptRasterRenderer._inkColor
        ..strokeWidth = thickness
        ..isAntiAlias = false;

      double x = startX;
      while (x < endX) {
        final double nextX = min(x + dashWidth, endX);
        canvas.drawLine(Offset(x, lineY), Offset(nextX, lineY), paint);
        x += dashWidth + gapWidth;
      }
    });

    _y += thickness + verticalMargin;
  }

  void addBoxedBanner(
    List<String> lines, {
    required TextStyle style,
    double verticalMargin = 6.0,
    double boxPadding = 6.0,
  }) {
    _y += verticalMargin;
    final double boxLeft = ReceiptRasterRenderer.paddingX;
    final double boxWidth = ReceiptRasterRenderer.contentWidth;
    final double innerWidth = boxWidth - (boxPadding * 2);

    final List<TextPainter> painters = [];
    double textHeight = 0.0;
    for (int i = 0; i < lines.length; i++) {
      final tp = TextPainter(
        text: TextSpan(text: lines[i], style: style),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      );
      tp.layout(minWidth: innerWidth, maxWidth: innerWidth);
      painters.add(tp);
      textHeight += tp.height;
      if (i < lines.length - 1) {
        textHeight += 2.0;
      }
    }

    final double boxTop = _y;
    final double boxHeight = textHeight + (boxPadding * 2);

    _ops.add((canvas) {
      final borderPaint = Paint()
        ..color = ReceiptRasterRenderer._inkColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..isAntiAlias = false;

      canvas.drawRect(
        Rect.fromLTWH(boxLeft, boxTop, boxWidth, boxHeight),
        borderPaint,
      );

      double lineY = boxTop + boxPadding;
      for (final tp in painters) {
        tp.paint(canvas, Offset(boxLeft + boxPadding, lineY));
        lineY += tp.height + 2.0;
      }
    });

    _y += boxHeight + verticalMargin;
  }

  Future<List<List<int>>> buildStrips({bool compactBleMode = false}) async {
    final int totalHeight = max(1, (_y + 4.0).ceil());
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(
      recorder,
      Rect.fromLTWH(
        0,
        0,
        ReceiptRasterRenderer.paperWidth.toDouble(),
        totalHeight.toDouble(),
      ),
    );

    canvas.drawRect(
      Rect.fromLTWH(
        0,
        0,
        ReceiptRasterRenderer.paperWidth.toDouble(),
        totalHeight.toDouble(),
      ),
      Paint()..color = ReceiptRasterRenderer._paperColor,
    );

    for (final op in _ops) {
      op(canvas);
    }

    final ui.Picture picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(
        ReceiptRasterRenderer.paperWidth,
        totalHeight,
      );
      final ByteData? byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) {
        return const [];
      }

      return ReceiptRasterRenderer.encodeRgbaToStrips(
        byteData.buffer.asUint8List(),
        ReceiptRasterRenderer.paperWidth,
        totalHeight,
        compactBleMode: compactBleMode,
      );
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }
}
