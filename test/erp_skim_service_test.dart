import 'package:flutter_test/flutter_test.dart';
import 'package:cashier_app/models/product.dart';
import 'package:cashier_app/models/transaction.dart';
import 'package:cashier_app/services/erp_skim_service.dart';

void main() {
  group('ErpSkimService Tests', () {
    final List<Product> products = [
      Product(
        id: 'BRS-13',
        name: 'BRS COKLAT 13S 500 G',
        price: 15000,
        stock: 0, // Real warehouse physical stock = 0
        isiKarton: 15,
        sizeGrams: 500,
        kodeInduk: 'BRS-13',
      ),
      Product(
        id: 'BRS-13-2',
        name: 'BRS COKLAT 13S 2 500G',
        price: 15000,
        stock: 0,
        isiKarton: 15,
        sizeGrams: 500,
        kodeInduk: 'BRS-13',
      ),
      Product(
        id: 'BRSM-500',
        name: 'BRS MERAH 24 500G',
        price: 36691,
        stock: 165, // Real warehouse physical stock = 165 pcs
        isiKarton: 15,
        sizeGrams: 500,
        kodeInduk: 'BRSM-500',
      ),
    ];

    test('calculateSummary groups by kodeInduk and accurately checks Klop against physical warehouse stock', () {
      final List<Transaction> unErpInvoices = [
        Transaction(
          invoiceNo: 'LA2',
          customerId: 'CUST-1',
          customerName: 'HANA MAKMUR',
          aliasName: 'HM',
          city: 'PURBALINGGA',
          province: 'JAWA TENGAH',
          country: 'INDONESIA',
          items: [
            TransactionItem(
              productId: 'BRS-13',
              productName: 'BRS COKLAT 13S 500 G (BONUS)',
              qty: 120, // 8 karton
              price: 0,
              discountPercent: 0,
              subtotal: 0,
              sizeGrams: 500,
              isBonus: true,
            ),
          ],
          grandTotal: 0,
          date: DateTime(2026, 11, 25),
          note: '',
          status: 'PENDING',
          statusTransfer: 'PAID',
          createdBy: 'admin',
          createdAt: DateTime(2026, 11, 25),
          isLampiran: true,
        ),
        Transaction(
          invoiceNo: '701',
          customerId: 'CUST-1',
          customerName: 'HANA MAKMUR',
          aliasName: 'HM',
          city: 'PURBALINGGA',
          province: 'JAWA TENGAH',
          country: 'INDONESIA',
          items: [
            TransactionItem(
              productId: 'BRS-13',
              productName: 'BRS COKLAT 13S 500 G',
              qty: 1800, // 120 karton
              price: 15000,
              discountPercent: 0,
              subtotal: 27000000,
              sizeGrams: 500,
            ),
          ],
          grandTotal: 27000000,
          date: DateTime(2026, 11, 23),
          note: '',
          status: 'PENDING',
          statusTransfer: 'UNPAID',
          createdBy: 'admin',
          createdAt: DateTime(2026, 11, 23),
        ),
      ];

      // Target ERP stock = 1920 pcs (128 Ktn). Remaining ERP = 0. Physical stock = 0 -> KLOP!
      final erpStockMapPcs = {
        'BRS-13': 1920.0,
      };

      final summary = ErpSkimService.calculateSummary(
        unErpTransactions: unErpInvoices,
        products: products,
        erpStockMapPcs: erpStockMapPcs,
        targetMonthYear: '12-2026',
        targetLabel: '12-2026 (Stok Awal Desember 2026)',
      );

      expect(summary.items.length, 1);
      final item = summary.items.first;
      expect(item.kodeInduk, 'BRS-13');
      expect(item.totalQtyBelumErp, 1920.0);
      expect(item.totalKartonBelumErp, 128.0);
      expect(item.erpTargetStockPcs, 1920.0);
      expect(item.erpTargetStockKtn, 128.0);
      expect(item.remainingStockPcs, 0.0);
      expect(item.physicalStockPcs, 0.0);
      expect(item.isKlop, true);
      expect(summary.isAllKlop, true);
      expect(summary.klopCount, 1);
      expect(summary.surplusCount, 0);
      expect(summary.deficitCount, 0);
    });

    test('KLOP matches non-zero physical warehouse stock (Remaining ERP == Physical Stock)', () {
      final List<Transaction> unErpInvoices = [
        Transaction(
          invoiceNo: '702',
          customerId: 'CUST-2',
          customerName: 'CUSTOMER BRSM',
          aliasName: 'CB',
          city: 'PURBALINGGA',
          province: 'JAWA TENGAH',
          country: 'INDONESIA',
          items: [
            TransactionItem(
              productId: 'BRSM-500',
              productName: 'BRS MERAH 24 500G',
              qty: 5122, // Target 5287 - unERP 5122 = 165 (equal to physical stock 165)
              price: 36691,
              discountPercent: 0,
              subtotal: 5122 * 36691,
              sizeGrams: 500,
            ),
          ],
          grandTotal: 5122 * 36691,
          date: DateTime(2026, 11, 23),
          note: '',
          status: 'PENDING',
          statusTransfer: 'PAID',
          createdBy: 'admin',
          createdAt: DateTime(2026, 11, 23),
        ),
      ];

      final erpStockMapPcs = {
        'BRSM-500': 5287.0,
      };

      final summary = ErpSkimService.calculateSummary(
        unErpTransactions: unErpInvoices,
        products: products,
        erpStockMapPcs: erpStockMapPcs,
        targetMonthYear: '12-2026',
        targetLabel: '12-2026 (Stok Awal Desember 2026)',
      );

      final item = summary.items.first;
      expect(item.kodeInduk, 'BRSM-500');
      expect(item.erpTargetStockPcs, 5287.0);
      expect(item.totalQtyBelumErp, 5122.0);
      expect(item.remainingStockPcs, 165.0);
      expect(item.physicalStockPcs, 165.0);
      expect(item.varianceFromPhysicalPcs, 0.0);
      expect(item.isKlop, true); // KLOP even though remaining is NOT 0 because it matches physical stock!
      expect(summary.isAllKlop, true);
    });

    test('ignores child invoice items when parent LA is also in selection to prevent double counting', () {
      final List<Transaction> unErpInvoices = [
        Transaction(
          invoiceNo: 'LA2',
          customerId: 'CUST-1',
          customerName: 'HANA MAKMUR',
          aliasName: 'HM',
          city: 'PURBALINGGA',
          province: 'JAWA TENGAH',
          country: 'INDONESIA',
          items: [
            TransactionItem(
              productId: 'BRS-13',
              productName: 'BRS COKLAT 13S 500 G (BONUS)',
              qty: 12,
              price: 0,
              discountPercent: 0,
              subtotal: 0,
              sizeGrams: 500,
            ),
          ],
          grandTotal: 0,
          date: DateTime(2026, 11, 25),
          note: '',
          status: 'PENDING',
          statusTransfer: 'PAID',
          createdBy: 'admin',
          createdAt: DateTime(2026, 11, 25),
          isLampiran: true,
        ),
        Transaction(
          invoiceNo: 'SA65',
          customerId: 'CUST-1',
          customerName: 'HANA MAKMUR',
          aliasName: 'HM',
          city: 'PURBALINGGA',
          province: 'JAWA TENGAH',
          country: 'INDONESIA',
          lampiranInvoiceNo: 'LA2', // linked to parent LA2
          items: [
            TransactionItem(
              productId: 'BRS-13',
              productName: 'BRS COKLAT 13S 500 G (BONUS)',
              qty: 6,
              price: 0,
              discountPercent: 0,
              subtotal: 0,
              sizeGrams: 500,
            ),
          ],
          grandTotal: 0,
          date: DateTime(2026, 11, 23),
          note: '',
          status: 'PENDING',
          statusTransfer: 'PAID',
          createdBy: 'admin',
          createdAt: DateTime(2026, 11, 23),
        ),
      ];

      final erpStockMapPcs = {
        'BRS-13': 12.0,
      };

      final summary = ErpSkimService.calculateSummary(
        unErpTransactions: unErpInvoices,
        products: products,
        erpStockMapPcs: erpStockMapPcs,
        targetMonthYear: '12-2026',
        targetLabel: '12-2026 (Stok Awal Desember 2026)',
      );

      expect(summary.selectedTransactions.length, 1);
      expect(summary.items.first.totalQtyBelumErp, 12.0); // Only LA2 counted
      expect(summary.items.first.isKlop, true);
    });

    test('WhatsApp report formats clearly with Klop status', () {
      final List<Transaction> unErpInvoices = [
        Transaction(
          invoiceNo: 'LA2',
          customerId: 'CUST-1',
          customerName: 'HANA MAKMUR',
          aliasName: 'HM',
          city: 'PURBALINGGA',
          province: 'JAWA TENGAH',
          country: 'INDONESIA',
          items: [
            TransactionItem(
              productId: 'BRS-13',
              productName: 'BRS COKLAT 13S 500 G',
              qty: 150,
              price: 0,
              discountPercent: 0,
              subtotal: 0,
              sizeGrams: 500,
            ),
          ],
          grandTotal: 0,
          date: DateTime(2026, 11, 25),
          note: '',
          status: 'PENDING',
          statusTransfer: 'PAID',
          createdBy: 'admin',
          createdAt: DateTime(2026, 11, 25),
        ),
      ];

      final summary = ErpSkimService.calculateSummary(
        unErpTransactions: unErpInvoices,
        products: products,
        erpStockMapPcs: {'BRS-13': 150.0},
        targetMonthYear: '12-2026',
        targetLabel: '12-2026 (Stok Awal Desember 2026)',
      );

      final report = ErpSkimService.generateWhatsAppReport(summary);
      expect(report.contains('100% KLOP'), true);
      expect(report.contains('BRS COKLAT 13S 500 G'), true);
      expect(report.contains('KLOP (Sisa ERP pas Fisik: 0 Pcs)'), true);
    });
  });
}
