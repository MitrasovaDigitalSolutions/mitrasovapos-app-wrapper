import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mitrasovaposapp/main.dart';

void main() {
  test('MsdsPosApp widget can be instantiated', () {
    const app = MsdsPosApp();
    expect(app, isA<StatelessWidget>());
  });
}
