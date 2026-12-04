import 'package:flutter_test/flutter_test.dart';
import 'package:mitrasovaposapp/services/receipt_raster_renderer.dart';

int _totalBytes(List<List<int>> strips) {
  int total = 0;
  for (final s in strips) {
    total += s.length;
  }
  return total;
}

void _assertValidRasterStrips(
  List<List<int>> strips, {
  required int maxStripHeightLimit,
}) {
  expect(strips, isNotEmpty);

  int gsV0Count = 0;
  int darkBytesCount = 0;

  for (final strip in strips) {
    expect(strip, isNotEmpty);
    if (strip.length >= 3 && strip[0] == 0x1B && strip[1] == 0x4A) {
      // ESC J n blank skip
      expect(strip.length, 3);
      expect(strip[2], inInclusiveRange(1, 200));
      continue;
    }

    // GS v 0 m xL xH yL yH d1...dk
    expect(strip.length, greaterThan(8));
    expect(strip.sublist(0, 6), [0x1D, 0x76, 0x30, 0x00, 48, 0]);

    final int yL = strip[6];
    final int yH = strip[7];
    final int stripHeight = yL + (yH * 256);

    expect(
      stripHeight,
      inInclusiveRange(1, maxStripHeightLimit),
    );
    expect(strip.length, 8 + (stripHeight * 48));
    expect(strip.length, lessThanOrEqualTo(8 + (maxStripHeightLimit * 48)));

    gsV0Count++;
    for (int i = 8; i < strip.length; i++) {
      if (strip[i] != 0) {
        darkBytesCount++;
      }
    }
  }

  expect(gsV0Count, greaterThan(0));
  expect(darkBytesCount, greaterThan(0));
}

void main() {
  final Map<String, dynamic> sampleSalePayload = {
    'type': 'sale',
    'store_name': 'MSDS POS',
    'store_address': 'Jl. Sudirman No. 123, Jakarta',
    'store_phone': '0812-3456-7890',
    'is_offline': true,
    'cashier_name': 'Budi Kasir',
    'terminal': 'POS-01',
    'trx_number': 'TRX-20261204-0001',
    'date_formatted': '04/12/2026, 08.30',
    'member_display': 'Siti Aminah (MBR-009)',
    'items': [
      {
        'nama_produk': 'Paracetamol 500mg Strip 10 Tablet Generik',
        'qty': 3,
        'harga_satuan_formatted': 'Rp 5.000',
        'subtotal_formatted': 'Rp 15.000',
        'potongan_grosir_formatted': '-Rp 1.500',
      },
      {
        'nama_produk': 'Vitamin C 1000mg Botol',
        'qty': 1,
        'harga_satuan_formatted': 'Rp 35.000',
        'subtotal_formatted': 'Rp 35.000',
      },
    ],
    'compounded_items': [
      {
        'title': '[RACIKAN] Puyer Demam Anak (10 bungkus)',
        'signa': 'Signa: 3 x 1 bungkus sesudah makan',
        'bahan': 'Bahan: Paracetamol 500mg, CTM 4mg',
        'fees_formatted': 'Rp 3.000',
        'total_formatted': 'Rp 18.000',
      },
    ],
    'subtotal_formatted': 'Rp 68.000',
    'diskon_formatted': '- Rp 2.000',
    'diskon_grosir_formatted': '- Rp 1.500',
    'pajak_formatted': 'Rp 0',
    'total_formatted': 'Rp 64.500',
    'payment_rows': [
      {
        'label': 'Tunai:',
        'value': 'Rp 100.000',
        'bold': true,
      },
      {
        'label': 'Kembali:',
        'value': 'Rp 35.500',
        'bold': true,
      },
    ],
    'footer_lines': [
      'Terima Kasih Atas Kunjungan Anda',
      'Barang yang sudah dibeli',
      'tidak dapat ditukar/dikembalikan',
    ],
  };

  testWidgets(
    'renderPayloadToStrips renders sale receipt in SPP and compact BLE modes cleanly',
    (WidgetTester tester) async {
      final results = await tester.runAsync(() async {
        final sppStrips = await ReceiptRasterRenderer.renderPayloadToStrips(
          sampleSalePayload,
          compactBleMode: false,
        );
        final bleStrips = await ReceiptRasterRenderer.renderPayloadToStrips(
          sampleSalePayload,
          compactBleMode: true,
        );
        return (sppStrips, bleStrips);
      });

      final sppStrips = results!.$1;
      final bleStrips = results.$2;

      _assertValidRasterStrips(
        sppStrips,
        maxStripHeightLimit: ReceiptRasterRenderer.maxSppStripHeight,
      );
      _assertValidRasterStrips(
        bleStrips,
        maxStripHeightLimit: ReceiptRasterRenderer.maxStripHeight,
      );

      // Compact BLE mode aggressively skips white runs >= 4px via ESC J,
      // producing fewer total bytes than SPP continuous strips.
      expect(_totalBytes(bleStrips), lessThan(_totalBytes(sppStrips)));
    },
  );

  testWidgets(
    'renderPayloadToStrips renders structured deposit receipt into valid 384px GS v 0 strips',
    (WidgetTester tester) async {
      final strips = await tester.runAsync(() async {
        return ReceiptRasterRenderer.renderPayloadToStrips({
          'type': 'deposit',
          'store_name': 'MSDS POS',
          'store_address': 'Jl. Sudirman No. 123, Jakarta',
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
      });

      _assertValidRasterStrips(
        strips!,
        maxStripHeightLimit: ReceiptRasterRenderer.maxSppStripHeight,
      );
    },
  );

  testWidgets(
    'renderTaggedTextToStrips renders legacy tagged text into valid 384px GS v 0 strips',
    (WidgetTester tester) async {
      const legacyText = '''
[[TITLE]]MSDS POS
[[C]]Jl. Sudirman No. 123
--------------------------------
Kasir: Budi              POS-01
--------------------------------
Paracetamol 500mg
  2 x Rp 5.000          Rp 10.000
--------------------------------
[[TOTAL]]TOTAL:                Rp 10.000
--------------------------------
[[C]]Terima Kasih Atas Kunjungan Anda
''';

      final strips = await tester.runAsync(() async {
        return ReceiptRasterRenderer.renderTaggedTextToStrips(
          legacyText,
          compactBleMode: true,
        );
      });

      _assertValidRasterStrips(
        strips!,
        maxStripHeightLimit: ReceiptRasterRenderer.maxStripHeight,
      );
    },
  );
}
