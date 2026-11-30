import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Lampiran Running Stock Sequential Logic Tests', () {
    test('DIKIRIM: Multiple children deducting same product chain sequentially', () {
      // Setup scenario from user:
      // Initial stock in master: 30
      // Child 1: #SA66, qty: 6
      // Child 2: #SA65, qty: 6
      // Total delta = -12. After transaction, DB stock = 18.
      final double currentDbStock = 18.0;
      final double totalDelta = -12.0;

      final double initialStock = currentDbStock - totalDelta; // 18 - (-12) = 30
      expect(initialStock, equals(30.0));

      final Map<String, double> runningStock = {'BRS-13': initialStock};
      final List<Map<String, dynamic>> simulatedMutations = [];

      final children = [
        {'invoiceNo': 'SA66', 'qty': 6.0},
        {'invoiceNo': 'SA65', 'qty': 6.0},
      ];

      final baseTime = DateTime(2026, 11, 30, 7, 46, 0);
      int mutationIdx = 0;

      for (var child in children) {
        final kInduk = 'BRS-13';
        final qty = child['qty'] as double;
        final stockBefore = runningStock[kInduk]!;
        final stockAfter = stockBefore - qty;
        runningStock[kInduk] = stockAfter;

        simulatedMutations.add({
          'invoiceNo': child['invoiceNo'],
          'qty': -qty,
          'stockBefore': stockBefore,
          'stockAfter': stockAfter,
          'timestamp': baseTime.add(Duration(milliseconds: mutationIdx * 50)),
        });
        mutationIdx++;
      }

      // Final stock matches DB stock
      expect(runningStock['BRS-13'], equals(18.0));

      // Check Child 1 (#SA66): 30 -> 24
      expect(simulatedMutations[0]['invoiceNo'], equals('SA66'));
      expect(simulatedMutations[0]['stockBefore'], equals(30.0));
      expect(simulatedMutations[0]['stockAfter'], equals(24.0));

      // Check Child 2 (#SA65): 24 -> 18
      expect(simulatedMutations[1]['invoiceNo'], equals('SA65'));
      expect(simulatedMutations[1]['stockBefore'], equals(24.0));
      expect(simulatedMutations[1]['stockAfter'], equals(18.0));

      // When displayed descending by timestamp (as in Mutasi Stok table):
      simulatedMutations.sort((a, b) => (b['timestamp'] as DateTime).compareTo(a['timestamp'] as DateTime));
      expect(simulatedMutations[0]['invoiceNo'], equals('SA65'));
      expect(simulatedMutations[0]['stockBefore'], equals(24.0));
      expect(simulatedMutations[0]['stockAfter'], equals(18.0));

      expect(simulatedMutations[1]['invoiceNo'], equals('SA66'));
      expect(simulatedMutations[1]['stockBefore'], equals(30.0));
      expect(simulatedMutations[1]['stockAfter'], equals(24.0));
    });

    test('PENDING (RETUR_STATUS): Multiple children restoring same product chain sequentially', () {
      // Setup scenario:
      // Initial stock in master: 18
      // Child 1: #SA66, qty: 6
      // Child 2: #SA65, qty: 6
      // Total delta = +12. After transaction, DB stock = 30.
      final double currentDbStock = 30.0;
      final double totalDelta = 12.0;

      final double initialStock = currentDbStock - totalDelta; // 30 - 12 = 18
      expect(initialStock, equals(18.0));

      final Map<String, double> runningStock = {'BRS-13': initialStock};
      final List<Map<String, dynamic>> simulatedMutations = [];

      final children = [
        {'invoiceNo': 'SA66', 'qty': 6.0},
        {'invoiceNo': 'SA65', 'qty': 6.0},
      ];

      final baseTime = DateTime(2026, 11, 30, 8, 0, 0);
      int mutationIdx = 0;

      for (var child in children) {
        final kInduk = 'BRS-13';
        final qty = child['qty'] as double;
        final stockBefore = runningStock[kInduk]!;
        final stockAfter = stockBefore + qty;
        runningStock[kInduk] = stockAfter;

        simulatedMutations.add({
          'invoiceNo': child['invoiceNo'],
          'qty': qty,
          'stockBefore': stockBefore,
          'stockAfter': stockAfter,
          'timestamp': baseTime.add(Duration(milliseconds: mutationIdx * 50)),
        });
        mutationIdx++;
      }

      // Final stock matches DB stock
      expect(runningStock['BRS-13'], equals(30.0));

      // Child 1 (#SA66): 18 -> 24
      expect(simulatedMutations[0]['invoiceNo'], equals('SA66'));
      expect(simulatedMutations[0]['stockBefore'], equals(18.0));
      expect(simulatedMutations[0]['stockAfter'], equals(24.0));

      // Child 2 (#SA65): 24 -> 30
      expect(simulatedMutations[1]['invoiceNo'], equals('SA65'));
      expect(simulatedMutations[1]['stockBefore'], equals(24.0));
      expect(simulatedMutations[1]['stockAfter'], equals(30.0));
    });
  });
}
