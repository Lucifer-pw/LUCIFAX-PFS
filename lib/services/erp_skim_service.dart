import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/product.dart';
import '../models/transaction.dart';
import '../providers/stock_provider.dart';
import '../providers/transaction_provider.dart';

/// Alokasi item ke faktur tertentu
class ErpSkimAllocation {
  final String invoiceNo;
  final String customerName;
  final String city;
  final double qty; // pcs
  final double karton;
  final double weightKg;
  final String originalItemName;
  final double price;
  final bool isBonus;

  ErpSkimAllocation({
    required this.invoiceNo,
    required this.customerName,
    required this.city,
    required this.qty,
    required this.karton,
    required this.weightKg,
    required this.originalItemName,
    required this.price,
    this.isBonus = false,
  });

  String get kartonFormatted {
    if (karton <= 0) return '0 Ktn';
    if (karton % 1 == 0) return '${karton.toInt()} Ktn';
    return '${karton.toStringAsFixed(1)} Ktn';
  }
}

/// Item Skim ERP yang dikelompokkan berdasarkan Kode Induk
class ErpSkimItem {
  final String kodeInduk;
  final String canonicalProductName;
  final int isiKarton;
  final double sizeGrams;
  double totalQtyBelumErp; // total pcs dari faktur belum ERP terpilih
  double totalKartonBelumErp;
  double totalWeightKg;
  double erpTargetStockPcs; // Stok Awal ERP target (hanya produk induk)
  double erpTargetStockKtn;
  final double physicalStockPcs; // Stok Fisik Real Gudang (Master Barang / prod.stock)
  final double physicalStockKtn;
  final List<ErpSkimAllocation> allocations;

  ErpSkimItem({
    required this.kodeInduk,
    required this.canonicalProductName,
    required this.isiKarton,
    required this.sizeGrams,
    required this.totalQtyBelumErp,
    required this.totalKartonBelumErp,
    required this.totalWeightKg,
    this.erpTargetStockPcs = 0.0,
    this.erpTargetStockKtn = 0.0,
    this.physicalStockPcs = 0.0,
    this.physicalStockKtn = 0.0,
    List<ErpSkimAllocation>? allocations,
  }) : allocations = allocations ?? [];

  String get totalKartonBelumErpFormatted {
    if (totalKartonBelumErp <= 0) return '0 Ktn';
    if (totalKartonBelumErp % 1 == 0) return '${totalKartonBelumErp.toInt()} Ktn';
    return '${totalKartonBelumErp.toStringAsFixed(1)} Ktn';
  }

  String get erpTargetStockKtnFormatted {
    if (erpTargetStockKtn <= 0) return '0 Ktn';
    if (erpTargetStockKtn % 1 == 0) return '${erpTargetStockKtn.toInt()} Ktn';
    return '${erpTargetStockKtn.toStringAsFixed(1)} Ktn';
  }

  String get physicalStockKtnFormatted {
    if (physicalStockKtn <= 0) return '0 Ktn';
    if (physicalStockKtn % 1 == 0) return '${physicalStockKtn.toInt()} Ktn';
    return '${physicalStockKtn.toStringAsFixed(1)} Ktn';
  }

  String get physicalStockPcsFormatted {
    return '${NumberFormat('#,##0', 'id_ID').format(physicalStockPcs)} Pcs';
  }

  // Sisa stok ERP setelah dikurangkan dengan faktur belum ERP
  double get remainingStockPcs => erpTargetStockPcs - totalQtyBelumErp;
  double get remainingStockKtn => erpTargetStockKtn - totalKartonBelumErp;

  // Selisih antara Sisa Stok ERP dengan Stok Fisik Real di Gudang
  double get varianceFromPhysicalPcs => remainingStockPcs - physicalStockPcs;
  double get varianceFromPhysicalKtn => remainingStockKtn - physicalStockKtn;

