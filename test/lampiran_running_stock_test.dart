import 'package:flutter_test/flutter_test.dart';

int compareInvoiceNumbers(String a, String b) {
  final cleanA = a.replaceAll('#', '').trim().toUpperCase();
  final cleanB = b.replaceAll('#', '').trim().toUpperCase();
  final reg = RegExp(r'^([A-Z]*)(\d+)?(.*)$');
  final matchA = reg.firstMatch(cleanA);
  final matchB = reg.firstMatch(cleanB);
  if (matchA != null && matchB != null) {
    final prefixA = matchA.group(1) ?? '';
    final prefixB = matchB.group(1) ?? '';
    if (prefixA != prefixB) return prefixA.compareTo(prefixB);
    final numA = int.tryParse(matchA.group(2) ?? '');
    final numB = int.tryParse(matchB.group(2) ?? '');
    if (numA != null && numB != null && numA != numB) {
      return numA.compareTo(numB);
    }
  }
  return cleanA.compareTo(cleanB);
}

void main() {
  group('Invoice Number Natural Sorting Tests', () {
    test('Correctly sorts invoice numbers naturally', () {
      expect(compareInvoiceNumbers('SA65', 'SA66'), lessThan(0));
      expect(compareInvoiceNumbers('SA66', 'SA65'), greaterThan(0));
      expect(compareInvoiceNumbers('#SA65', '#SA66'), lessThan(0));
      expect(compareInvoiceNumbers('SA9', 'SA10'), lessThan(0));
      expect(compareInvoiceNumbers('625', '634'), lessThan(0));

      final list = ['SA66', 'SA65', 'SA10', 'SA9'];
      list.sort(compareInvoiceNumbers);
      expect(list, equals(['SA9', 'SA10', 'SA65', 'SA66']));
    });
  });

  group('Lampiran Running Stock Sequential Logic Tests', () {
    test('DIKIRIM: Multiple children deducting same product chain sequentially with SA65 first', () {
      // Setup scenario from user:
      // Initial stock in master: 30
      // Child invoices in raw order: SA66, SA65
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

      // Sort children by natural invoice number so SA65 is processed BEFORE SA66
      children.sort((a, b) => compareInvoiceNumbers(a['invoiceNo'] as String, b['invoiceNo'] as String));
      expect(children[0]['invoiceNo'], equals('SA65'));
      expect(children[1]['invoiceNo'], equals('SA66'));

      final baseTime = DateTime(2026, 11, 30, 8, 7, 0);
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

      // Check Child 1 (#SA65, awal/bawah): 30 -> 24
      expect(simulatedMutations[0]['invoiceNo'], equals('SA65'));
      expect(simulatedMutations[0]['stockBefore'], equals(30.0));
      expect(simulatedMutations[0]['stockAfter'], equals(24.0));

      // Check Child 2 (#SA66, atas/terbaru): 24 -> 18
      expect(simulatedMutations[1]['invoiceNo'], equals('SA66'));
      expect(simulatedMutations[1]['stockBefore'], equals(24.0));
      expect(simulatedMutations[1]['stockAfter'], equals(18.0));

      // When displayed descending by timestamp (as in Mutasi Stok table):
      simulatedMutations.sort((a, b) => (b['timestamp'] as DateTime).compareTo(a['timestamp'] as DateTime));
      
      // Baris 1 (paling atas/terbaru): SA66 (24 -> 18)
      expect(simulatedMutations[0]['invoiceNo'], equals('SA66'));
      expect(simulatedMutations[0]['stockBefore'], equals(24.0));
      expect(simulatedMutations[0]['stockAfter'], equals(18.0));

      // Baris 2 (paling bawah/awal): SA65 (30 -> 24)
      expect(simulatedMutations[1]['invoiceNo'], equals('SA65'));
      expect(simulatedMutations[1]['stockBefore'], equals(30.0));
      expect(simulatedMutations[1]['stockAfter'], equals(24.0));
    });

    test('PENDING (RETUR_STATUS): Multiple children restoring same product chain sequentially', () {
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

      // Sort children by natural invoice number so SA65 is processed BEFORE SA66
      children.sort((a, b) => compareInvoiceNumbers(a['invoiceNo'] as String, b['invoiceNo'] as String));

      final baseTime = DateTime(2026, 11, 30, 8, 10, 0);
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

      // Child 1 (#SA65): 18 -> 24
      expect(simulatedMutations[0]['invoiceNo'], equals('SA65'));
      expect(simulatedMutations[0]['stockBefore'], equals(18.0));
      expect(simulatedMutations[0]['stockAfter'], equals(24.0));

      // Child 2 (#SA66): 24 -> 30
      expect(simulatedMutations[1]['invoiceNo'], equals('SA66'));
      expect(simulatedMutations[1]['stockBefore'], equals(24.0));
      expect(simulatedMutations[1]['stockAfter'], equals(30.0));
    });
  });
}
