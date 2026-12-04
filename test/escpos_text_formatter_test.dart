import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mitrasovaposapp/services/escpos_text_formatter.dart';

List<String> _extractPrintableLines(Uint8List bytes) {
  final List<int> filtered = [];
  int i = 0;
  while (i < bytes.length) {
    final int b = bytes[i];
    if (b == 0x1B) {
      // ESC sequence: 2 bytes or 3 bytes for ESC t/M/3/a/E/d
      if (i + 1 < bytes.length) {
        final int cmd = bytes[i + 1];
        if (cmd == 0x40 || cmd == 0x32) {
          i += 2;
          continue;
        }
        i += 3;
        continue;
      }
    } else if (b == 0x1C || b == 0x1D) {
      // FS . (2 bytes) or GS ! n (3 bytes)
      if (b == 0x1C) {
        i += 2;
        continue;
      }
      i += 3;
      continue;
    }

    if (b == 0x0A || (b >= 0x20 && b <= 0x7E)) {
      filtered.add(b);
    }
    i++;
  }

  return ascii
      .decode(filtered)
      .split('\n')
      .where((l) => l.isNotEmpty)
      .toList();
}

void main() {
  test('formatPayload produces 7-bit pure ASCII <= 32-col sale receipt', () {
    final bytes = EscPosTextFormatter.formatPayload({
      'type': 'sale',
      'store_name': 'MSDS POS',
      'store_address': 'Jl. Sudirman No. 123, Jakarta Pusat',
      'store_phone': '0812-3456-7890',
      'is_offline': true,
      'cashier_name': 'Budi Kasir',
      'terminal': 'POS-01',
      'trx_number': 'TRX-20261204-JMUR3',
      'date_formatted': '04/12/2026, 09.16',
      'member_display': 'Siti Aminah (MBR-009)',
      'items': [
        {
          'nama_produk': 'Ambroxol 30mg Tablet Strip',
          'qty': 2,
          'harga_satuan_formatted': 'Rp 5.000',
          'subtotal_formatted': 'Rp 10.000',
          'potongan_grosir_formatted': '-Rp 1.000',
        },
      ],
      'compounded_items': [
        {
          'title': '[RACIKAN] Puyer Demam Anak',
          'qty_label': '10 bungkus',
          'signa': 'Signa: 3 x 1 bungkus sesudah makan',
          'total_formatted': 'Rp 18.000',
        },
      ],
      'subtotal_formatted': 'Rp 28.000',
      'diskon_formatted': '- Rp 1.000',
      'pajak_formatted': 'Rp 0',
      'total_formatted': 'Rp 27.000',
      'payment_rows': [
        {'label': 'Tunai:', 'value': 'Rp 50.000', 'bold': true},
        {'label': 'Kembali:', 'value': 'Rp 23.000', 'bold': true},
      ],
      'footer_lines': [
        'Terima Kasih Atas Kunjungan Anda',
        'Barang yang sudah dibeli',
        'tidak dapat ditukar/dikembalikan',
      ],
    });

    expect(bytes.sublist(0, 4), [0x1B, 0x40, 0x1C, 0x2E]);
    expect(bytes.length, lessThan(1200));

    // Strictly 7-bit bytes so GBK multi-byte Chinese glyphs cannot form
    for (final b in bytes) {
      expect(b, lessThanOrEqualTo(0x7F));
    }

    final lines = _extractPrintableLines(bytes);
    for (final line in lines) {
      expect(
        line.length,
        lessThanOrEqualTo(EscPosTextFormatter.cols),
        reason: 'Line exceeded 32 cols: "$line"',
      );
    }

    final fullText = lines.join('\n');
    expect(fullText, contains('[RACIKAN] Puyer Demam Anak'));
    expect(fullText, contains('10 bungkus'));
    expect(fullText, contains('Signa: 3 x 1 bungkus'));
    expect(fullText, isNot(contains('Bahan:')));
    expect(fullText, isNot(contains('Tuslah')));
  });

  test('formatPayload produces 7-bit pure ASCII <= 32-col deposit slip', () {
    final bytes = EscPosTextFormatter.formatPayload({
      'type': 'deposit',
      'store_name': 'MSDS POS',
      'store_address': 'Jl. Sudirman No. 123',
      'title': 'STRUK SETORAN KASIR',
      'waktu_formatted': '04/12/2026, 21.00',
      'cashier_name': 'Budi Kasir',
      'sections': [
        {'label': 'SALDO AWAL', 'amount_formatted': 'Rp 200.000'},
        {'label': 'PENDAPATAN', 'amount_formatted': 'Rp 1.450.000'},
        {'label': 'TOTAL SETORAN', 'amount_formatted': 'Rp 1.650.000'},
      ],
      'footer': 'Selamat Istirahat',
    });

    expect(bytes.length, lessThan(800));
    for (final b in bytes) {
      expect(b, lessThanOrEqualTo(0x7F));
    }

    final lines = _extractPrintableLines(bytes);
    for (final line in lines) {
      expect(line.length, lessThanOrEqualTo(EscPosTextFormatter.cols));
    }

    final fullText = lines.join('\n');
    expect(fullText, contains('STRUK SETORAN KASIR'));
    expect(fullText, contains('SALDO AWAL'));
    expect(fullText, contains('TOTAL SETORAN'));
  });

  test('formatTaggedText sanitizes non-ASCII chars and respects 32 cols', () {
    const raw = '''
[[TITLE]]MSDS\u00A0POS \u2014 APOTEK
[[C]]Jl. Sudirman No. 123\u2026
----------------------------------------
Kasir: Budi\u2019s Store        POS-01
[[TOTAL]]TOTAL:                Rp 50.000
[[C]]Terima Kasih \u2665
''';

    final bytes = EscPosTextFormatter.formatTaggedText(raw);
    for (final b in bytes) {
      expect(b, lessThanOrEqualTo(0x7F));
    }

    final lines = _extractPrintableLines(bytes);
    for (final line in lines) {
      expect(line.length, lessThanOrEqualTo(EscPosTextFormatter.cols));
    }
  });
}