  // Status Klop: Sisa stok ERP tepat sama dengan Stok Fisik Real di gudang
  bool get isKlop => varianceFromPhysicalPcs.abs() < 0.001;

  // Status Defisit: Sisa stok ERP lebih sedikit dari Stok Fisik Gudang
  bool get isDeficit => varianceFromPhysicalPcs < -0.001;

  // Status Surplus: Sisa stok ERP masih lebih banyak dari Stok Fisik Gudang
  bool get isSurplus => varianceFromPhysicalPcs > 0.001;

  String get varianceFromPhysicalKtnFormatted {
    final v = varianceFromPhysicalKtn;
    if (isKlop) return '0 Ktn';
    final sign = v > 0 ? '+' : '';
    if (v % 1 == 0) return '$sign${v.toInt()} Ktn';
    return '$sign${v.toStringAsFixed(1)} Ktn';
  }

  String get varianceFromPhysicalPcsFormatted {
    final v = varianceFromPhysicalPcs;
    if (isKlop) return '0 Pcs';
    final sign = v > 0 ? '+' : '';
    return '$sign${NumberFormat('#,##0', 'id_ID').format(v)} Pcs';
  }

  String get remainingStockKtnFormatted {
    final r = remainingStockKtn;
    if (r.abs() < 0.001) return '0 Ktn';
    final sign = r > 0 ? '+' : '';
    if (r % 1 == 0) return '$sign${r.toInt()} Ktn';
    return '$sign${r.toStringAsFixed(1)} Ktn';
  }

  String get remainingStockPcsFormatted {
    final r = remainingStockPcs;
    if (r.abs() < 0.001) return '0 Pcs';
    final sign = r > 0 ? '+' : '';
    return '$sign${NumberFormat('#,##0', 'id_ID').format(r)} Pcs';
  }
}

/// Rekap Hasil Analisa Skim ERP
class ErpSkimSummary {
  final List<Transaction> selectedTransactions;
  final List<ErpSkimItem> items;
  final String targetMonthYear;
  final String targetLabel;
  final double grandTotalQtyBelumErp;
  final double grandTotalKartonBelumErp;
  final double grandTotalWeightKg;
  final double grandTotalErpStockPcs;
  final double grandTotalErpStockKtn;
  final double grandTotalPhysicalStockPcs;
  final double grandTotalPhysicalStockKtn;

  ErpSkimSummary({
    required this.selectedTransactions,
    required this.items,
    required this.targetMonthYear,
    required this.targetLabel,
    required this.grandTotalQtyBelumErp,
    required this.grandTotalKartonBelumErp,
    required this.grandTotalWeightKg,
    required this.grandTotalErpStockPcs,
    required this.grandTotalErpStockKtn,
    this.grandTotalPhysicalStockPcs = 0.0,
    this.grandTotalPhysicalStockKtn = 0.0,
  });

  double get grandTotalRemainingPcs => grandTotalErpStockPcs - grandTotalQtyBelumErp;
  double get grandTotalRemainingKtn => grandTotalErpStockKtn - grandTotalKartonBelumErp;

  double get grandTotalSisaPcs => grandTotalRemainingPcs;
  double get grandTotalSisaKtn => grandTotalRemainingKtn;

  double get grandTotalVariancePcs => grandTotalRemainingPcs - grandTotalPhysicalStockPcs;
  double get grandTotalVarianceKtn => grandTotalRemainingKtn - grandTotalPhysicalStockKtn;

  int get klopCount => items.where((i) => i.isKlop).length;
  int get deficitCount => items.where((i) => i.isDeficit).length;
  int get surplusCount => items.where((i) => i.isSurplus).length;
  bool get isAllKlop => items.isNotEmpty && items.every((i) => i.isKlop);

