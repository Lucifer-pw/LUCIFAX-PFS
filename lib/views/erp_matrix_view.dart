import 'dart:typed_data';
import '../services/download_helper.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:excel/excel.dart' hide Border;
import '../providers/customer_provider.dart';
import '../providers/product_provider.dart';
import '../providers/transaction_provider.dart';
import '../providers/stock_provider.dart';
import '../models/customer.dart';
import '../services/firebase_service.dart';

class ErpMatrixView extends StatefulWidget {
  const ErpMatrixView({super.key});

  @override
  State<ErpMatrixView> createState() => _ErpMatrixViewState();
}

class _ErpMatrixViewState extends State<ErpMatrixView> {
  final currencyFormatter = NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
  final dateFormatter = DateFormat('dd-MM-yyyy');
  final FirebaseService _firebaseService = FirebaseService();

  String _selectedMonthYear = "";
  DateTime? _selectedDate;
  Customer? _selectedCustomer;
  String _searchQuery = "";
  bool _showPcs = true; // true = Pcs, false = Kg
  List<Map<String, dynamic>> _erpRecords = [];
  Map<String, double> _initialStocks = {};
  double _monthlyTarget = 310947810.0;
  bool _loadingErp = false;
  int _activeTab = 0; // 0 = Stok Matrix, 1 = Detail Invoice ERP

