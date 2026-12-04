import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mitrasovaposapp/main.dart';
import 'package:mitrasovaposapp/services/ble_printer_service.dart';

void main() {
  test('MsdsPosApp widget can be instantiated', () {
    const app = MsdsPosApp();
    expect(app, isA<StatelessWidget>());
  });

  test('normalizePrintableText strips formatting tags cleanly for 3237315 printer', () {
    const raw =
        '[[TITLE]]MSDS POS\n'
        '[[C]]Jl. Sudirman\u00A0No. 1\n'
        '[[CB]]TELP: 0812\n'
        '[[B]]Member:            Siti\n'
        '[[TOTAL]]TOTAL:          Rp 50.000\n'
        'Ambroxol 30mg Tablet';

    final normalized = BlePrinterService.normalizePrintableText(raw);
    final lines = normalized.split('\n');

    expect(lines[0], '            MSDS POS');
    expect(lines[1], '       Jl. Sudirman No. 1');
    expect(lines[2], '           TELP: 0812');
    expect(lines[3], 'Member:            Siti');
    expect(lines[4], 'TOTAL:          Rp 50.000');
    expect(lines[5], 'Ambroxol 30mg Tablet');
  });
}