  String get grandTotalKartonBelumErpStr {
    if (grandTotalKartonBelumErp <= 0) return '0 Ktn';
    if (grandTotalKartonBelumErp % 1 == 0) return '${grandTotalKartonBelumErp.toInt()} Ktn';
    return '${grandTotalKartonBelumErp.toStringAsFixed(1)} Ktn';
  }

  String get grandTotalErpStockKtnStr {
    if (grandTotalErpStockKtn <= 0) return '0 Ktn';
    if (grandTotalErpStockKtn % 1 == 0) return '${grandTotalErpStockKtn.toInt()} Ktn';
    return '${grandTotalErpStockKtn.toStringAsFixed(1)} Ktn';
  }

  String get grandTotalSisaKtnStr {
    final s = grandTotalSisaKtn;
    if (s.abs() < 0.001) return '0 Ktn';
    final sign = s > 0 ? '+' : '';
    if (s % 1 == 0) return '$sign${s.toInt()} Ktn';
    return '$sign${s.toStringAsFixed(1)} Ktn';
  }

  String get grandTotalVarianceKtnStr {
    final s = grandTotalVarianceKtn;
    if (s.abs() < 0.001) return '0 Ktn';
    final sign = s > 0 ? '+' : '';
    if (s % 1 == 0) return '$sign${s.toInt()} Ktn';
    return '$sign${s.toStringAsFixed(1)} Ktn';
  }

  String get grandTotalVariancePcsStr {
    final s = grandTotalVariancePcs;
    if (s.abs() < 0.001) return '0 Pcs';
    final sign = s > 0 ? '+' : '';
    return '$sign${NumberFormat('#,##0', 'id_ID').format(s)} Pcs';
  }
}

class ErpSkimService {
  /// Resolves canonical kodeInduk for a product
  static String resolveKodeInduk(String productId, String productName, List<Product> products) {
    for (var p in products) {
      if (p.id.toLowerCase() == productId.toLowerCase() ||
          p.name.toLowerCase() == productName.toLowerCase()) {
        if (p.kodeInduk.trim().isNotEmpty) return p.kodeInduk.trim().toUpperCase();
        return p.id.trim().toUpperCase();
      }
    }
    return productId.trim().toUpperCase();
  }

  static String getPreviousMonthYear(String monthYear) {
    final parts = monthYear.split('-');
    if (parts.length != 2) return monthYear;
    int m = int.tryParse(parts[0]) ?? 1;
    int y = int.tryParse(parts[1]) ?? 2026;
    m--;
    if (m < 1) {
      m = 12;
      y--;
    }
    return '${m.toString().padLeft(2, '0')}-$y';
  }

  static String getProductGroupKey(dynamic prod) {
    final String name = prod.name.toString().toUpperCase().trim();
    final String pId = prod.id.toString().toUpperCase().trim();
    final String kInduk = (prod.kodeInduk != null && prod.kodeInduk.toString().trim().isNotEmpty)
        ? prod.kodeInduk.toString().toUpperCase().trim()
        : '';

    if (name.contains('KORNET AYAM LOYANG')) return 'GROUP_KORNET_AYAM_LOYANG_400';
    if (name.contains('ROLLADE AYAM ROLL')) return 'GROUP_ROLLADE_AYAM_ROLL_400';
    if (name.contains('ROLLADE SAPI ROLL')) return 'GROUP_ROLLADE_SAPI_ROLL_400';
    if (name.contains('BRS COKLAT 13S')) return 'GROUP_BRS_COKLAT_13S_500';
    if (name.contains('BRS COKLAT 24S')) return 'GROUP_BRS_COKLAT_24S_500';
    if (name.contains('BRS COKLAT 7S')) return 'GROUP_BRS_COKLAT_7S_500';
    if (name.contains('BRS MERAH 24') || name.contains('BRS MERAH 24S')) return 'GROUP_BRS_MERAH_24_500';
    if (name.contains('ROLLADE AYAM 1000')) return 'GROUP_ROLLADE_AYAM_1000_MBG';
    if (name.contains('ROLLADE SAPI 1000')) return 'GROUP_ROLLADE_SAPI_1000_MBG';
    if (name.contains('KORNET AYAM 1000')) return 'GROUP_KORNET_AYAM_1000_MBG';

    // Dynamic: use kodeInduk if present (strip '-2')
    if (kInduk.isNotEmpty) {
      if (kInduk.endsWith('-2')) return kInduk.substring(0, kInduk.length - 2);
      return kInduk;
    }
    if (pId.endsWith('-2')) return pId.substring(0, pId.length - 2);

    return pId;
  }