  final ScrollController _horizontalScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _selectedMonthYear = DateFormat('MM-yyyy').format(DateTime.now());
    _loadErpData();
  }

  @override
  void dispose() {
    _horizontalScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadErpData() async {
    setState(() => _loadingErp = true);

    try {
      final trProvider = Provider.of<TransactionProvider>(context, listen: false);
      final stockProvider = Provider.of<StockProvider>(context, listen: false);

      await stockProvider.fetchStockEntries();
      final data = await trProvider.getMonthlyErpSummary(_selectedMonthYear);
      final initialStocks = await stockProvider.fetchInitialStocks(_selectedMonthYear);
      final target = await _firebaseService.getMonthlyTarget(_selectedMonthYear);

      setState(() {
        _erpRecords = data;
        _initialStocks = initialStocks;
        _monthlyTarget = target;
      });
    } catch (e) {
      debugPrint("Error loading ERP summary: $e");
    } finally {
      setState(() => _loadingErp = false);
    }
  }

  List<String> _getMonthOptions() {
    final Set<String> optionsSet = {};
    final now = DateTime.now();
    final currentYear = now.year;

    // Generate past 3 years to 1 year in future (e.g. 2023 to 2027)
    for (int y = currentYear + 1; y >= currentYear - 3; y--) {
      for (int m = 12; m >= 1; m--) {
        final monthStr = m.toString().padLeft(2, '0');
        optionsSet.add('$monthStr-$y');
      }
    }

    if (_selectedMonthYear.isNotEmpty) {
      optionsSet.add(_selectedMonthYear);
    }

    final List<String> list = optionsSet.toList();
    list.sort((a, b) {
      final partsA = a.split('-');
      final partsB = b.split('-');
      if (partsA.length == 2 && partsB.length == 2) {
        final yearA = int.tryParse(partsA[1]) ?? 0;
        final yearB = int.tryParse(partsB[1]) ?? 0;
        if (yearA != yearB) return yearB.compareTo(yearA);
        final monthA = int.tryParse(partsA[0]) ?? 0;
        final monthB = int.tryParse(partsB[0]) ?? 0;
        return monthB.compareTo(monthA);
      }
      return b.compareTo(a);
    });

    return list;
  }

  Future<String?> _showMonthYearPicker(BuildContext context, String currentMonthYear) async {
    final now = DateTime.now();
    int tempYear = now.year;
    int tempMonth = now.month;

    if (currentMonthYear.isNotEmpty && currentMonthYear.contains("-")) {
      final parts = currentMonthYear.split("-");
      tempMonth = int.tryParse(parts[0]) ?? now.month;
      tempYear = int.tryParse(parts[1]) ?? now.year;
    }

    final months = [
      'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
      'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'
    ];

    return showDialog<String>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setPickerState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, color: Color(0xFF38BDF8)),
                    onPressed: () {
                      setPickerState(() {
                        tempYear--;
                      });
                    },
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.calendar_month_rounded, color: Color(0xFF38BDF8), size: 20),
                      const SizedBox(width: 8),
                      Text(
                        '$tempYear',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, color: Color(0xFF38BDF8)),
                    onPressed: () {
                      setPickerState(() {
                        tempYear++;
                      });
                    },
                  ),
                ],
              ),
              content: SizedBox(
                width: 320,
                child: GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    childAspectRatio: 2.2,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: 12,
                  itemBuilder: (context, idx) {
                    final mIndex = idx + 1;
                    final mString = mIndex.toString().padLeft(2, '0');
                    final val = '$mString-$tempYear';
                    final isSelected = currentMonthYear == val;
                    final isCurrent = mIndex == now.month && tempYear == now.year;

                    return InkWell(
                      onTap: () {
                        Navigator.pop(ctx, val);
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFF0284C7)
                              : (isCurrent ? const Color(0xFF0284C7).withOpacity(0.25) : const Color(0xFF0F172A)),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isSelected
                                ? const Color(0xFF38BDF8)
                                : (isCurrent ? const Color(0xFF38BDF8).withOpacity(0.6) : const Color(0xFF334155)),
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Text(
                          months[idx],
                          style: TextStyle(
                            color: isSelected ? Colors.white : (isCurrent ? const Color(0xFF38BDF8) : Colors.white70),
                            fontWeight: isSelected || isCurrent ? FontWeight.bold : FontWeight.normal,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, null),
                  child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String _getProductGroupKey(dynamic prod) {
    final String name = prod.name.toString().toUpperCase().trim();
    final String pId = prod.id.toString().toUpperCase().trim();
    final String kInduk = (prod.kodeInduk != null && prod.kodeInduk.toString().trim().isNotEmpty)
        ? prod.kodeInduk.toString().toUpperCase().trim()
        : '';

    // Known twin patterns for backward compatibility if kodeInduk not yet set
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

    // Dynamic: use kodeInduk if present (strip '-2' for twin grouping)
    if (kInduk.isNotEmpty) {
      if (kInduk.endsWith('-2')) return kInduk.substring(0, kInduk.length - 2);
      return kInduk;
    }
    if (pId.endsWith('-2')) return pId.substring(0, pId.length - 2);

    return pId;
  }

  bool _isProductInduk(dynamic prod, List<dynamic> allProducts) {
    final String name = prod.name.toString().toUpperCase().trim();
    final String pId = prod.id.toString().toUpperCase().trim();
    final String kInduk = (prod.kodeInduk != null && prod.kodeInduk.toString().trim().isNotEmpty)
        ? prod.kodeInduk.toString().toUpperCase().trim()
        : pId;

    // 1. Known twin patterns
    if (pId.endsWith('-2') || name.contains(' 2 ') || name.endsWith(' 2') || name.contains(' 2 400G') || name.contains(' 2 500G')) {
      return false; // Child variant
    }
    if (name == 'BRS MERAH 24S 500G' || name == 'BRS MERAH 24S 500 G') {
      return false; // Child variant
    }

    // 2. Dynamic check:
    // If kInduk != pId, and another product in allProducts has its ID == kInduk,
    // then that other product is Induk and this product is Anak
    if (kInduk.isNotEmpty && kInduk != pId) {
      final hasMasterInduk = allProducts.any((p) => p.id.toString().toUpperCase().trim() == kInduk && !p.id.toString().toUpperCase().trim().endsWith('-2'));
      if (hasMasterInduk) return false;
    }

    return true; // Default is Induk
  }

  Map<String, double> _calculateSingleProductSales(dynamic p) {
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

    for (var r in _erpRecords) {
      if (_selectedCustomer != null && r['customerId'] != _selectedCustomer!.id) {
        continue;
      }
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
                final weightKg = (itemMap['weightKg'] ?? 0.0).toDouble();
                final isBonusItem = itemMap['isBonus'] == true;
                final val = _showPcs ? qty : weightKg;

                if (isSampleInvoice || isBonusItem) {
                  ownSample += val;
                } else {
                  ownPenjualan += val;
                }
              }
            }
          }
        }
      } else {
        final prodSales = r['products'] as Map<String, dynamic>?;
        if (prodSales != null) {
          ownPenjualan += _getProductSoldQty(prodSales, p.id, _showPcs, p.sizeGrams);
        }
      }
    }

    return {'penjualan': ownPenjualan, 'sample': ownSample};
  }

  Map<String, double> _calculateProductStats(dynamic prod, Map<int, double> wMap, List<dynamic> allProducts, {Map? rawWeeklyMap}) {
    final factor = _showPcs ? 1.0 : (prod.sizeGrams / 1000.0);
    final initialStockVal = _initialStocks[prod.id] ?? 0.0;
    final stockBefore = initialStockVal * factor;

    final ownSales = _calculateSingleProductSales(prod);
    final double ownTotalPenjualan = ownSales['penjualan'] ?? 0.0;
    final double ownSampleBonus = ownSales['sample'] ?? 0.0;

    final bool isInduk = _isProductInduk(prod, allProducts);
    final String groupKey = _getProductGroupKey(prod);

    double totalKeluar = 0.0;

    if (!isInduk) {
      // Barang Anak (Varian): Total Keluar = 0 karena dialihkan ke Induk
      totalKeluar = 0.0;
    } else {
      // Barang Induk: Jumlahkan penjualan & sample dirinya sendiri + semua saudaranya (anak-anaknya)
      double totalGroupPenjualan = ownTotalPenjualan;
      double totalGroupSample = ownSampleBonus;

      for (var otherProd in allProducts) {
        if (otherProd.id != prod.id && _getProductGroupKey(otherProd) == groupKey) {
          final otherSales = _calculateSingleProductSales(otherProd);
          totalGroupPenjualan += otherSales['penjualan'] ?? 0.0;
          totalGroupSample += otherSales['sample'] ?? 0.0;
        }
      }

      totalKeluar = totalGroupPenjualan + totalGroupSample;
    }

    final m1 = (wMap[1] ?? 0.0) * factor;
    final m2 = (wMap[2] ?? 0.0) * factor;
    final m3 = (wMap[3] ?? 0.0) * factor;
    final m4 = (wMap[4] ?? 0.0) * factor;
    final m5 = (wMap[5] ?? 0.0) * factor;
    final totalMasuk = m1 + m2 + m3 + m4 + m5;

    double stockAkhir;
    if (!isInduk) {
      // Barang Anak (Varian): Sesuai Konsep A (Stok Fisik Gabungan),
      // Stok Akhir fisik mengikuti Stok Akhir Induk dalam grup yang sama.
      dynamic indukProd;
      for (var p in allProducts) {
        if (p.id != prod.id && _isProductInduk(p, allProducts) && _getProductGroupKey(p) == groupKey) {
          indukProd = p;
          break;
        }
      }
      if (indukProd != null) {
        final indukInitialVal = _initialStocks[indukProd.id] ?? 0.0;
        final indukStockBefore = indukInitialVal * factor;
        final indukSales = _calculateSingleProductSales(indukProd);
        double totalGroupPenjualan = indukSales['penjualan'] ?? 0.0;
        double totalGroupSample = indukSales['sample'] ?? 0.0;
        for (var otherProd in allProducts) {
          if (otherProd.id != indukProd.id && _getProductGroupKey(otherProd) == groupKey) {
            final otherSales = _calculateSingleProductSales(otherProd);
            totalGroupPenjualan += otherSales['penjualan'] ?? 0.0;
            totalGroupSample += otherSales['sample'] ?? 0.0;
          }
        }
        final indukTotalKeluar = totalGroupPenjualan + totalGroupSample;
        final indukWeeklyMap = rawWeeklyMap != null ? _getGroupWeeklyMap(indukProd, rawWeeklyMap, allProducts) : wMap;
        final im1 = (indukWeeklyMap[1] ?? 0.0) * factor;
        final im2 = (indukWeeklyMap[2] ?? 0.0) * factor;
        final im3 = (indukWeeklyMap[3] ?? 0.0) * factor;
        final im4 = (indukWeeklyMap[4] ?? 0.0) * factor;
        final im5 = (indukWeeklyMap[5] ?? 0.0) * factor;
        final indukTotalMasuk = im1 + im2 + im3 + im4 + im5;
        stockAkhir = indukStockBefore + indukTotalMasuk - indukTotalKeluar;
      } else {
        stockAkhir = stockBefore + totalMasuk - totalKeluar;
      }
    } else {
      stockAkhir = stockBefore + totalMasuk - totalKeluar;
    }

    return {
      'totalPenjualan': ownTotalPenjualan,
      'stockBefore': stockBefore,
      'sampleBonus': ownSampleBonus,
      'totalKeluar': totalKeluar,
      'm1': m1,
      'm2': m2,
      'm3': m3,
      'm4': m4,
      'm5': m5,
      'totalMasuk': totalMasuk,
      'stockAkhir': stockAkhir,
    };
  }

  Map<int, double> _getGroupWeeklyMap(dynamic prod, Map weeklyMap, List<dynamic> allProducts) {
    final Map<int, double> pWMap = {1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0};

    final bool isInduk = _isProductInduk(prod, allProducts);
    final String groupKey = _getProductGroupKey(prod);

    if (!isInduk) {
      // Barang Anak: tidak menampung incoming stock (dialihkan ke Induk)
      return pWMap;
    }

    // Untuk Barang Induk: ambil pasokan mingguannya + jika ada pasokan yang dicatat di barang saudaranya
    final prodWMap = weeklyMap[prod.id];
    if (prodWMap != null) {
      for (int w = 1; w <= 5; w++) {
        pWMap[w] = (pWMap[w] ?? 0.0) + (prodWMap[w] ?? 0.0).toDouble();
      }
    }

    for (var otherProd in allProducts) {
      if (otherProd.id != prod.id && _getProductGroupKey(otherProd) == groupKey) {
        final otherWMap = weeklyMap[otherProd.id];
        if (otherWMap != null) {
          for (int w = 1; w <= 5; w++) {
            pWMap[w] = (pWMap[w] ?? 0.0) + (otherWMap[w] ?? 0.0).toDouble();
          }
        }
      }
    }

    return pWMap;
  }

  Future<void> _printPdfErp() async {
    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final stockProvider = Provider.of<StockProvider>(context, listen: false);
    final products = productProvider.products;
    final weeklyMap = stockProvider.getWeeklySummary(_selectedMonthYear);

    final pdf = pw.Document();
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4.landscape,
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'LAPORAN MENU ERP & STOK MASUK CABANG - PERIODE $_selectedMonthYear',
                style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                'L-W.A.V.I.S (Lucifax-Whatsapp Assistant Vision Interactive System)',
                style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold, color: PdfColors.blueGrey600),
              ),
              pw.SizedBox(height: 12),
              pw.TableHelper.fromTextArray(
                headers: [
                  'Produk',
                  'Stok Awal',
                  'Total Penjualan',
                  'Sample Bonus',
                  'Total Keluar',
                  'M1',
                  'M2',
                  'M3',
                  'M4',
                  'M5',
                  'Total Masuk',
                  'Total Stock Akhir',
                ],
                data: List.generate(products.length, (idx) {
                  final prod = products[idx];
                  final wMap = _getGroupWeeklyMap(prod, weeklyMap, products);
                  final stats = _calculateProductStats(prod, wMap, products, rawWeeklyMap: weeklyMap);

                  final fmt = _showPcs ? 0 : 2;

                  return [
                    prod.name,
                    stats['stockBefore']!.toStringAsFixed(fmt),
                    stats['totalPenjualan']!.toStringAsFixed(fmt),
                    stats['sampleBonus']!.toStringAsFixed(fmt),
                    stats['totalKeluar']!.toStringAsFixed(fmt),
                    stats['m1']!.toStringAsFixed(fmt),
                    stats['m2']!.toStringAsFixed(fmt),
                    stats['m3']!.toStringAsFixed(fmt),
                    stats['m4']!.toStringAsFixed(fmt),
                    stats['m5']!.toStringAsFixed(fmt),
                    stats['totalMasuk']!.toStringAsFixed(fmt),
                    stats['stockAkhir']!.toStringAsFixed(fmt),
                  ];
                }),
              ),
            ],
          );
        },
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
      name: 'laporan_erp_stok_$_selectedMonthYear.pdf',
    );
  }

  ExcelColor? _getProductRowColor(String prodName) {
    final upper = prodName.toUpperCase().trim();
    if (upper.contains('KORNET AYAM LOYANG')) {
      return ExcelColor.fromHexString('#3B82F6'); // 1. Biru
    } else if (upper.contains('ROLLADE AYAM')) {
      return ExcelColor.fromHexString('#15803D'); // 2. Hijau Tua
    } else if (upper.contains('ROLLADE SAPI')) {
      return ExcelColor.fromHexString('#84CC16'); // 3. Hijau Lime
    } else if (upper.contains('BRS COKLAT 13S')) {
      return ExcelColor.fromHexString('#EF4444'); // 4. Merah
    } else if (upper.contains('BRS COKLAT 24S')) {
      return ExcelColor.fromHexString('#F97316'); // 5. Orange
    } else if (upper.contains('BRS COKLAT 7S')) {
      return ExcelColor.fromHexString('#EAB308'); // 6. Kuning
    } else if (upper.contains('BRS MERAH 24') || upper.contains('BRS MERAH 24S')) {
      return ExcelColor.fromHexString('#9333EA'); // 7. Ungu
    }
    return null;
  }

  /// Export Laporan ERP ke Format File Excel (.xlsx) 2 Sheet (Matriks Stok & Rincian Invoice)
  Future<void> _exportToExcelErp() async {
    try {
      final productProvider = Provider.of<ProductProvider>(context, listen: false);
      final stockProvider = Provider.of<StockProvider>(context, listen: false);
      final products = productProvider.products;
      final weeklyMap = stockProvider.getWeeklySummary(_selectedMonthYear);

      var excel = Excel.createExcel();

      // --- SHEET 1: Matriks Stok & Penjualan ERP ---
      String sheet1Name = 'Matriks Stok & Penjualan';
      Sheet sheet1 = excel[sheet1Name];
      excel.setDefaultSheet(sheet1Name);

      // Delete default 'Sheet1' created by Excel.createExcel()
      if (excel.sheets.containsKey('Sheet1')) {
        excel.delete('Sheet1');
      }

      // Extract active customers from _erpRecords
      List<Map<String, dynamic>> customerList = [];
      for (var r in _erpRecords) {
        if (_selectedCustomer != null && r['customerId'] != _selectedCustomer!.id) {
          continue;
        }
        customerList.add(r);
      }

      // Compute month names (current and previous month)
      int month = DateTime.now().month;
      int year = DateTime.now().year;
      final parts = _selectedMonthYear.split('-');
      if (parts.length == 2) {
        month = int.tryParse(parts[0]) ?? month;
        year = int.tryParse(parts[1]) ?? year;
      }
      const monthNames = [
        'JANUARI', 'FEBRUARI', 'MARET', 'APRIL', 'MEI', 'JUNI',
        'JULI', 'AGUSTUS', 'SEPTEMBER', 'OKTOBER', 'NOVEMBER', 'DESEMBER'
      ];
      final currentMonthName = monthNames[(month - 1).clamp(0, 11)];
      final prevMonthIndex = month == 1 ? 11 : month - 2;
      final prevMonthName = monthNames[prevMonthIndex];

      // Title Banner Row 0
      final title = 'PENJUALAN BULAN $currentMonthName $year';
      var titleCell = sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0));
      titleCell.value = TextCellValue(title);
      titleCell.cellStyle = CellStyle(
        bold: true,
        fontSize: 14,
        fontColorHex: ExcelColor.fromHexString('#0F172A'),
      );
      sheet1.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
        CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 0),
      );

      final totalCols = 14 + (customerList.length * 2);

      // 1. Merge Header cells FIRST so excel package does not clear styles!
      // Vertical merges (Rows 1 to 2) for left columns
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 2)); // NO
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 2)); // NAMA PRODUK
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 2)); // ZISE
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 2)); // TOTAL PENJUALAN
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 2)); // STOCK AKHIR BULAN LALU
      // Col 5: NOT vertically merged (Row 1: SAMPLE, Row 2: BONUS)
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 2)); // TOTAL BARANG KELUAR
      // Cols 7..11: Horizontal merge at Row 1 for BARANG DATANG
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 11, rowIndex: 1)); // BARANG DATANG
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 12, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 12, rowIndex: 2)); // TOTAL BARANG MASUK
      sheet1.merge(CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 1), CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 2)); // STOCK AKHIR

      // Customer headers (Horizontal merge 2 cols each at Row 1)
      for (int i = 0; i < customerList.length; i++) {
        final cStart = 14 + (i * 2);
        sheet1.merge(
          CellIndex.indexByColumnRow(columnIndex: cStart, rowIndex: 1),
          CellIndex.indexByColumnRow(columnIndex: cStart + 1, rowIndex: 1),
        );
      }

      // 2. Apply Header Styling (Rows 1 & 2)
      final headerStyle = CellStyle(
        bold: true,
        backgroundColorHex: ExcelColor.fromHexString('#1E293B'),
        fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
      );

      for (int r = 1; r <= 2; r++) {
        for (int c = 0; c < totalCols; c++) {
          sheet1.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r)).cellStyle = headerStyle;
        }
      }

      // 3. Set Header Texts
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).value = TextCellValue('NO');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1)).value = TextCellValue('NAMA PRODUK');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 1)).value = TextCellValue('ZISE');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 1)).value = TextCellValue('TOTAL PENJUALAN');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 1)).value = TextCellValue('STOCK AKHIR BULAN $prevMonthName');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: 1)).value = TextCellValue('SAMPLE');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: 2)).value = TextCellValue('BONUS');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 1)).value = TextCellValue('TOTAL BARANG KELUAR');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: 1)).value = TextCellValue('BARANG DATANG');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: 2)).value = TextCellValue('M1');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 2)).value = TextCellValue('M2');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: 2)).value = TextCellValue('M3');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 10, rowIndex: 2)).value = TextCellValue('M4');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 11, rowIndex: 2)).value = TextCellValue('M5');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 12, rowIndex: 1)).value = TextCellValue('TOTAL BARANG MASUK $currentMonthName');
      sheet1.cell(CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 1)).value = TextCellValue('STOCK AKHIR $currentMonthName');

      for (int i = 0; i < customerList.length; i++) {
        final cust = customerList[i];
        final custAlias = (cust['aliasName'] ?? cust['customerName'] ?? 'Outlet').toString();
        final cStart = 14 + (i * 2);
        sheet1.cell(CellIndex.indexByColumnRow(columnIndex: cStart, rowIndex: 1)).value = TextCellValue(custAlias.toUpperCase());
        sheet1.cell(CellIndex.indexByColumnRow(columnIndex: cStart, rowIndex: 2)).value = TextCellValue('Pcs');
        sheet1.cell(CellIndex.indexByColumnRow(columnIndex: cStart + 1, rowIndex: 2)).value = TextCellValue('Kg');
      }

      // 4. Data Rows (Starting at rowIndex = 3)
      double grandSumPenjualan = 0.0;
      double grandSumStokAwal = 0.0;
      double grandSumSample = 0.0;
      double grandSumTotalKeluar = 0.0;
      double grandSumM1 = 0.0;
      double grandSumM2 = 0.0;
      double grandSumM3 = 0.0;
      double grandSumM4 = 0.0;
      double grandSumM5 = 0.0;
      double grandSumTotalMasuk = 0.0;
      double grandSumStokAkhir = 0.0;

      final List<double> custPcsSums = List.filled(customerList.length, 0.0);
      final List<double> custKgSums = List.filled(customerList.length, 0.0);

      for (int i = 0; i < products.length; i++) {
        final prod = products[i];
        final wMap = _getGroupWeeklyMap(prod, weeklyMap, products);
        final stats = _calculateProductStats(prod, wMap, products, rawWeeklyMap: weeklyMap);

        final sizeGrams = prod.sizeGrams > 0 ? prod.sizeGrams : 0.0;
        final totJual = (stats['totalPenjualan'] ?? 0.0).toDouble();
        final stokAwal = (stats['stockBefore'] ?? 0.0).toDouble();
        final sample = (stats['sampleBonus'] ?? 0.0).toDouble();
        final totKeluar = (stats['totalKeluar'] ?? 0.0).toDouble();
        final m1 = (stats['m1'] ?? 0.0).toDouble();
        final m2 = (stats['m2'] ?? 0.0).toDouble();
        final m3 = (stats['m3'] ?? 0.0).toDouble();
        final m4 = (stats['m4'] ?? 0.0).toDouble();
        final m5 = (stats['m5'] ?? 0.0).toDouble();
        final totMasuk = (stats['totalMasuk'] ?? 0.0).toDouble();
        final stokAkhir = (stats['stockAkhir'] ?? 0.0).toDouble();

        grandSumPenjualan += totJual;
        grandSumStokAwal += stokAwal;
        grandSumSample += sample;
        grandSumTotalKeluar += totKeluar;
        grandSumM1 += m1;
        grandSumM2 += m2;
        grandSumM3 += m3;
        grandSumM4 += m4;
        grandSumM5 += m5;
        grandSumTotalMasuk += totMasuk;
        grandSumStokAkhir += stokAkhir;

        final bgExcelColor = _getProductRowColor(prod.name);
        final hexUpper = bgExcelColor?.colorHex.toUpperCase() ?? '';
        final isDarkBg = bgExcelColor != null &&
            hexUpper != '#84CC16' &&
            hexUpper != '#EAB308';
        final fontExcelColor = bgExcelColor != null
            ? (isDarkBg ? ExcelColor.fromHexString('#FFFFFF') : ExcelColor.fromHexString('#000000'))
            : null;

        final rIdx = 3 + i;

        void setCell(int col, CellValue val, {HorizontalAlign align = HorizontalAlign.Right}) {
          var c = sheet1.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rIdx));
          c.value = val;
          c.cellStyle = CellStyle(
            backgroundColorHex: bgExcelColor ?? ExcelColor.none,
            fontColorHex: fontExcelColor ?? ExcelColor.black,
            bold: bgExcelColor != null,
            horizontalAlign: align,
            verticalAlign: VerticalAlign.Center,
          );
        }

        setCell(0, IntCellValue(i + 1), align: HorizontalAlign.Center);
        setCell(1, TextCellValue(prod.name), align: HorizontalAlign.Left);
        setCell(2, DoubleCellValue(sizeGrams), align: HorizontalAlign.Center);
        setCell(3, DoubleCellValue(totJual));
        setCell(4, DoubleCellValue(stokAwal));
        setCell(5, DoubleCellValue(sample));
        setCell(6, DoubleCellValue(totKeluar));
        setCell(7, DoubleCellValue(m1));
        setCell(8, DoubleCellValue(m2));
        setCell(9, DoubleCellValue(m3));
        setCell(10, DoubleCellValue(m4));
        setCell(11, DoubleCellValue(m5));
        setCell(12, DoubleCellValue(totMasuk));
        setCell(13, DoubleCellValue(stokAkhir));

        final ownId = prod.id.toString().trim().toLowerCase();
        final ownName = prod.name.toString().trim().toLowerCase();

        bool matchesProduct(String itemPId, String itemPName) {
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

        for (int c = 0; c < customerList.length; c++) {
          final cust = customerList[c];
          double pcs = 0.0;
          double kg = 0.0;

          final invoices = cust['invoices'] as List<dynamic>?;
          if (invoices != null && invoices.isNotEmpty) {
            for (var inv in invoices) {
              if (inv is! Map) continue;
              final items = inv['items'] as List<dynamic>?;
              if (items != null) {
                for (var item in items) {
                  if (item is! Map) continue;
                  final itemMap = Map<String, dynamic>.from(item);
                  final itemPId = (itemMap['productId'] ?? '').toString().trim().toLowerCase();
                  final itemPName = (itemMap['productName'] ?? '').toString().trim().toLowerCase();

                  if (matchesProduct(itemPId, itemPName)) {
                    final q = (itemMap['qty'] ?? 0.0).toDouble();
                    double w = (itemMap['weightKg'] ?? 0.0).toDouble();
                    if (w == 0.0 && q > 0 && sizeGrams > 0) {
                      w = (q * sizeGrams) / 1000.0;
                    }
                    pcs += q;
                    kg += w;
                  }
                }
              }
            }
          } else {
            final custProducts = cust['products'] as Map<String, dynamic>? ?? {};
            for (var entry in custProducts.entries) {
              final k = entry.key.toString().trim().toLowerCase();
              if (matchesProduct(k, k)) {
                if (entry.value is Map) {
                  final pMap = Map<String, dynamic>.from(entry.value as Map);
                  final q = (pMap['pcs'] ?? 0.0).toDouble();
                  double w = (pMap['kg'] ?? 0.0).toDouble();
                  if (w == 0.0 && q > 0 && sizeGrams > 0) {
                    w = (q * sizeGrams) / 1000.0;
                  }
                  pcs += q;
                  kg += w;
                }
              }
            }
          }

          custPcsSums[c] += pcs;
          custKgSums[c] += kg;

          final cStart = 14 + (c * 2);
          setCell(cStart, DoubleCellValue(pcs));
          setCell(cStart + 1, DoubleCellValue(double.parse(kg.toStringAsFixed(2))));
        }
      }

      // 5. Summary Rows
      final summaryRow = 3 + products.length;

      final summaryStyle = CellStyle(
        bold: true,
        backgroundColorHex: ExcelColor.fromHexString('#334155'),
        fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
        horizontalAlign: HorizontalAlign.Right,
        verticalAlign: VerticalAlign.Center,
      );

      void setSummaryCell(int col, int row, CellValue val, {HorizontalAlign align = HorizontalAlign.Right, CellStyle? style}) {
        var c = sheet1.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row));
        c.value = val;
        c.cellStyle = style ?? summaryStyle;
      }

      // --- ROW TOTAL ---
      sheet1.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: summaryRow),
        CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: summaryRow),
      );
      setSummaryCell(0, summaryRow, TextCellValue('TOTAL'), align: HorizontalAlign.Center);
      setSummaryCell(1, summaryRow, TextCellValue(''));
      setSummaryCell(2, summaryRow, TextCellValue(''));
      setSummaryCell(3, summaryRow, DoubleCellValue(grandSumPenjualan));
      setSummaryCell(4, summaryRow, DoubleCellValue(grandSumStokAwal));
      setSummaryCell(5, summaryRow, DoubleCellValue(grandSumSample));
      setSummaryCell(6, summaryRow, DoubleCellValue(grandSumTotalKeluar));
      setSummaryCell(7, summaryRow, DoubleCellValue(grandSumM1));
      setSummaryCell(8, summaryRow, DoubleCellValue(grandSumM2));
      setSummaryCell(9, summaryRow, DoubleCellValue(grandSumM3));
      setSummaryCell(10, summaryRow, DoubleCellValue(grandSumM4));
      setSummaryCell(11, summaryRow, DoubleCellValue(grandSumM5));
      setSummaryCell(12, summaryRow, DoubleCellValue(grandSumTotalMasuk));
      setSummaryCell(13, summaryRow, DoubleCellValue(grandSumStokAkhir));

      for (int c = 0; c < customerList.length; c++) {
        final cStart = 14 + (c * 2);
        setSummaryCell(cStart, summaryRow, DoubleCellValue(custPcsSums[c]));
        setSummaryCell(cStart + 1, summaryRow, DoubleCellValue(double.parse(custKgSums[c].toStringAsFixed(2))));
      }

      // --- HELPER FOR CUSTOMER INCOME ---
      double getCustIncome(Map<String, dynamic> cMap) {
        final invs = cMap['invoices'] as List<dynamic>?;
        if (invs != null && invs.isNotEmpty) {
          double sum = 0.0;
          for (var inv in invs) {
            if (inv is Map) {
              sum += (inv['grandTotal'] ?? 0.0).toDouble();
            }
          }
          if (sum > 0) return sum;
        }
        return (cMap['totalIncome'] ?? 0.0).toDouble();
      }

      double grandTotalIncome = 0.0;
      for (var cust in customerList) {
        grandTotalIncome += getCustIncome(cust);
      }

      final footerHeaderStyle = CellStyle(
        bold: true,
        backgroundColorHex: ExcelColor.fromHexString('#1E293B'),
        fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
      );

      final footerLabelStyle = CellStyle(
        bold: true,
        backgroundColorHex: ExcelColor.fromHexString('#1E293B'),
        fontColorHex: ExcelColor.fromHexString('#F8FAFC'),
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
      );

      final incomeValStyle = CellStyle(
        bold: true,
        backgroundColorHex: ExcelColor.fromHexString('#0F172A'),
        fontColorHex: ExcelColor.fromHexString('#4ADE80'),
        horizontalAlign: HorizontalAlign.Right,
        verticalAlign: VerticalAlign.Center,
      );

      final kgValStyle = CellStyle(
        bold: true,
        backgroundColorHex: ExcelColor.fromHexString('#0F172A'),
        fontColorHex: ExcelColor.fromHexString('#38BDF8'),
        horizontalAlign: HorizontalAlign.Right,
        verticalAlign: VerticalAlign.Center,
      );

      // --- SECTION TOTAL INCOME ---
      // 1. Header Row (Col 3: "Total Income", Col 14+: Outlet Names)
      final incomeHeaderRow = summaryRow + 2;
      setSummaryCell(3, incomeHeaderRow, TextCellValue('Total Income'), style: footerLabelStyle);

      for (int c = 0; c < customerList.length; c++) {
        final cust = customerList[c];
        final custAlias = (cust['aliasName'] ?? cust['customerName'] ?? 'Outlet').toString();
        final cStart = 14 + (c * 2);

        sheet1.merge(
          CellIndex.indexByColumnRow(columnIndex: cStart, rowIndex: incomeHeaderRow),
          CellIndex.indexByColumnRow(columnIndex: cStart + 1, rowIndex: incomeHeaderRow),
        );
        setSummaryCell(cStart, incomeHeaderRow, TextCellValue(custAlias.toUpperCase()), style: footerHeaderStyle);
      }

      // 2. Value Row (Col 3: Grand Total Rp, Col 14+: Outlet Incomes)
      final incomeValRow = summaryRow + 3;
      setSummaryCell(3, incomeValRow, TextCellValue(currencyFormatter.format(grandTotalIncome)), style: incomeValStyle);

      final thousandFormatter = NumberFormat('#,##0', 'id_ID');
      for (int c = 0; c < customerList.length; c++) {
        final cust = customerList[c];
        final cStart = 14 + (c * 2);
        final cIncome = getCustIncome(cust);
        final cIncomeStr = cIncome > 0 ? thousandFormatter.format(cIncome) : ' - ';

        sheet1.merge(
          CellIndex.indexByColumnRow(columnIndex: cStart, rowIndex: incomeValRow),
          CellIndex.indexByColumnRow(columnIndex: cStart + 1, rowIndex: incomeValRow),
        );
        setSummaryCell(cStart, incomeValRow, TextCellValue(cIncomeStr), style: incomeValStyle);
      }

      // --- SECTION TOTAL BERAT (KG) ---
      // 3. Header Row (Col 3: "Total Berat (Kg)", Col 14+: Outlet Names)
      final kgHeaderRow = summaryRow + 5;
      setSummaryCell(3, kgHeaderRow, TextCellValue('Total Berat (Kg)'), style: footerLabelStyle);

      for (int c = 0; c < customerList.length; c++) {
        final cust = customerList[c];
        final custAlias = (cust['aliasName'] ?? cust['customerName'] ?? 'Outlet').toString();
        final cStart = 14 + (c * 2);

        sheet1.merge(
          CellIndex.indexByColumnRow(columnIndex: cStart, rowIndex: kgHeaderRow),
          CellIndex.indexByColumnRow(columnIndex: cStart + 1, rowIndex: kgHeaderRow),
        );
        setSummaryCell(cStart, kgHeaderRow, TextCellValue(custAlias.toUpperCase()), style: footerHeaderStyle);
      }

      // 4. Value Row (Col 3: Grand Total Kg, Col 14+: Outlet Kgs)
      final kgValRow = summaryRow + 6;
      double grandTotalKg = custKgSums.fold(0.0, (s, kg) => s + kg);
      setSummaryCell(3, kgValRow, DoubleCellValue(double.parse(grandTotalKg.toStringAsFixed(2))), style: kgValStyle);

      for (int c = 0; c < customerList.length; c++) {
        final cStart = 14 + (c * 2);
        final cKg = custKgSums[c];

        sheet1.merge(
          CellIndex.indexByColumnRow(columnIndex: cStart, rowIndex: kgValRow),
          CellIndex.indexByColumnRow(columnIndex: cStart + 1, rowIndex: kgValRow),
        );
        setSummaryCell(cStart, kgValRow, DoubleCellValue(double.parse(cKg.toStringAsFixed(2))), style: kgValStyle);
      }

      // Set Column Widths
      sheet1.setColumnWidth(0, 6.0);
      sheet1.setColumnWidth(1, 32.0);
      sheet1.setColumnWidth(2, 8.0);
      sheet1.setColumnWidth(3, 20.0);
      sheet1.setColumnWidth(4, 18.0);
      sheet1.setColumnWidth(5, 10.0);
      sheet1.setColumnWidth(6, 18.0);
      sheet1.setColumnWidth(7, 8.0);
      sheet1.setColumnWidth(8, 8.0);
      sheet1.setColumnWidth(9, 8.0);
      sheet1.setColumnWidth(10, 8.0);
      sheet1.setColumnWidth(11, 8.0);
      sheet1.setColumnWidth(12, 18.0);
      sheet1.setColumnWidth(13, 16.0);

      for (int c = 0; c < customerList.length; c++) {
        final cStart = 14 + (c * 2);
        sheet1.setColumnWidth(cStart, 9.0);
        sheet1.setColumnWidth(cStart + 1, 10.0);
      }

      // --- SHEET 2: Rincian Invoice ERP ---
      String sheet2Name = 'Rincian Invoice ERP';
      Sheet sheet2 = excel[sheet2Name];

      sheet2.appendRow([
        TextCellValue('NO'),
        TextCellValue('NO. INVOICE / PO'),
        TextCellValue('PELANGGAN / OUTLET'),
        TextCellValue('TGL INVOICE ERP'),
        TextCellValue('DETAIL ITEM & QTY'),
        TextCellValue('TOTAL QTY'),
        TextCellValue('GRAND TOTAL (RP)'),
      ]);

      int rowNo = 1;
      for (var r in _erpRecords) {
        if (_selectedCustomer != null && r['customerId'] != _selectedCustomer!.id) {
          continue;
        }
        final customerName = r['customerName'] ?? 'Unknown Customer';
        final invoices = r['invoices'] as List<dynamic>? ?? [];

        for (var inv in invoices) {
          DateTime? erpInputDate;
          if (inv['erpSyncDate'] != null && inv['erpSyncDate'] is Timestamp) {
            erpInputDate = (inv['erpSyncDate'] as Timestamp).toDate();
          } else if (inv['date'] != null && inv['date'] is Timestamp) {
            erpInputDate = (inv['date'] as Timestamp).toDate();
          }

          if (_selectedDate != null && erpInputDate != null) {
            if (erpInputDate.year != _selectedDate!.year ||
                erpInputDate.month != _selectedDate!.month ||
                erpInputDate.day != _selectedDate!.day) {
              continue;
            }
          }

          final invoiceNo = inv['invoiceNo']?.toString() ?? '-';
          final grandTotal = (inv['grandTotal'] ?? 0.0).toDouble();
          final items = inv['items'] as List<dynamic>? ?? [];

          double totalQty = 0;
          List<String> itemStrings = [];
          for (var item in items) {
            final pName = item['productName'] ?? item['productId'] ?? '';
            final q = (item['qty'] ?? 0.0).toDouble();
            totalQty += q;
            itemStrings.add('$pName (${q.toStringAsFixed(0)} pcs)');
          }

          final dateStr = erpInputDate != null ? dateFormatter.format(erpInputDate) : '-';

          sheet2.appendRow([
            IntCellValue(rowNo++),
            TextCellValue(invoiceNo),
            TextCellValue(customerName.toString()),
            TextCellValue(dateStr),
            TextCellValue(itemStrings.join(', ')),
            DoubleCellValue(totalQty),
            DoubleCellValue(grandTotal),
          ]);
        }
      }

      List<int>? fileBytes = excel.encode();
      if (fileBytes != null) {
        final bytes = Uint8List.fromList(fileBytes);
        final fileName = 'Laporan_ERP_Stok_$_selectedMonthYear.xlsx'.replaceAll(' ', '_');

        // Download file secara cross-platform (Web langsung browser download, Mobile via share/save)
        await downloadFileBytes(
          bytes: bytes,
          fileName: fileName,
          mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('🎉 Berhasil mengekspor Excel: $fileName'),
              backgroundColor: Colors.green,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal mengekspor Excel: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  double _getProductSoldQty(Map<String, dynamic> prodSales, String productId, bool showPcs, double sizeGrams) {
    final record = prodSales[productId];
    if (record == null) return 0.0;
    if (record is Map) {
      if (showPcs) {
        return (record['pcs'] ?? 0.0).toDouble();
      } else {
        return (record['kg'] ?? 0.0).toDouble();
      }
    } else if (record is num) {
      // Fallback for older flat num format
      final double pcs = record.toDouble();
      if (showPcs) {
        return pcs;
      } else {
        return pcs * (sizeGrams / 1000.0);
      }
    }
    return 0.0;
  }

  String _getPreviousMonthYear(String currentMonthYear) {
    final parts = currentMonthYear.split('-');
    if (parts.length != 2) return currentMonthYear;
    int month = int.tryParse(parts[0]) ?? 1;
    int year = int.tryParse(parts[1]) ?? 2026;

    if (month == 1) {
      month = 12;
      year -= 1;
    } else {
      month -= 1;
    }

    final mStr = month.toString().padLeft(2, '0');
    return '$mStr-$year';
  }

  Future<Map<String, double>> _calculatePrevMonthStockAkhir(String prevMonthYear) async {
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final stockProvider = Provider.of<StockProvider>(context, listen: false);
    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final products = productProvider.products;

    final prevErpRecords = await trProvider.getMonthlyErpSummary(prevMonthYear);
    final prevInitialStocks = await stockProvider.fetchInitialStocks(prevMonthYear);
    final prevWeeklyMap = stockProvider.getWeeklySummary(prevMonthYear);

    // 1. Hitung penjualan masing-masing produk di bulan lalu
    final Map<String, Map<String, double>> salesMap = {};
    for (var prod in products) {
      final String ownId = prod.id.toString().trim().toLowerCase();
      final String ownName = prod.name.toString().trim().toLowerCase();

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

      for (var r in prevErpRecords) {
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
            ownPenjualan += _getProductSoldQty(prodSales, prod.id, true, prod.sizeGrams);
          }
        }
      }
      salesMap[prod.id] = {'penjualan': ownPenjualan, 'sample': ownSample};
    }

    // 2. Hitung Stok Akhir per Group Key untuk Produk Induk
    final Map<String, double> groupStockAkhirMap = {};
    for (var prod in products) {
      if (!_isProductInduk(prod, products)) continue;
      final groupKey = _getProductGroupKey(prod);
      final initialStockVal = prevInitialStocks[prod.id] ?? 0.0;

      double totalGroupPenjualan = salesMap[prod.id]?['penjualan'] ?? 0.0;
      double totalGroupSample = salesMap[prod.id]?['sample'] ?? 0.0;

      for (var otherProd in products) {
        if (otherProd.id != prod.id && _getProductGroupKey(otherProd) == groupKey) {
          totalGroupPenjualan += salesMap[otherProd.id]?['penjualan'] ?? 0.0;
          totalGroupSample += salesMap[otherProd.id]?['sample'] ?? 0.0;
        }
      }

      final totalKeluarPcs = totalGroupPenjualan + totalGroupSample;
      final wMap = _getGroupWeeklyMap(prod, prevWeeklyMap, products);
      final totalMasukPcs = (wMap[1] ?? 0.0) + (wMap[2] ?? 0.0) + (wMap[3] ?? 0.0) + (wMap[4] ?? 0.0) + (wMap[5] ?? 0.0);

      final stockAkhirPcs = initialStockVal + totalMasukPcs - totalKeluarPcs;
      groupStockAkhirMap[groupKey] = stockAkhirPcs;
    }

    // 3. Masukkan stok akhir ke prevStockAkhirMap:
    // Sesuai Konsep A (Stok Fisik Gabungan):
    // Baik Induk maupun Varian (anak) dalam grup yang sama mendapatkan Stok Akhir fisik yang SAMA!
    final Map<String, double> prevStockAkhirMap = {};
    for (var prod in products) {
      final groupKey = _getProductGroupKey(prod);
      if (groupStockAkhirMap.containsKey(groupKey)) {
        prevStockAkhirMap[prod.id] = groupStockAkhirMap[groupKey]!;
      } else {
        final initialStockVal = prevInitialStocks[prod.id] ?? 0.0;
        final ownKeluar = (salesMap[prod.id]?['penjualan'] ?? 0.0) + (salesMap[prod.id]?['sample'] ?? 0.0);
        final wMap = _getGroupWeeklyMap(prod, prevWeeklyMap, products);
        final totalMasukPcs = (wMap[1] ?? 0.0) + (wMap[2] ?? 0.0) + (wMap[3] ?? 0.0) + (wMap[4] ?? 0.0) + (wMap[5] ?? 0.0);
        prevStockAkhirMap[prod.id] = initialStockVal + totalMasukPcs - ownKeluar;
      }
    }

    return prevStockAkhirMap;
  }

  Future<void> _copyPrevMonthStockAkhir() async {
    final prevMonth = _getPreviousMonthYear(_selectedMonthYear);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Row(
          children: const [
            Icon(Icons.history_toggle_off_rounded, color: Color(0xFF38BDF8)),
            SizedBox(width: 8),
            Text('Salin Stok Akhir Bulan Lalu', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          'Apakah Anda yakin ingin menyalin Stok Akhir bulan $prevMonth sebagai Stok Awal bulan $_selectedMonthYear?',
          style: const TextStyle(color: Color(0xFF94A3B8)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Salin Stok Awal'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _loadingErp = true);
      try {
        final stockProvider = Provider.of<StockProvider>(context, listen: false);
        final prevStocks = await _calculatePrevMonthStockAkhir(prevMonth);
        await stockProvider.saveInitialStocks(_selectedMonthYear, prevStocks);
        await _loadErpData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Stok awal bulan $_selectedMonthYear berhasil di-update dari Stok Akhir bulan $prevMonth!'),
              backgroundColor: Colors.teal,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal menyalin stok akhir: $e'), backgroundColor: Colors.redAccent),
          );
        }
      } finally {
        setState(() => _loadingErp = false);
      }
    }
  }

  void _showEditTargetDialog() {
    final TextEditingController targetController = TextEditingController(
      text: _monthlyTarget.toInt().toString(),
    );
    String targetMonth = _selectedMonthYear;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          bool isSaving = false;
          return StatefulBuilder(
            builder: (context, setInnerState) {
              return AlertDialog(
                backgroundColor: const Color(0xFF1E293B),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: Color(0xFF38BDF8), width: 1.2),
                ),
                title: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF38BDF8).withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.track_changes_rounded, color: Color(0xFF38BDF8), size: 22),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Atur Target Bulanan',
                        style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                content: SizedBox(
                  width: 380,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Target Penjualan Cabang Jawa Tengah',
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                      ),
                      const SizedBox(height: 14),
                      // Periode Picker
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white.withOpacity(0.08)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Periode Target:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                            DropdownButton<String>(
                              value: targetMonth,
                              dropdownColor: const Color(0xFF1E293B),
                              style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13),
                              underline: const SizedBox(),
                              items: _getMonthOptions().map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                              onChanged: isSaving ? null : (val) async {
                                if (val != null) {
                                  setInnerState(() => targetMonth = val);
                                  final t = await _firebaseService.getMonthlyTarget(val);
                                  targetController.text = t.toInt().toString();
                                  setInnerState(() {});
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text('Nominal Target (Rp):', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      TextField(
                        controller: targetController,
                        enabled: !isSaving,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.greenAccent, fontSize: 16, fontWeight: FontWeight.bold),
                        decoration: InputDecoration(
                          prefixText: 'Rp ',
                          prefixStyle: const TextStyle(color: Colors.greenAccent, fontSize: 16, fontWeight: FontWeight.bold),
                          filled: true,
                          fillColor: const Color(0xFF0F172A),
                          hintText: '310947810',
                          hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 14),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '* Target tersimpan di database dan berlaku untuk seluruh laporan cabang.',
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 11, fontStyle: FontStyle.italic),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: isSaving ? null : () => Navigator.pop(ctx),
                    child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
                  ),
                  ElevatedButton.icon(
                    icon: isSaving
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.save_rounded, size: 18),
                    label: Text(isSaving ? 'Menyimpan...' : 'Simpan Target'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0284C7),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                    onPressed: isSaving ? null : () async {
                      final cleanStr = targetController.text.replaceAll(RegExp(r'[^0-9]'), '');
                      final val = double.tryParse(cleanStr) ?? 0.0;
                      if (val <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Nominal target harus lebih dari 0!'), backgroundColor: Colors.orange),
                        );
                        return;
                      }
                      setInnerState(() => isSaving = true);
                      try {
                        await _firebaseService.setMonthlyTarget(targetMonth, val);
                        if (targetMonth == _selectedMonthYear) {
                          setState(() => _monthlyTarget = val);
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Target $targetMonth berhasil disimpan: ${currencyFormatter.format(val)}'),
                              backgroundColor: Colors.green,
                            ),
                          );
                        }
                      } catch (e) {
                        setInnerState(() => isSaving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Gagal menyimpan target: $e'),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      }
                    },
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  void _showSetInitialStockDialog() {
    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final stockProvider = Provider.of<StockProvider>(context, listen: false);
    final products = productProvider.products;

    // Build controllers map pre-filled with current initial stock values
    final Map<String, TextEditingController> controllers = {};
    for (var prod in products) {
      final currentVal = _initialStocks[prod.id] ?? prod.stock.toDouble();
      controllers[prod.id] = TextEditingController(text: currentVal.toStringAsFixed(0));
    }

    String searchQuery = '';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final filteredProducts = products.where((p) {
              if (searchQuery.isEmpty) return true;
              return p.name.toLowerCase().contains(searchQuery.toLowerCase());
            }).toList();

            return Dialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Container(
                width: 600,
                height: 600,
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Dialog Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Set Stok Awal Bulan',
                              style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Periode: $_selectedMonthYear',
                              style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white54),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Search Bar
                    TextField(
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Cari produk...',
                        hintStyle: const TextStyle(color: Color(0xFF64748B)),
                        prefixIcon: const Icon(Icons.search, color: Color(0xFF64748B)),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      onChanged: (val) => setDialogState(() => searchQuery = val),
                    ),
                    const SizedBox(height: 12),

                    // Auto-fill buttons
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            final prevMonth = _getPreviousMonthYear(_selectedMonthYear);
                            final prevStocks = await _calculatePrevMonthStockAkhir(prevMonth);
                            for (var prod in products) {
                              final val = prevStocks[prod.id] ?? 0.0;
                              controllers[prod.id]!.text = val.toStringAsFixed(0);
                            }
                            setDialogState(() {});
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Stok awal diisi dari Stok Akhir bulan $prevMonth!'), backgroundColor: Colors.teal),
                              );
                            }
                          },
                          icon: const Icon(Icons.history_toggle_off_rounded, size: 16),
                          label: Text('Salin Stok Akhir (${_getPreviousMonthYear(_selectedMonthYear)})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.greenAccent,
                            side: const BorderSide(color: Colors.greenAccent),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            for (var prod in products) {
                              controllers[prod.id]!.text = prod.stock.toStringAsFixed(0);
                            }
                            setDialogState(() {});
                          },
                          icon: const Icon(Icons.auto_fix_high, size: 16),
                          label: const Text('Isi dari Stok Master', style: TextStyle(fontSize: 12)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF38BDF8),
                            side: const BorderSide(color: Color(0xFF38BDF8)),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            for (var prod in products) {
                              controllers[prod.id]!.text = '0';
                            }
                            setDialogState(() {});
                          },
                          icon: const Icon(Icons.restart_alt, size: 16),
                          label: const Text('Reset Semua ke 0', style: TextStyle(fontSize: 12)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.orangeAccent,
                            side: const BorderSide(color: Colors.orangeAccent),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Product list with editable stock
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: ListView.separated(
                          padding: const EdgeInsets.all(8),
                          itemCount: filteredProducts.length,
                          separatorBuilder: (_, __) => Divider(color: Colors.white.withOpacity(0.05), height: 1),
                          itemBuilder: (ctx, i) {
                            final prod = filteredProducts[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(prod.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                                        Wrap(
                                          spacing: 6,
                                          children: [
                                            Text('Master: ${prod.stock.toStringAsFixed(0)} pcs', style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                            if (prod.kodeInduk.isNotEmpty && prod.kodeInduk != prod.id)
                                              Text('• Induk: ${prod.kodeInduk}', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.w500)),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  SizedBox(
                                    width: 120,
                                    child: TextField(
                                      controller: controllers[prod.id],
                                      keyboardType: TextInputType.number,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                                      decoration: InputDecoration(
                                        filled: true,
                                        fillColor: const Color(0xFF1E293B),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 2)),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                        suffixText: 'pcs',
                                        suffixStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                      ),
                                      onChanged: (val) {
                                        final currentKode = prod.kodeInduk.trim().isNotEmpty
                                            ? prod.kodeInduk.trim().toLowerCase()
                                            : prod.id.trim().toLowerCase();

                                        for (var p in products) {
                                          final pKode = p.kodeInduk.trim().isNotEmpty
                                              ? p.kodeInduk.trim().toLowerCase()
                                              : p.id.trim().toLowerCase();
                                          if (pKode == currentKode && p.id != prod.id) {
                                            controllers[p.id]?.text = val;
                                          }
                                        }
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Action buttons
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Batal', style: TextStyle(color: Colors.white54)),
                        ),
                        const SizedBox(width: 12),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF38BDF8),
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: () async {
                            final Map<String, double> stocksToSave = {};
                            for (var prod in products) {
                              final val = double.tryParse(controllers[prod.id]!.text) ?? 0.0;
                              stocksToSave[prod.id] = val;
                            }
                            await stockProvider.saveInitialStocks(_selectedMonthYear, stocksToSave);
                            Navigator.pop(ctx);
                            _loadErpData();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Stok awal bulan $_selectedMonthYear berhasil disimpan!'),
                                backgroundColor: Colors.teal,
                              ),
                            );
                          },
                          icon: const Icon(Icons.save_rounded, size: 18),
                          label: const Text('Simpan Stok Awal', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDatePickerFilter() {
    return InkWell(
      onTap: () async {
        final now = DateTime.now();
        final parts = _selectedMonthYear.split('-');
        int initYear = now.year;
        int initMonth = now.month;
        if (parts.length == 2) {
          initMonth = int.tryParse(parts[0]) ?? now.month;
          initYear = int.tryParse(parts[1]) ?? now.year;
        }
        final initialDate = _selectedDate ?? DateTime(initYear, initMonth, DateTime.now().day <= 28 ? DateTime.now().day : 1);
        final picked = await showDatePicker(
          context: context,
          initialDate: initialDate,
          firstDate: DateTime(2020),
          lastDate: DateTime(2030),
          helpText: 'PILIH TANGGAL INPUT MENU ERP',
          builder: (context, child) {
            return Theme(
              data: Theme.of(context).copyWith(
                colorScheme: const ColorScheme.dark(
                  primary: Color(0xFF38BDF8),
                  onPrimary: Colors.black,
                  surface: Color(0xFF1E293B),
                  onSurface: Colors.white,
                ),
                dialogBackgroundColor: const Color(0xFF0F172A),
              ),
              child: child!,
            );
          },
        );
        if (picked != null) {
          final newMonthYear = DateFormat('MM-yyyy').format(picked);
          setState(() {
            _selectedDate = picked;
            if (_selectedMonthYear != newMonthYear) {
              _selectedMonthYear = newMonthYear;
              _loadErpData();
            }
          });
        }
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: _selectedDate != null ? const Color(0xFF0284C7).withOpacity(0.25) : const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _selectedDate != null ? const Color(0xFF38BDF8) : const Color(0xFF334155)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_rounded, color: _selectedDate != null ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8), size: 15),
            const SizedBox(width: 6),
            Text(
              _selectedDate != null ? 'Tgl ERP: ${DateFormat('dd-MM-yyyy').format(_selectedDate!)}' : 'Tgl ERP: Semua',
              style: TextStyle(
                color: _selectedDate != null ? const Color(0xFF38BDF8) : Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
            if (_selectedDate != null) ...[
              const SizedBox(width: 6),
              InkWell(
                onTap: () => setState(() => _selectedDate = null),
                child: const Icon(Icons.cancel_rounded, color: Colors.amberAccent, size: 16),
              ),
            ] else ...[
              const SizedBox(width: 4),
              const Icon(Icons.arrow_drop_down, color: Color(0xFF94A3B8), size: 18),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final productProvider = Provider.of<ProductProvider>(context);
    final customerProvider = Provider.of<CustomerProvider>(context);
    final stockProvider = Provider.of<StockProvider>(context);

    final products = productProvider.products;
    final weeklyMap = stockProvider.getWeeklySummary(_selectedMonthYear);

    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Section
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text(
                    'Stok Opname & ERP Cabang',
                    style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Monitoring Pergerakan Stok Awal, Influx Masuk Mingguan (M1-M5), & Saldo Akhir',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                ],
              ),
              // 3-Dots Popup Menu Button for ERP Actions
              PopupMenuButton<String>(
                tooltip: 'Menu Fitur ERP',
                color: const Color(0xFF1E293B),
                elevation: 6,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: Color(0xFF334155)),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF38BDF8)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.more_vert_rounded, color: Color(0xFF38BDF8), size: 20),
                      SizedBox(width: 6),
                      Text(
                        'Aksi ERP',
                        style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                onSelected: (val) {
                  if (val == 'set_initial') _showSetInitialStockDialog();
                  if (val == 'set_target') _showEditTargetDialog();
                  if (val == 'copy_prev') _copyPrevMonthStockAkhir();
                  if (val == 'refresh') {
                    productProvider.fetchProducts();
                    _loadErpData();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Data berhasil di-refresh!'), backgroundColor: Colors.teal),
                    );
                  }
                  if (val == 'print_pdf') _printPdfErp();
                  if (val == 'export_excel') _exportToExcelErp();
                },
                itemBuilder: (ctx) => [
                  const PopupMenuItem<String>(
                    value: 'set_target',
                    child: Row(
                      children: [
                        Icon(Icons.flag_rounded, color: Color(0xFFF59E0B), size: 18),
                        SizedBox(width: 10),
                        Text('Atur Target Bulanan', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'set_initial',
                    child: Row(
                      children: [
                        Icon(Icons.edit_note_rounded, color: Color(0xFF38BDF8), size: 18),
                        SizedBox(width: 10),
                        Text('Set Stok Awal Bulan', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'copy_prev',
                    child: Row(
                      children: [
                        Icon(Icons.history_toggle_off_rounded, color: Colors.greenAccent, size: 18),
                        SizedBox(width: 10),
                        Text('Salin Stok Akhir Bulan Lalu', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'refresh',
                    child: Row(
                      children: [
                        Icon(Icons.refresh_rounded, color: Colors.amberAccent, size: 18),
                        SizedBox(width: 10),
                        Text('Refresh Data', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(height: 1),
                  const PopupMenuItem<String>(
                    value: 'export_excel',
                    child: Row(
                      children: [
                        Icon(Icons.table_chart_rounded, color: Colors.greenAccent, size: 18),
                        SizedBox(width: 10),
                        Text('Export Excel (.xlsx)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'print_pdf',
                    child: Row(
                      children: [
                        Icon(Icons.print_rounded, color: Color(0xFF38BDF8), size: 18),
                        SizedBox(width: 10),
                        Text('Cetak ERP PDF', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Control Bar: Periode, Date Filter, Customer Filter, Pcs/Kg Toggle
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 8.0),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withOpacity(0.05)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  InkWell(
                    onTap: () async {
                      final picked = await _showMonthYearPicker(context, _selectedMonthYear);
                      if (picked != null && picked != _selectedMonthYear) {
                        setState(() => _selectedMonthYear = picked);
                        _loadErpData();
                      }
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.calendar_month_rounded, color: Color(0xFF38BDF8), size: 16),
                          const SizedBox(width: 6),
                          Text(
                            'Periode: $_selectedMonthYear',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.arrow_drop_down_rounded, color: Color(0xFF38BDF8), size: 18),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Specific Date Filter (Calendar Picker)
                  _buildDatePickerFilter(),
                  const SizedBox(width: 14),

                  const Icon(Icons.store_rounded, color: Color(0xFF38BDF8), size: 18),
                  const SizedBox(width: 6),
                  const Text('Outlet/Customer:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                  const SizedBox(width: 6),
                  SearchableCustomerFilter(
                    selectedCustomer: _selectedCustomer,
                    customers: customerProvider.customers,
                    onSelected: (val) => setState(() => _selectedCustomer = val),
                  ),
                  const SizedBox(width: 14),

                  // Product Search
                  SizedBox(
                    width: 170,
                    child: TextField(
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Cari barang...',
                        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 16),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      ),
                      onChanged: (val) => setState(() => _searchQuery = val),
                    ),
                  ),
                  const SizedBox(width: 14),

                  // Toggle Pcs vs Kg
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        ElevatedButton(
                          onPressed: () => setState(() => _showPcs = true),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            backgroundColor: _showPcs ? const Color(0xFF0284C7) : Colors.transparent,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                          ),
                          child: const Text('PCS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                        ElevatedButton(
                          onPressed: () => setState(() => _showPcs = false),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            backgroundColor: !_showPcs ? const Color(0xFF0284C7) : Colors.transparent,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                          ),
                          child: const Text('KG', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Tab selector: Stok Matrix vs Detail Invoice
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withOpacity(0.05)),
            ),
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _activeTab = 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                        color: _activeTab == 0 ? const Color(0xFF0284C7) : Colors.transparent,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.table_chart_rounded, size: 16, color: _activeTab == 0 ? Colors.white : const Color(0xFF64748B)),
                          const SizedBox(width: 6),
                          Text('Stok Matrix', style: TextStyle(
                            color: _activeTab == 0 ? Colors.white : const Color(0xFF64748B),
                            fontWeight: FontWeight.bold, fontSize: 12.5,
                          )),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _activeTab = 1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                        color: _activeTab == 1 ? const Color(0xFF0284C7) : Colors.transparent,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.receipt_long_rounded, size: 16, color: _activeTab == 1 ? Colors.white : const Color(0xFF64748B)),
                          const SizedBox(width: 6),
                          Text('Detail Invoice ERP', style: TextStyle(
                            color: _activeTab == 1 ? Colors.white : const Color(0xFF64748B),
                            fontWeight: FontWeight.bold, fontSize: 12.5,
                          )),
                          if (_erpRecords.isNotEmpty)
                            Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: _activeTab == 1 ? Colors.white.withOpacity(0.2) : const Color(0xFF334155),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${_getTotalInvoiceCount()}',
                                style: TextStyle(color: _activeTab == 1 ? Colors.white : const Color(0xFF94A3B8), fontSize: 10.5, fontWeight: FontWeight.bold),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Main Content Area
          Expanded(
            child: _activeTab == 0
                ? _buildStockMatrixTab(products, weeklyMap, stockProvider)
                : _buildInvoiceDetailTab(),
          ),
        ],
      ),
    );
  }

  int _getTotalInvoiceCount() {
    int count = 0;
    for (var r in _erpRecords) {
      if (_selectedCustomer != null && r['customerId'] != _selectedCustomer!.id) {
        continue;
      }
      final invoices = r['invoices'] as List<dynamic>?;
      if (invoices == null) continue;
      for (var inv in invoices) {
        if (inv is! Map) continue;
        if (_selectedDate != null) {
          final Timestamp? erpTs = inv['erpSyncDate'] as Timestamp? ?? inv['date'] as Timestamp?;
          final erpDate = erpTs?.toDate();
          if (erpDate == null) continue;
          if (erpDate.year != _selectedDate!.year ||
              erpDate.month != _selectedDate!.month ||
              erpDate.day != _selectedDate!.day) {
            continue;
          }
        }
        count++;
      }
    }
    return count;
  }

  Widget _buildStockMatrixTab(List products, Map weeklyMap, dynamic stockProvider) {
    final filteredProducts = products.where((p) {
      if (_searchQuery.isEmpty) return true;
      return p.name.toLowerCase().contains(_searchQuery.toLowerCase());
    }).toList();

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: _loadingErp || stockProvider.isLoading
          ? const Center(child: CircularProgressIndicator())
          : Scrollbar(
              controller: _horizontalScrollController,
              thumbVisibility: true,
              trackVisibility: true,
              child: SingleChildScrollView(
                scrollDirection: Axis.vertical,
                child: SingleChildScrollView(
                  controller: _horizontalScrollController,
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowHeight: 44,
                    dataRowMaxHeight: 48,
                    columnSpacing: 10,
                    horizontalMargin: 12,
                    columns: const [
                      DataColumn(
                        label: Text('NAMA PRODUK', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12)),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Stok Awal Bulan', child: Text('STOK AWAL', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Total Penjualan', child: Text('TOT. JUAL', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Sample Bonus', child: Text('SAMPLE', style: TextStyle(color: Colors.purpleAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Total Barang Keluar (Jual + Sample)', child: Text('TOT. KELUAR', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Minggu 1', child: Text('M1', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Minggu 2', child: Text('M2', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Minggu 3', child: Text('M3', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Minggu 4', child: Text('M4', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Minggu 5', child: Text('M5', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Total Barang Masuk (M1-M5)', child: Text('TOT. MASUK', style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      DataColumn(
                        label: Tooltip(message: 'Total Stok Akhir', child: Text('STOK AKHIR', style: TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                    ],
                    rows: List.generate(filteredProducts.length, (idx) {
                      final prod = filteredProducts[idx];
                      final wMap = _getGroupWeeklyMap(prod, weeklyMap, products);
                      final stats = _calculateProductStats(prod, wMap, products, rawWeeklyMap: weeklyMap);

                      final fmt = _showPcs ? 0 : 2;

                      final totalPenjualan = stats['totalPenjualan']!;
                      final stockBefore = stats['stockBefore']!;
                      final sampleBonus = stats['sampleBonus']!;
                      final totalKeluar = stats['totalKeluar']!;
                      final m1 = stats['m1']!;
                      final m2 = stats['m2']!;
                      final m3 = stats['m3']!;
                      final m4 = stats['m4']!;
                      final m5 = stats['m5']!;
                      final totalMasuk = stats['totalMasuk']!;
                      final stockAkhir = stats['stockAkhir']!;

                      return DataRow(
                        cells: [
                          DataCell(Text(prod.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12))),
                          DataCell(Text(stockBefore.toStringAsFixed(fmt), style: const TextStyle(color: Colors.white70, fontSize: 12))),
                          DataCell(Text(totalPenjualan.toStringAsFixed(fmt), style: TextStyle(color: totalPenjualan > 0 ? const Color(0xFF38BDF8) : Colors.white70, fontWeight: totalPenjualan > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(Text(sampleBonus.toStringAsFixed(fmt), style: TextStyle(color: sampleBonus > 0 ? Colors.purpleAccent : Colors.white70, fontWeight: sampleBonus > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(Text(totalKeluar.toStringAsFixed(fmt), style: TextStyle(color: totalKeluar > 0 ? Colors.redAccent : Colors.white70, fontWeight: totalKeluar > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(Text(m1.toStringAsFixed(fmt), style: TextStyle(color: m1 > 0 ? const Color(0xFF38BDF8) : Colors.white38, fontWeight: m1 > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(Text(m2.toStringAsFixed(fmt), style: TextStyle(color: m2 > 0 ? const Color(0xFF38BDF8) : Colors.white38, fontWeight: m2 > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(Text(m3.toStringAsFixed(fmt), style: TextStyle(color: m3 > 0 ? const Color(0xFF38BDF8) : Colors.white38, fontWeight: m3 > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(Text(m4.toStringAsFixed(fmt), style: TextStyle(color: m4 > 0 ? const Color(0xFF38BDF8) : Colors.white38, fontWeight: m4 > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(Text(m5.toStringAsFixed(fmt), style: TextStyle(color: m5 > 0 ? const Color(0xFF38BDF8) : Colors.white38, fontWeight: m5 > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(Text(totalMasuk.toStringAsFixed(fmt), style: TextStyle(color: totalMasuk > 0 ? Colors.amberAccent : Colors.white70, fontWeight: totalMasuk > 0 ? FontWeight.bold : FontWeight.normal, fontSize: 12))),
                          DataCell(
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.green.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: Colors.greenAccent.withOpacity(0.5)),
                              ),
                              child: Text(
                                stockAkhir.toStringAsFixed(fmt),
                                style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                            ),
                          ),
                        ],
                      );
                    }),
                  ),
                ),
              ),
            ),
    );
  }

  int _safeParseInvoiceInt(dynamic val) {
    if (val == null) return 0;
    if (val is int) return val;
    if (val is num) return val.toInt();
    final str = val.toString();
    final digits = RegExp(r'\d+').stringMatch(str);
    if (digits != null) {
      return int.tryParse(digits) ?? 0;
    }
    return 0;
  }

  Widget _buildInvoiceDetailTab() {
    final productProvider = Provider.of<ProductProvider>(context);

    if (_loadingErp) {
      return const Center(child: CircularProgressIndicator());
    }

    // Filter ERP records by selected customer & selected date
    final List<Map<String, dynamic>> filteredRecords = [];

    for (var r in _erpRecords) {
      if (_selectedCustomer != null && r['customerId'] != _selectedCustomer!.id) {
        continue;
      }

      final invoices = List<dynamic>.from(r['invoices'] ?? []);
      final List<Map<String, dynamic>> matchingInvoices = [];

      for (var inv in invoices) {
        if (inv is! Map) continue;
        final invMap = Map<String, dynamic>.from(inv);
        final Timestamp? erpTs = invMap['erpSyncDate'] as Timestamp? ?? invMap['date'] as Timestamp?;
        final invErpDate = erpTs?.toDate();

        if (_selectedDate != null) {
          if (invErpDate == null) continue;
          if (invErpDate.year != _selectedDate!.year ||
              invErpDate.month != _selectedDate!.month ||
              invErpDate.day != _selectedDate!.day) {
            continue;
          }
        }
        matchingInvoices.add(invMap);
      }

      if (matchingInvoices.isNotEmpty) {
        double custIncome = 0.0;
        final Map<String, Map<String, double>> custProducts = {};

        for (var inv in matchingInvoices) {
          custIncome += (inv['grandTotal'] ?? 0.0).toDouble();
          final items = List<dynamic>.from(inv['items'] ?? []);
          for (var item in items) {
            if (item is! Map) continue;
            final itemMap = Map<String, dynamic>.from(item);
            final productId = (itemMap['productId'] ?? '').toString();
            final qty = ((itemMap['qty'] ?? 0.0) as num).toDouble();
            final weightKg = ((itemMap['weightKg'] ?? 0.0) as num).toDouble();

            if (!custProducts.containsKey(productId)) {
              custProducts[productId] = {'pcs': 0.0, 'kg': 0.0};
            }
            custProducts[productId]!['pcs'] = custProducts[productId]!['pcs']! + qty;
            custProducts[productId]!['kg'] = custProducts[productId]!['kg']! + weightKg;
          }
        }

        final recCopy = Map<String, dynamic>.from(r);
        recCopy['invoices'] = matchingInvoices;
        recCopy['totalIncome'] = custIncome;
        recCopy['products'] = custProducts;
        filteredRecords.add(recCopy);
      }
    }

    if (filteredRecords.isEmpty) {
      final String emptySubtext = _selectedDate != null
          ? 'pada tanggal ${DateFormat('dd-MM-yyyy').format(_selectedDate!)}'
          : 'pada periode $_selectedMonthYear';

      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withOpacity(0.05)),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.receipt_long_rounded, size: 64, color: Colors.white.withOpacity(0.1)),
              const SizedBox(height: 16),
              Text(
                'Belum ada invoice yang masuk ERP\n$emptySubtext',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 14),
              ),
              const SizedBox(height: 8),
              const Text(
                'Set Status ERP di Histori Transaksi untuk memasukkan invoice',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF475569), fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }
    filteredRecords.sort((a, b) => (a['customerName'] ?? '').toString().compareTo((b['customerName'] ?? '').toString()));

    // Calculate Summary stats for Detail Invoice ERP tab
    double grandTotalIncome = 0.0;
    double grandTotalWeightKg = 0.0;

    for (var record in filteredRecords) {
      grandTotalIncome += (record['totalIncome'] ?? 0.0).toDouble();
      final invoices = List<dynamic>.from(record['invoices'] ?? []);
      for (var inv in invoices) {
        if (inv is! Map) continue;
        final items = List<dynamic>.from(inv['items'] ?? []);
        for (var item in items) {
          if (item is! Map) continue;
          final itemMap = Map<String, dynamic>.from(item);
          grandTotalWeightKg += ((itemMap['weightKg'] ?? 0.0) as num).toDouble();
        }
      }
    }

    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 950;
            final targetAmount = _monthlyTarget;
            final achievementPct = targetAmount > 0 ? (grandTotalIncome / targetAmount) * 100 : 0.0;
            final diffAmount = grandTotalIncome - targetAmount;

            Widget cardIncome = Container(
              padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.greenAccent.withOpacity(0.3)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: EdgeInsets.all(isWide ? 8 : 6),
                    decoration: BoxDecoration(
                      color: Colors.green.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.attach_money_rounded, color: Colors.greenAccent, size: isWide ? 20 : 16),
                  ),
                  SizedBox(width: isWide ? 10 : 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Total Income ERP', style: TextStyle(color: const Color(0xFF94A3B8), fontSize: isWide ? 11 : 9.5, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            currencyFormatter.format(grandTotalIncome),
                            style: TextStyle(color: Colors.greenAccent, fontSize: isWide ? 15 : 13.5, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );

            Widget cardWeight = Container(
              padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: EdgeInsets.all(isWide ? 8 : 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withOpacity(0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.scale_rounded, color: const Color(0xFF38BDF8), size: isWide ? 20 : 16),
                  ),
                  SizedBox(width: isWide ? 10 : 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(isWide ? 'Total Berat ERP (Kg)' : 'Total Berat (Kg)', style: TextStyle(color: const Color(0xFF94A3B8), fontSize: isWide ? 11 : 9.5, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${grandTotalWeightKg.toStringAsFixed(2)} Kg',
                            style: TextStyle(color: const Color(0xFF38BDF8), fontSize: isWide ? 15 : 13.5, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );

            Widget cardTarget = Container(
              padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: EdgeInsets.all(isWide ? 8 : 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withOpacity(0.18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.flag_rounded, color: const Color(0xFFF59E0B), size: isWide ? 20 : 16),
                  ),
                  SizedBox(width: isWide ? 10 : 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isWide ? 'Target Bulan ($_selectedMonthYear)' : 'Target ($_selectedMonthYear)',
                          style: TextStyle(color: const Color(0xFF94A3B8), fontSize: isWide ? 11 : 9.5, fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            currencyFormatter.format(targetAmount),
                            style: TextStyle(color: const Color(0xFFF59E0B), fontSize: isWide ? 15 : 13.5, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: _showEditTargetDialog,
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withOpacity(0.15),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.4)),
                      ),
                      child: const Icon(Icons.edit_rounded, color: Color(0xFFF59E0B), size: 13),
                    ),
                  ),
                ],
              ),
            );

            Color pctColor = achievementPct >= 100
                ? Colors.greenAccent
                : (achievementPct >= 50 ? const Color(0xFF38BDF8) : const Color(0xFFA78BFA));

            Widget cardAchievement = Container(
              padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: pctColor.withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: EdgeInsets.all(isWide ? 8 : 6),
                    decoration: BoxDecoration(
                      color: pctColor.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.insights_rounded, color: pctColor, size: isWide ? 20 : 16),
                  ),
                  SizedBox(width: isWide ? 10 : 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                isWide ? 'Pencapaian Target' : 'Pencapaian',
                                style: TextStyle(color: const Color(0xFF94A3B8), fontSize: isWide ? 11 : 9.5, fontWeight: FontWeight.w600),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${achievementPct.toStringAsFixed(1)}%',
                              style: TextStyle(color: pctColor, fontSize: isWide ? 13 : 12, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (achievementPct / 100).clamp(0.0, 1.0),
                            minHeight: 5,
                            backgroundColor: const Color(0xFF0F172A),
                            valueColor: AlwaysStoppedAnimation<Color>(pctColor),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          diffAmount >= 0
                              ? 'Surplus ${currencyFormatter.format(diffAmount)}'
                              : 'Sisa ${currencyFormatter.format(diffAmount.abs())}',
                          style: TextStyle(
                            color: diffAmount >= 0 ? Colors.greenAccent : const Color(0xFF94A3B8),
                            fontSize: isWide ? 9.5 : 8.5,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );

            if (isWide) {
              return Row(
                children: [
                  Expanded(child: cardIncome),
                  const SizedBox(width: 10),
                  Expanded(child: cardWeight),
                  const SizedBox(width: 10),
                  Expanded(child: cardTarget),
                  const SizedBox(width: 10),
                  Expanded(child: cardAchievement),
                ],
              );
            } else {
              return Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: cardIncome),
                      const SizedBox(width: 8),
                      Expanded(child: cardWeight),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: cardTarget),
                      const SizedBox(width: 8),
                      Expanded(child: cardAchievement),
                    ],
                  ),
                ],
              );
            }
          },
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withOpacity(0.05)),
            ),
            child: Scrollbar(
              child: ListView.builder(
                padding: const EdgeInsets.all(10),
                itemCount: filteredRecords.length,
                itemBuilder: (context, index) {
            final record = filteredRecords[index];
            final customerName = record['customerName'] ?? 'Unknown';
            final totalIncome = (record['totalIncome'] ?? 0.0).toDouble();
            final invoices = List<dynamic>.from(record['invoices'] ?? []);
            final productsMap = Map<String, dynamic>.from(record['products'] ?? {});

            // Sort invoices by invoiceNo safely without unsafe type casting
            invoices.sort((a, b) {
              if (a is! Map || b is! Map) return 0;
              final invA = a['invoiceNo'];
              final invB = b['invoiceNo'];
              final numA = _safeParseInvoiceInt(invA);
              final numB = _safeParseInvoiceInt(invB);
              if (numA != numB) return numA.compareTo(numB);
              return invA.toString().compareTo(invB.toString());
            });

            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                  leading: Container(
                    width: 34, height: 34,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [Color(0xFF0284C7), Color(0xFF38BDF8)]),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Center(
                      child: Text(
                        customerName.isNotEmpty ? customerName[0].toUpperCase() : '?',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ),
                  ),
                  title: Text(
                    customerName,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13.5),
                  ),
                  subtitle: Row(
                    children: [
                      Container(
                        margin: const EdgeInsets.only(top: 2),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0284C7).withOpacity(0.2),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '${invoices.length} Invoice',
                          style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        margin: const EdgeInsets.only(top: 2),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: Colors.green.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          currencyFormatter.format(totalIncome),
                          style: const TextStyle(color: Colors.greenAccent, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  iconColor: const Color(0xFF94A3B8),
                  collapsedIconColor: const Color(0xFF64748B),
                  children: [
                    // Summary of products bought by this customer
                    if (productsMap.isNotEmpty) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('📦 Ringkasan Produk yang Dibeli:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: productsMap.entries.map((entry) {
                                final prodData = entry.value is Map ? Map<String, dynamic>.from(entry.value) : {};
                                final pcs = ((prodData['pcs'] ?? 0.0) as num).toDouble();
                                final kg = ((prodData['kg'] ?? 0.0) as num).toDouble();
                                final displayVal = _showPcs ? pcs.toStringAsFixed(0) : kg.toStringAsFixed(2);
                                final unit = _showPcs ? 'pcs' : 'kg';

                                String productName = entry.key;
                                try {
                                  final matched = productProvider.products.firstWhere(
                                    (p) => p.id == entry.key || p.name == entry.key,
                                  );
                                  productName = matched.name;
                                } catch (_) {}

                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F172A),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: const Color(0xFF334155)),
                                  ),
                                  child: Text(
                                    '$productName: $displayVal $unit',
                                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Invoice list
                    ...invoices.map((inv) {
                      if (inv is! Map) return const SizedBox();
                      final invNo = inv['invoiceNo'] ?? 0;
                      final bool isLampiran = inv['isLampiran'] == true ||
                          invNo.toString().toUpperCase().replaceAll('#', '').trim().startsWith('LA');
                      final List<dynamic> sourceList = (inv['sourceInvoices'] as List<dynamic>?) ?? [];
                      final invItems = List<dynamic>.from(inv['items'] ?? []);
                      final calculatedInvTotal = invItems.fold(0.0, (sum, it) {
                        if (it is! Map) return sum;
                        final itemMap = Map<String, dynamic>.from(it);
                        final isBonus = itemMap['isBonus'] == true;
                        final sub = ((itemMap['subtotal'] ?? 0.0) as num).toDouble().roundToDouble();
                        return sum + (isBonus ? 0.0 : sub);
                      });
                      final invTotal = calculatedInvTotal > 0 ? calculatedInvTotal : ((inv['grandTotal'] ?? 0.0) as num).toDouble().roundToDouble();
                      DateTime? invDate;
                      DateTime? erpInputDate;
                      try {
                        if (inv['date'] != null && inv['date'] is Timestamp) {
                          invDate = (inv['date'] as Timestamp).toDate();
                        }
                        if (inv['erpSyncDate'] != null && inv['erpSyncDate'] is Timestamp) {
                          erpInputDate = (inv['erpSyncDate'] as Timestamp).toDate();
                        }
                      } catch (_) {}

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Theme(
                          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                          child: ExpansionTile(
                            tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            leading: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: isLampiran
                                    ? const Color(0xFF0284C7).withOpacity(0.2)
                                    : const Color(0xFFF59E0B).withOpacity(0.15),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isLampiran
                                      ? const Color(0xFF38BDF8).withOpacity(0.4)
                                      : const Color(0xFFF59E0B).withOpacity(0.3),
                                ),
                              ),
                              child: Text(
                                '#$invNo',
                                style: TextStyle(
                                  color: isLampiran ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            title: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  currencyFormatter.format(invTotal),
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                if (invDate != null)
                                  Text(
                                    dateFormatter.format(invDate),
                                    style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                  ),
                                if (erpInputDate != null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF38BDF8).withOpacity(0.12),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                                    ),
                                    child: Text(
                                      'Tgl ERP: ${dateFormatter.format(erpInputDate)}',
                                      style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                              ],
                            ),
                            subtitle: Text(
                              isLampiran && sourceList.isNotEmpty
                                  ? '${invItems.length} item · Menggabungkan ${sourceList.length} faktur sample'
                                  : '${invItems.length} item',
                              style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                            ),
                            iconColor: const Color(0xFF94A3B8),
                            collapsedIconColor: const Color(0xFF475569),
                            children: [
                              // Items table
                              Container(
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Column(
                                  children: [
                                    // Header
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1E293B),
                                        borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                                        border: Border.all(color: const Color(0xFF334155)),
                                      ),
                                      child: const Row(
                                        children: [
                                          Expanded(flex: 4, child: Text('Nama Barang', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold))),
                                          SizedBox(width: 80, child: Text('Qty', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold))),
                                          SizedBox(width: 100, child: Text('Subtotal', textAlign: TextAlign.right, style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold))),
                                        ],
                                      ),
                                    ),
                                    // Items
                                    ...invItems.map((item) {
                                      final itemMap = item is Map ? Map<String, dynamic>.from(item) : {};
                                      final productName = itemMap['productName'] ?? '';
                                      final qty = (itemMap['qty'] ?? 0.0).toDouble();
                                      final weightKg = (itemMap['weightKg'] ?? 0.0).toDouble();
                                      final subtotal = (itemMap['subtotal'] ?? 0.0).toDouble();
                                      final isBonus = itemMap['isBonus'] ?? false;
                                      final displayQty = _showPcs ? qty.toStringAsFixed(0) : weightKg.toStringAsFixed(2);
                                      final unit = _showPcs ? 'pcs' : 'kg';

                                      return Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.03))),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              flex: 4,
                                              child: Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      productName,
                                                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  if (isBonus) ...[
                                                    const SizedBox(width: 6),
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                                      decoration: BoxDecoration(
                                                        color: Colors.purple.withOpacity(0.2),
                                                        borderRadius: BorderRadius.circular(4),
                                                      ),
                                                      child: const Text('BONUS', style: TextStyle(color: Colors.purpleAccent, fontSize: 9, fontWeight: FontWeight.bold)),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            SizedBox(
                                              width: 80,
                                              child: Text(
                                                '$displayQty $unit',
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                            SizedBox(
                                              width: 100,
                                              child: Text(
                                                isBonus ? 'Rp 0' : currencyFormatter.format(subtotal),
                                                textAlign: TextAlign.right,
                                                style: TextStyle(color: isBonus ? const Color(0xFF64748B) : Colors.white70, fontSize: 12),
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  ),
],
);
}
}

class SearchableCustomerFilter extends StatefulWidget {
  final Customer? selectedCustomer;
  final List<Customer> customers;
  final ValueChanged<Customer?> onSelected;

  const SearchableCustomerFilter({
    super.key,
    required this.selectedCustomer,
    required this.customers,
    required this.onSelected,
  });

  @override
  State<SearchableCustomerFilter> createState() => _SearchableCustomerFilterState();
}

class _SearchableCustomerFilterState extends State<SearchableCustomerFilter> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;
  List<Customer> _filteredCustomers = [];

  @override
  void initState() {
    super.initState();
    _filteredCustomers = List.from(widget.customers)..sort((a, b) => a.displayName.compareTo(b.displayName));
    if (widget.selectedCustomer != null) {
      _controller.text = widget.selectedCustomer!.displayName;
    }

    _focusNode.addListener(() {
      if (_focusNode.hasFocus) {
        _showOverlay();
      } else {
        Future.delayed(const Duration(milliseconds: 200), () {
          if (mounted && !_focusNode.hasFocus) {
            _hideOverlay();
          }
        }).catchError((_) {});
      }
    });
  }

  @override
  void didUpdateWidget(SearchableCustomerFilter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedCustomer == null && oldWidget.selectedCustomer != null) {
      _controller.clear();
      _filteredCustomers = List.from(widget.customers)..sort((a, b) => a.displayName.compareTo(b.displayName));
    } else if (widget.selectedCustomer != null && widget.selectedCustomer != oldWidget.selectedCustomer) {
      _controller.text = widget.selectedCustomer!.displayName;
    }
  }

  @override
  void dispose() {
    _hideOverlay();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _filter(String query) {
    final cleanQuery = query.trim().toLowerCase();
    setState(() {
      if (cleanQuery.isEmpty) {
        _filteredCustomers = List.from(widget.customers)..sort((a, b) => a.displayName.compareTo(b.displayName));
      } else {
        _filteredCustomers = widget.customers.where((c) {
          final alias = c.aliasName.toLowerCase();
          final name = c.customerName.toLowerCase();
          final display = c.displayName.toLowerCase();
          final city = c.city.toLowerCase();
          return alias.contains(cleanQuery) ||
                 name.contains(cleanQuery) ||
                 display.contains(cleanQuery) ||
                 city.contains(cleanQuery);
        }).toList()
          ..sort((a, b) => a.displayName.compareTo(b.displayName));
      }
    });
    if (_overlayEntry != null && _overlayEntry!.mounted) {
      try {
        _overlayEntry!.markNeedsBuild();
      } catch (_) {}
    }
  }

  void _showOverlay() {
    _hideOverlay();
    if (!mounted) return;
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final size = renderBox.size;

    _overlayEntry = OverlayEntry(
      builder: (context) => Positioned(
        width: size.width.clamp(320.0, 500.0),
        child: CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          offset: Offset(0.0, size.height + 6.0),
          child: Material(
            elevation: 8.0,
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              constraints: const BoxConstraints(maxHeight: 280),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    dense: true,
                    title: const Text('-- Semua Customer --', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13)),
                    onTap: () {
                      _controller.clear();
                      widget.onSelected(null);
                      _focusNode.unfocus();
                    },
                  ),
                  const Divider(height: 1, color: Color(0xFF334155)),
                  Expanded(
                    child: _filteredCustomers.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(16.0),
                            child: Text('Customer tidak ditemukan', style: TextStyle(color: Color(0xFF94A3B8))),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            shrinkWrap: true,
                            itemCount: _filteredCustomers.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF334155)),
                            itemBuilder: (context, index) {
                              final c = _filteredCustomers[index];
                              return ListTile(
                                dense: true,
                                title: Text(
                                  c.displayName,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                subtitle: Text(
                                  '${c.city}, ${c.province}',
                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                ),
                                onTap: () {
                                  _controller.text = c.displayName;
                                  widget.onSelected(c);
                                  _focusNode.unfocus();
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    try {
      Overlay.of(context).insert(_overlayEntry!);
    } catch (_) {}
  }

  void _hideOverlay() {
    if (_overlayEntry != null) {
      try {
        if (_overlayEntry!.mounted) {
          _overlayEntry?.remove();
        }
      } catch (_) {}
      _overlayEntry = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: SizedBox(
        width: 320,
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
          decoration: InputDecoration(
            isDense: true,
            hintText: '-- Semua Customer --',
            hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
            filled: true,
            fillColor: const Color(0xFF0F172A),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 1.5)),
            prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 18),
            suffixIcon: _controller.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded, color: Color(0xFF64748B), size: 18),
                    onPressed: () {
                      _controller.clear();
                      widget.onSelected(null);
                      _filter('');
                    },
                  )
                : Icon(
                    _focusNode.hasFocus ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded,
                    color: const Color(0xFF38BDF8),
                    size: 24,
                  ),
          ),
          onChanged: (val) {
            if (val.isEmpty) {
              widget.onSelected(null);
            }
            _filter(val);
          },
        ),
      ),
    );
  }
}