  static bool isProductInduk(dynamic prod, List<dynamic> allProducts) {
    final String name = prod.name.toString().toUpperCase().trim();
    final String pId = prod.id.toString().toUpperCase().trim();
    final String kInduk = (prod.kodeInduk != null && prod.kodeInduk.toString().trim().isNotEmpty)
        ? prod.kodeInduk.toString().toUpperCase().trim()
        : pId;

    if (pId.endsWith('-2') || name.contains(' 2 ') || name.endsWith(' 2') || name.contains(' 2 400G') || name.contains(' 2 500G')) {
      return false;
    }
    if (name == 'BRS MERAH 24S 500G' || name == 'BRS MERAH 24S 500 G') {
      return false;
    }
    if (kInduk.isNotEmpty && kInduk != pId) {
      final hasMasterInduk = allProducts.any((p) => p.id.toString().toUpperCase().trim() == kInduk && !p.id.toString().toUpperCase().trim().endsWith('-2'));
      if (hasMasterInduk) return false;
    }
    return true;
  }

  static Map<String, double> calculateSingleProductSales(dynamic p, List<dynamic> erpRecords) {
    final String ownId = p.id.toString().trim().toLowerCase();
    final String ownName = p.name.toString().trim().toLowerCase();

    bool matches(String itemPId, String itemPName) {
      if (itemPId.isNotEmpty && (itemPId == ownId || itemPId == ownName)) return true;
      if (itemPName.isNotEmpty && (itemPName == ownName || itemPName == ownId)) return true;

      String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
      final nItem = norm(itemPName);
      final nOwn = norm(ownName);
      if (nItem.isNotEmpty && nItem == nOwn) return true;

      String norm2(String s) => norm(s).replaceAll(' g', 'g').replaceAll(' gr', 'g').replaceAll(' gram', 'g');
      if (nItem.isNotEmpty && norm2(nItem) == norm2(nOwn)) return true;

      return false;
    }

    double ownPenjualan = 0.0;
    double ownSample = 0.0;

    for (var r in erpRecords) {
      final invoices = r['invoices'] as List<dynamic>?;
      if (invoices != null && invoices.isNotEmpty) {
        for (var inv in invoices) {
          final invNoStr = (inv['invoiceNo'] ?? '').toString().toUpperCase();
          final isSampleInvoice = invNoStr.startsWith('SA') || invNoStr.contains('SAMPLE') || invNoStr.contains('BONUS');

          final items = inv['items'] as List<dynamic>?;
          if (items != null) {
            for (var item in items) {
              if (item is! Map) continue;
              final itemMap = Map<String, dynamic>.from(item);
              final itemPId = (itemMap['productId'] ?? '').toString().trim().toLowerCase();
              final itemPName = (itemMap['productName'] ?? '').toString().trim().toLowerCase();

              if (matches(itemPId, itemPName)) {
                final qty = (itemMap['qty'] ?? 0.0).toDouble();
                final isBonusItem = itemMap['isBonus'] == true;

                if (isSampleInvoice || isBonusItem) {
                  ownSample += qty;
                } else {
                  ownPenjualan += qty;
                }
              }
            }
          }
        }
      } else {
        final prodSales = r['products'] as Map<String, dynamic>?;
        if (prodSales != null) {
          ownPenjualan += (prodSales[p.id] ?? prodSales[p.name] ?? 0.0).toDouble();
        }
      }
    }

    return {'penjualan': ownPenjualan, 'sample': ownSample};
  }

  /// Computes Stok Akhir (Stok Awal + Total Masuk M1-M5 - Total Keluar ERP) per Induk KodeInduk
  static Map<String, double> _computeMonthClosingStockMap({
    required Map<String, double> initialMap,
    required List<dynamic> erpRecords,
    required Map<dynamic, dynamic> weeklyMap,
    required List<Product> products,
  }) {
    final Map<String, double> result = {};
    for (var prod in products) {
      if (!isProductInduk(prod, products)) continue;
      final String kInduk = prod.kodeInduk.trim().isNotEmpty
          ? prod.kodeInduk.trim().toUpperCase()
          : prod.id.trim().toUpperCase();
      final initialStockVal = initialMap[kInduk] ?? initialMap[prod.id] ?? 0.0;

      final ownSales = calculateSingleProductSales(prod, erpRecords);
      final groupKey = getProductGroupKey(prod);

      double totalGroupPenjualan = ownSales['penjualan'] ?? 0.0;
      double totalGroupSample = ownSales['sample'] ?? 0.0;
      for (var otherProd in products) {
        if (otherProd.id != prod.id && getProductGroupKey(otherProd) == groupKey) {
          final otherSales = calculateSingleProductSales(otherProd, erpRecords);
          totalGroupPenjualan += otherSales['penjualan'] ?? 0.0;
          totalGroupSample += otherSales['sample'] ?? 0.0;
        }
      }
      final totalKeluar = totalGroupPenjualan + totalGroupSample;

      Map<int, double> wMap = {};
      final directW = weeklyMap[prod.id] ?? weeklyMap[kInduk];
      if (directW != null && directW is Map) {
        directW.forEach((k, v) {
          if (k is int && v is num) wMap[k] = v.toDouble();
        });
      } else {
        final Map<int, double> gMap = {};
        for (var other in products) {
          if (getProductGroupKey(other) == groupKey) {
            final oW = weeklyMap[other.id] ?? weeklyMap[other.kodeInduk];
            if (oW != null && oW is Map) {
              oW.forEach((week, val) {
                if (week is int && val is num) {
                  gMap[week] = (gMap[week] ?? 0.0) + val.toDouble();
                }
              });
            }
          }
        }
        wMap = gMap;
      }

      final totalMasuk = (wMap[1] ?? 0.0) +
          (wMap[2] ?? 0.0) +
          (wMap[3] ?? 0.0) +
          (wMap[4] ?? 0.0) +
          (wMap[5] ?? 0.0);

      result[kInduk] = initialStockVal + totalMasuk - totalKeluar;
    }
    return result;
  }

  /// Fetches ERP closing stock (Stok Akhir = Stok Awal + Masuk M1-M5 - Keluar ERP) for target month.
  /// Hybrid Model 2:
  /// - [preferCache] = true: uses in-memory cache immediately if available (0 Firestore reads).
  /// - [preferCache] = false: queries only [targetMonthYear] (and prevMonth if needed) in parallel.
  static Future<Map<String, double>> fetchErpTargetStockMap({
    required BuildContext context,
    required String targetMonthYear, // e.g. "12-2026"
    required List<Product> products,
    bool preferCache = true,
  }) async {
    final stockProvider = Provider.of<StockProvider>(context, listen: false);
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);

    Map<String, double>? directInitial =
        preferCache ? stockProvider.getCachedInitialStocks(targetMonthYear) : null;
    final bool hasCachedEntries =
        preferCache && stockProvider.hasCachedMonthData(targetMonthYear);

    if (directInitial == null || !hasCachedEntries) {
      final results = await Future.wait<dynamic>([
        stockProvider.fetchStockEntriesByMonth(targetMonthYear),
        stockProvider.fetchInitialStocks(targetMonthYear),
      ]);
      directInitial = results[1] as Map<String, double>;
    }

    final bool hasDirectInitial = directInitial.values.any((v) => v > 0);

    final Map<String, double> targetInitialMap = {};
    if (hasDirectInitial) {
      for (var prod in products) {
        if (!isProductInduk(prod, products)) continue;
        final kInduk = prod.kodeInduk.trim().isNotEmpty
            ? prod.kodeInduk.trim().toUpperCase()
            : prod.id.trim().toUpperCase();
        targetInitialMap[kInduk] = directInitial[prod.id] ?? directInitial[kInduk] ?? 0.0;
      }
    } else {
      // Fallback: compute closing stock of previous month (e.g. 11-2026 for 12-2026)
      final prevMonth = getPreviousMonthYear(targetMonthYear);
      Map<String, double>? prevInitialStocks =
          preferCache ? stockProvider.getCachedInitialStocks(prevMonth) : null;
      final bool hasPrevEntries =
          preferCache && stockProvider.hasCachedMonthData(prevMonth);

      if (prevInitialStocks == null || !hasPrevEntries) {
        final prevResults = await Future.wait<dynamic>([
          stockProvider.fetchStockEntriesByMonth(prevMonth),
          stockProvider.fetchInitialStocks(prevMonth),
        ]);
        prevInitialStocks = prevResults[1] as Map<String, double>;
      }

      final prevErpRecords = await trProvider.getMonthlyErpSummary(prevMonth);
      final prevWeeklyMap = stockProvider.getWeeklySummary(prevMonth);

      final Map<String, double> prevInitialMap = {};
      for (var prod in products) {
        if (!isProductInduk(prod, products)) continue;
        final kInduk = prod.kodeInduk.trim().isNotEmpty
            ? prod.kodeInduk.trim().toUpperCase()
            : prod.id.trim().toUpperCase();
        prevInitialMap[kInduk] = prevInitialStocks[prod.id] ?? prevInitialStocks[kInduk] ?? 0.0;
      }

      targetInitialMap.addAll(
        _computeMonthClosingStockMap(
          initialMap: prevInitialMap,
          erpRecords: prevErpRecords,
          weeklyMap: prevWeeklyMap,
          products: products,
        ),
      );
    }

    // 2. Compute Stok Akhir of targetMonthYear itself (Stok Awal + Masuk M1-M5 - Keluar ERP targetMonthYear)
    final targetErpRecords = await trProvider.getMonthlyErpSummary(targetMonthYear);
    final targetWeeklyMap = stockProvider.getWeeklySummary(targetMonthYear);

    return _computeMonthClosingStockMap(
      initialMap: targetInitialMap,
      erpRecords: targetErpRecords,
      weeklyMap: targetWeeklyMap,
      products: products,
    );
  }

  /// Calculates the ErpSkimSummary comparing selected un-ERP transactions against ERP target stock
  static ErpSkimSummary calculateSummary({
    required List<Transaction> unErpTransactions,
    required List<Product> products,
    required Map<String, double> erpStockMapPcs, // KodeInduk -> Stock Pcs
    required String targetMonthYear,
    required String targetLabel,
  }) {
    final Map<String, Product> productByKodeInduk = {};
    for (var p in products) {
      final k = p.kodeInduk.trim().isNotEmpty ? p.kodeInduk.trim().toUpperCase() : p.id.trim().toUpperCase();
      if (!productByKodeInduk.containsKey(k) || isProductInduk(p, products)) {
        productByKodeInduk[k] = p;
      }
    }

    // Filter out child invoices if parent LA is already selected (prevent double counting)
    final selectedLaNos = unErpTransactions
        .where((t) => t.isLampiran || t.invoiceNo.toUpperCase().startsWith('LA'))
        .map((t) => t.invoiceNo.toUpperCase().replaceAll('#', '').trim())
        .toSet();

    final effectiveTransactions = unErpTransactions.where((t) {
      if (t.isLocked) return false;
      final linkedLa = t.lampiranInvoiceNo.toUpperCase().replaceAll('#', '').trim();
      if (linkedLa.isNotEmpty && selectedLaNos.contains(linkedLa)) {
        return false;
      }
      return true;
    }).toList();

    final Map<String, ErpSkimItem> itemMap = {};

    for (var tr in effectiveTransactions) {
      for (var item in tr.items) {
        final kInduk = resolveKodeInduk(item.productId, item.productName, products);
        final refProd = productByKodeInduk[kInduk];
        final isiKtn = refProd?.isiKarton ?? 1;
        final sizeGrams = refProd?.sizeGrams ?? (item.sizeGrams > 0 ? item.sizeGrams : 500.0);
        final canonName = refProd?.name ?? item.cleanProductName;
        final physicalStockPcs = refProd?.stock ?? 0.0;
        final physicalStockKtn = isiKtn > 0 ? (physicalStockPcs / isiKtn) : 0.0;
        final ktn = isiKtn > 0 ? (item.qty / isiKtn) : 0.0;
        final wtKg = item.weightKg > 0 ? item.weightKg : (item.qty * sizeGrams / 1000.0);

        if (!itemMap.containsKey(kInduk)) {
          final targetPcs = erpStockMapPcs[kInduk] ?? 0.0;
          final targetKtn = isiKtn > 0 ? (targetPcs / isiKtn) : 0.0;

          itemMap[kInduk] = ErpSkimItem(
            kodeInduk: kInduk,
            canonicalProductName: canonName,
            isiKarton: isiKtn,
            sizeGrams: sizeGrams,
            totalQtyBelumErp: 0.0,
            totalKartonBelumErp: 0.0,
            totalWeightKg: 0.0,
            erpTargetStockPcs: targetPcs,
            erpTargetStockKtn: targetKtn,
            physicalStockPcs: physicalStockPcs,
            physicalStockKtn: physicalStockKtn,
          );
        }

        final skimItem = itemMap[kInduk]!;
        skimItem.totalQtyBelumErp += item.qty;
        skimItem.totalKartonBelumErp += ktn;
        skimItem.totalWeightKg += wtKg;

        skimItem.allocations.add(ErpSkimAllocation(
          invoiceNo: tr.invoiceNo,
          customerName: tr.customerName,
          city: tr.city,
          qty: item.qty,
          karton: ktn,
          weightKg: wtKg,
          originalItemName: item.cleanProductName,
          price: item.price,
          isBonus: item.isBonus,
        ));
      }
    }

    // Sort items by canonical product name
    final sortedItems = itemMap.values.toList();
    sortedItems.sort((a, b) => a.canonicalProductName.toLowerCase().compareTo(b.canonicalProductName.toLowerCase()));

    double sumQty = 0;
    double sumKtn = 0;
    double sumWt = 0;
    double sumErpPcs = 0;
    double sumErpKtn = 0;
    double sumPhysPcs = 0;
    double sumPhysKtn = 0;

    for (var it in sortedItems) {
      sumQty += it.totalQtyBelumErp;
      sumKtn += it.totalKartonBelumErp;
      sumWt += it.totalWeightKg;
      sumErpPcs += it.erpTargetStockPcs;
      sumErpKtn += it.erpTargetStockKtn;
      sumPhysPcs += it.physicalStockPcs;
      sumPhysKtn += it.physicalStockKtn;
    }

    return ErpSkimSummary(
      selectedTransactions: effectiveTransactions,
      items: sortedItems,
      targetMonthYear: targetMonthYear,
      targetLabel: targetLabel,
      grandTotalQtyBelumErp: sumQty,
      grandTotalKartonBelumErp: sumKtn,
      grandTotalWeightKg: sumWt,
      grandTotalErpStockPcs: sumErpPcs,
      grandTotalErpStockKtn: sumErpKtn,
      grandTotalPhysicalStockPcs: sumPhysPcs,
      grandTotalPhysicalStockKtn: sumPhysKtn,
    );
  }

  /// Generates formatted text report for WhatsApp sharing
  static String generateWhatsAppReport(ErpSkimSummary summary) {
    final now = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    final invList = summary.selectedTransactions.map((t) => '#${t.invoiceNo}').join(', ');
    final buf = StringBuffer();

    buf.writeln('📊 *HASIL SKIM ERP & REKONSILIASI STOK OPNAME*');
    buf.writeln('📅 *Waktu Audit:* $now');
    buf.writeln('🎯 *Target Pembanding:* ${summary.targetLabel}');
    buf.writeln('📋 *Daftar Faktur Belum ERP (${summary.selectedTransactions.length}):* $invList');
    buf.writeln('═════════════════════════════');
    buf.writeln('📌 *RINGKASAN STATUS STOK:*');
    buf.writeln('• *Total Faktur Belum ERP:* ${summary.grandTotalKartonBelumErpStr} (${NumberFormat('#,##0', 'id_ID').format(summary.grandTotalQtyBelumErp)} Pcs)');
    buf.writeln('• *Total Stok Akhir ERP:* ${summary.grandTotalErpStockKtnStr} (${NumberFormat('#,##0', 'id_ID').format(summary.grandTotalErpStockPcs)} Pcs)');

    if (summary.isAllKlop) {
      buf.writeln('✅ *STATUS: 100% KLOP (Semua Sisa ERP Sesuai Stok Fisik Real)*');
    } else {
      buf.writeln('⚖️ *STATUS HASIL:*');
      buf.writeln('  - 🟢 Klop (Sesuai Fisik): ${summary.klopCount} Barang');
      if (summary.surplusCount > 0) {
        buf.writeln('  - 🟡 Sisa di ERP: ${summary.surplusCount} Barang');
      }
      if (summary.deficitCount > 0) {
        buf.writeln('  - 🔴 Defisit di ERP: ${summary.deficitCount} Barang');
      }
    }
    buf.writeln('═════════════════════════════');
    buf.writeln('📋 *RINCIAN PER PRODUK:*');

    int no = 1;
    for (var it in summary.items) {
      String statusIcon;
      String statusText;
      if (it.isKlop) {
        statusIcon = '🟢';
        statusText = 'KLOP (Sisa ERP pas Fisik: ${it.physicalStockPcs.toInt()} Pcs)';
      } else if (it.isSurplus) {
        statusIcon = '🟡';
        statusText = 'SISA di ERP ${it.varianceFromPhysicalKtnFormatted} (${it.varianceFromPhysicalPcsFormatted} vs Fisik ${it.physicalStockPcs.toInt()} Pcs)';
      } else {
        statusIcon = '🔴';
        statusText = 'DEFISIT di ERP ${it.varianceFromPhysicalKtnFormatted} (${it.varianceFromPhysicalPcsFormatted} vs Fisik ${it.physicalStockPcs.toInt()} Pcs)';
      }

      buf.writeln('$no. $statusIcon *${it.canonicalProductName}* (${it.kodeInduk})');
      buf.writeln('   • Stok Akhir ERP: ${it.erpTargetStockKtnFormatted} (${NumberFormat('#,##0', 'id_ID').format(it.erpTargetStockPcs)} Pcs)');
      buf.writeln('   • Faktur Belum ERP: ${it.totalKartonBelumErpFormatted} (${NumberFormat('#,##0', 'id_ID').format(it.totalQtyBelumErp)} Pcs)');
      buf.writeln('   • Sisa ERP / Fisik: *$statusText*');
      no++;
    }

    buf.writeln('═════════════════════════════');
    buf.writeln('🚀 _Generated via Lucifax-PFS Mobile & Web ERP_');

    return buf.toString();
  }
}
