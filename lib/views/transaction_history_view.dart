import '../widgets/receivable_payment_dialog.dart';
import '../widgets/ai_chat_order_dialog.dart';
import '../providers/receivable_provider.dart';
import '../models/receivable.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import '../models/transaction.dart' as model_tr;
import '../models/product.dart';
import '../models/customer.dart';
import '../providers/transaction_provider.dart';
import '../providers/customer_provider.dart';
import '../providers/product_provider.dart';
import '../providers/auth_provider.dart';
import '../services/print_service.dart';
import '../services/import_service.dart';
import '../services/firebase_service.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/wa_contact.dart';
import 'transaction_entry_view.dart';
import 'return_transaction_dialog.dart';
import 'yearly_shipment_chart_dialog.dart';
import 'repeat_order_dialog.dart';
import '../services/vehicle_loading_service.dart';
import '../services/erp_skim_service.dart';

class TransactionHistoryView extends StatefulWidget {
  const TransactionHistoryView({super.key});

  @override
  State<TransactionHistoryView> createState() => _TransactionHistoryViewState();
}

class _TransactionHistoryViewState extends State<TransactionHistoryView> {
  final _searchController = TextEditingController();
  String _searchQuery = "";
  String _statusFilter = "SEMUA"; // SEMUA, PAID, UNPAID, DIKIRIM, PENDING
  String _monthFilter = "SEMUA"; // SEMUA or "07-2026", "06-2026", etc.
  String _productFilter = "SEMUA"; // SEMUA or selected product name
  bool _showRightSummaryPanel = false;
  String _summaryProductSearch = "";
  int _mobileActiveTab = 0; // 0: Transaksi, 1: Rincian Barang & Target

  // Pagination & Debounce State
  int _currentPage = 1;
  int _rowsPerPage = 10;
  Timer? _debounce;
  final FirebaseService _firebaseService = FirebaseService();
  final Set<String> _selectedInvoiceNos = {};

  final _rupiahFormatter = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  void _showEditTargetDialog(String initialMonth, double currentTarget) {
    final TextEditingController targetController = TextEditingController(
      text: currentTarget.toInt().toString(),
    );
    String targetMonth = initialMonth;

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
                              items: _getMonthFilterOptions(
                                Provider.of<TransactionProvider>(context, listen: false).transactions,
                              ).where((m) => m != "SEMUA").map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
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
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Target $targetMonth berhasil disimpan: ${_rupiahFormatter.format(val)}'),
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

  List<String> _getMonthFilterOptions(List<model_tr.Transaction> transactions) {
    final Set<String> months = {};
    for (var tr in transactions) {
      final effectiveDate = tr.deliveryDate ?? tr.date;
      months.add(DateFormat('MM-yyyy').format(effectiveDate));
    }

    final now = DateTime.now();
    for (int y = now.year + 1; y >= 2025; y--) {
      for (int m = 12; m >= 1; m--) {
        if (y == 2025 && m < 4) continue; // Start from April 2025
        final mStr = m.toString().padLeft(2, '0');
        months.add('$mStr-$y');
      }
    }

    final list = months.toList();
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
    return ["SEMUA", ...list];
  }

  Future<String?> _showMonthYearPicker(BuildContext context, String currentMonthFilter) async {
    final now = DateTime.now();
    int tempYear = now.year;
    int tempMonth = now.month;

    if (currentMonthFilter != "SEMUA" && currentMonthFilter.contains("-")) {
      final parts = currentMonthFilter.split("-");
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
                    final filterValue = '$mString-$tempYear';
                    final isSelected = currentMonthFilter == filterValue;
                    final isCurrent = mIndex == now.month && tempYear == now.year;

                    return InkWell(
                      onTap: () {
                        Navigator.pop(ctx, filterValue);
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
                  onPressed: () => Navigator.pop(ctx, "SEMUA"),
                  child: const Text('Semua Bulan', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold)),
                ),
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

  void _showSearchableProductFilterDialog(List<String> productNames) {
    showDialog(
      context: context,
      builder: (ctx) {
        String tempSearch = '';
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final filteredList = productNames.where((p) {
              if (tempSearch.isEmpty) return true;
              return p.toLowerCase().contains(tempSearch.toLowerCase().trim());
            }).toList();

            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.shopping_bag_rounded, color: Color(0xFF38BDF8), size: 20),
                  SizedBox(width: 8),
                  Text('Filter Nama Produk', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                ],
              ),
              content: SizedBox(
                width: 420,
                height: 400,
                child: Column(
                  children: [
                    TextField(
                      autofocus: true,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Ketik nama produk...',
                        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        prefixIcon: const Icon(Icons.search, color: Color(0xFF38BDF8), size: 18),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                      ),
                      onChanged: (val) {
                        setDialogState(() {
                          tempSearch = val;
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: ListView(
                          padding: const EdgeInsets.all(4),
                          children: [
                            ListTile(
                              dense: true,
                              selected: _productFilter == "SEMUA",
                              selectedTileColor: const Color(0xFF38BDF8).withOpacity(0.15),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              leading: const Icon(Icons.apps_rounded, color: Color(0xFF38BDF8), size: 16),
                              title: const Text(
                                'SEMUA PRODUK',
                                style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                              onTap: () {
                                setState(() {
                                  _productFilter = "SEMUA";
                                  _currentPage = 1;
                                });
                                Navigator.pop(ctx);
                              },
                            ),
                            const Divider(color: Color(0xFF1E293B), height: 1),
                            ...filteredList.map((pName) {
                              final isSel = _productFilter.toLowerCase() == pName.toLowerCase();
                              return ListTile(
                                dense: true,
                                selected: isSel,
                                selectedTileColor: const Color(0xFF38BDF8).withOpacity(0.15),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                title: Text(
                                  pName,
                                  style: TextStyle(
                                    color: isSel ? const Color(0xFF38BDF8) : Colors.white,
                                    fontSize: 12,
                                    fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                                onTap: () {
                                  setState(() {
                                    _productFilter = pName;
                                    _currentPage = 1;
                                  });
                                  Navigator.pop(ctx);
                                },
                              );
                            }).toList(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _importTransactionsFromExcel(String createdBy) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls'],
        withData: true,
      );

      if (result == null) return;
      final bytes = result.files.single.bytes ??
          (result.files.single.path != null ? await File(result.files.single.path!).readAsBytes() : null);
      if (bytes == null) return;

      if (!mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => const Center(
          child: CircularProgressIndicator(color: Color(0xFF38BDF8)),
        ),
      );

      final importResult = await ImportService().importTransactions(bytes, createdBy);

      if (!mounted) return;
      Navigator.pop(context); // Close loading dialog

      // Show result dialog
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('Hasil Import Transaksi', style: TextStyle(color: Colors.white)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Total Baris data: ${importResult.totalRows}', style: const TextStyle(color: Colors.white)),
                Text('Sukses (Invoice): ${importResult.successCount}', style: const TextStyle(color: Colors.greenAccent)),
                Text('Gagal: ${importResult.errorCount}', style: const TextStyle(color: Colors.redAccent)),
                if (importResult.errors.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Rincian Error:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 150),
                    width: double.maxFinite,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        importResult.errors.join('\n'),
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Tutup', style: TextStyle(color: Color(0xFF38BDF8))),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengimport: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  void _showEditTransactionDialog(model_tr.Transaction tr) {
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final isDabActive = trProvider.isDabModeActive;

    if (tr.isLocked && !isDabActive) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invoice #${tr.invoiceNo} sedang dikunci (LOCKED) 🔒. Buka kunci terlebih dahulu untuk mengedit.'),
          backgroundColor: Colors.amber[900],
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final customers = Provider.of<CustomerProvider>(context, listen: false).customers;
    final products = Provider.of<ProductProvider>(context, listen: false).products;

    Customer? selectedCustomer;
    try {
      selectedCustomer = customers.firstWhere((c) => c.id == tr.customerId);
    } catch (_) {
      try {
        final trName = tr.customerName.trim().toLowerCase();
        final trAlias = tr.aliasName.trim().toLowerCase();
        selectedCustomer = customers.firstWhere((c) =>
            (trName.isNotEmpty && (c.customerName.trim().toLowerCase() == trName || c.aliasName.trim().toLowerCase() == trName)) ||
            (trAlias.isNotEmpty && (c.customerName.trim().toLowerCase() == trAlias || c.aliasName.trim().toLowerCase() == trAlias)));
      } catch (_) {
        if (tr.customerName.isNotEmpty || tr.aliasName.isNotEmpty || tr.customerId.isNotEmpty) {
          selectedCustomer = Customer(
            id: tr.customerId.isNotEmpty ? tr.customerId : 'LEGACY_${tr.invoiceNo}',
            customerName: tr.customerName.isNotEmpty ? tr.customerName : (tr.aliasName.isNotEmpty ? tr.aliasName : 'Pelanggan'),
            aliasName: tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName,
            address: '',
            city: tr.city,
            province: tr.province,
            country: tr.country,
            phone: '-',
            ktpNumber: '-',
          );
        }
      }
    }

    DateTime deliveryDate = tr.deliveryDate ?? tr.date;
    final noteController = TextEditingController(text: tr.note);
    List<model_tr.TransactionItem> editedItems = tr.items.map((item) {
      final double effectiveDeliv = (tr.status == 'DIKIRIM' && item.deliveredQty <= 0)
          ? item.qty
          : item.deliveredQty;
      return item.copyWith(deliveredQty: effectiveDeliv);
    }).toList();

    Product? selectedProduct;
    final kartonController = TextEditingController();
    final qtyController = TextEditingController(text: '1');
    final discountController = TextEditingController(text: '0');
    final priceController = TextEditingController();
    bool isBonus = false;
    int? editingItemIndex;
    bool isSaving = false;
    bool isUpdatingFromKarton = false;
    bool isUpdatingFromQty = false;
    bool hasItemOrFormChanges = false;
    bool autoShipAddedQty = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            double grandTotal = editedItems.fold(0.0, (sum, item) => sum + item.subtotal);
            final bool showDeliveredCol = tr.status == 'DIKIRIM' || tr.status == 'PARSIAL';
            final bool hasUnshippedItemsInEdit = showDeliveredCol && editedItems.any((i) => (i.qty - i.deliveredQty) > 0.001);
            final bool hasAnyChanges = hasItemOrFormChanges ||
                editingItemIndex != null ||
                selectedProduct != null ||
                noteController.text.trim() != tr.note.trim() ||
                (selectedCustomer?.id ?? tr.customerId) != tr.customerId ||
                deliveryDate != (tr.deliveryDate ?? tr.date);

            void onKartonChanged(String value) {
              if (isUpdatingFromQty) return;
              final isiKarton = selectedProduct?.isiKarton ?? 0;
              if (isiKarton <= 0) return;
              isUpdatingFromKarton = true;
              final karton = double.tryParse(value) ?? 0;
              final qty = (karton * isiKarton).round();
              qtyController.text = qty > 0 ? qty.toString() : '';
              isUpdatingFromKarton = false;
              setDialogState(() {});
            }

            void onQtyChanged(String value) {
              if (isUpdatingFromKarton) return;
              final isiKarton = selectedProduct?.isiKarton ?? 0;
              if (isiKarton > 0) {
                isUpdatingFromQty = true;
                final qty = double.tryParse(value) ?? 0;
                final karton = qty / isiKarton;
                kartonController.text = karton > 0 ? karton.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '') : '';
                isUpdatingFromQty = false;
              }
              setDialogState(() {});
            }

            void selectItemForEditing(int index) {
              final item = editedItems[index];
              Product? foundProduct;
              try {
                foundProduct = products.firstWhere((p) => p.id == item.productId);
              } catch (_) {
                foundProduct = Product(
                  id: item.productId,
                  name: item.productName,
                  sizeGrams: item.sizeGrams,
                  price: item.price,
                  stock: 0,
                  isiKarton: 0,
                );
              }

              final isiKarton = foundProduct.isiKarton;
              final karton = (isiKarton > 0 && item.qty > 0) ? (item.qty / isiKarton) : 0.0;
              final kartonStr = karton > 0 ? karton.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '') : '';

              setDialogState(() {
                editingItemIndex = index;
                selectedProduct = foundProduct;
                priceController.text = item.price.toStringAsFixed(0);
                qtyController.text = item.qty.toStringAsFixed(0);
                kartonController.text = kartonStr;
                discountController.text = item.discountPercent.toStringAsFixed(1);
                isBonus = item.isBonus;
              });
            }

            void cancelItemEditing() {
              setDialogState(() {
                editingItemIndex = null;
                selectedProduct = null;
                kartonController.clear();
                qtyController.text = '1';
                discountController.text = '0';
                priceController.clear();
                isBonus = false;
              });
            }

            bool applyPendingEditItem({bool showErrors = true}) {
              if (editingItemIndex == null || editingItemIndex! >= editedItems.length) {
                return false;
              }
              if (selectedProduct == null) {
                if (showErrors) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Pilih produk terlebih dahulu!'), backgroundColor: Colors.orange),
                  );
                }
                return false;
              }
              final qty = double.tryParse(qtyController.text) ?? 0.0;
              if (qty <= 0) {
                if (showErrors) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Qty harus lebih dari 0!'), backgroundColor: Colors.orange),
                  );
                }
                return false;
              }

              final discount = double.tryParse(discountController.text) ?? 0.0;
              final customPrice = double.tryParse(priceController.text);
              final finalPrice = isBonus ? 0.0 : (customPrice ?? selectedProduct!.price);
              final subtotal = isBonus ? 0.0 : qty * finalPrice * (1 - discount / 100);
              final double oldDeliv = editedItems[editingItemIndex!].deliveredQty;
              final double keptDeliv = showDeliveredCol ? oldDeliv.clamp(0.0, qty) : 0.0;

              setDialogState(() {
                editedItems[editingItemIndex!] = model_tr.TransactionItem(
                  productId: selectedProduct!.id,
                  productName: selectedProduct!.name,
                  price: finalPrice,
                  qty: qty,
                  discountPercent: isBonus ? 0 : discount,
                  subtotal: subtotal,
                  sizeGrams: selectedProduct!.sizeGrams,
                  isBonus: isBonus,
                  deliveredQty: keptDeliv,
                );
                hasItemOrFormChanges = true;
                editingItemIndex = null;
                selectedProduct = null;
                kartonController.clear();
                qtyController.text = '1';
                discountController.text = '0';
                priceController.clear();
                isBonus = false;
              });
              return true;
            }

            void addItem() {
              if (selectedProduct == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Pilih produk terlebih dahulu!'), backgroundColor: Colors.orange),
                );
                return;
              }

              final qty = double.tryParse(qtyController.text) ?? 0.0;
              if (qty <= 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Qty harus lebih dari 0!'), backgroundColor: Colors.orange),
                );
                return;
              }

              if (editingItemIndex != null && editingItemIndex! < editedItems.length) {
                applyPendingEditItem(showErrors: true);
                return;
              }

              final discount = double.tryParse(discountController.text) ?? 0.0;
              final customPrice = double.tryParse(priceController.text);
              final finalPrice = isBonus ? 0.0 : (customPrice ?? selectedProduct!.price);
              final subtotal = isBonus ? 0.0 : qty * finalPrice * (1 - discount / 100);

              final existingIndex = editedItems.indexWhere((item) => item.productId == selectedProduct!.id && item.isBonus == isBonus);
              if (existingIndex != -1) {
                final existing = editedItems[existingIndex];
                final newQty = existing.qty + qty;
                final newSubtotal = isBonus ? 0.0 : newQty * finalPrice * (1 - discount / 100);
                final double keptDeliv = showDeliveredCol ? existing.deliveredQty.clamp(0.0, newQty) : 0.0;

                setDialogState(() {
                  editedItems[existingIndex] = model_tr.TransactionItem(
                    productId: selectedProduct!.id,
                    productName: selectedProduct!.name,
                    price: finalPrice,
                    qty: newQty,
                    discountPercent: isBonus ? 0 : discount,
                    subtotal: newSubtotal,
                    sizeGrams: selectedProduct!.sizeGrams,
                    isBonus: isBonus,
                    deliveredQty: keptDeliv,
                  );
                  hasItemOrFormChanges = true;
                });
              } else {
                if (editedItems.length >= 14) {
                  showDialog(
                    context: context,
                    builder: (context) => AlertDialog(
                      backgroundColor: const Color(0xFF1E293B),
                      title: const Text('Batas Item Terpenuhi', style: TextStyle(color: Colors.white)),
                      content: const Text('Batas Maksimal 14 item produk berbeda per lembar invoice ( Continuous Form ) tercapai!', style: TextStyle(color: Color(0xFF94A3B8))),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('OK', style: TextStyle(color: Color(0xFF38BDF8))),
                        ),
                      ],
                    ),
                  );
                  return;
                }

                setDialogState(() {
                  editedItems.add(
                    model_tr.TransactionItem(
                      productId: selectedProduct!.id,
                      productName: selectedProduct!.name,
                      price: finalPrice,
                      qty: qty,
                      discountPercent: isBonus ? 0 : discount,
                      subtotal: subtotal,
                      sizeGrams: selectedProduct!.sizeGrams,
                      isBonus: isBonus,
                      deliveredQty: 0.0,
                    ),
                  );
                  hasItemOrFormChanges = true;
                });
              }
              // Clear product picker inputs
              cancelItemEditing();
            }

            final isMobile = MediaQuery.of(context).size.width < 768;

            Future<void> submitChanges({bool skipPendingAddCheck = false}) async {
              // Auto-apply item yang sedang aktif diedit jika admin lupa klik tombol oren
              if (editingItemIndex != null && editingItemIndex! < editedItems.length) {
                final applied = applyPendingEditItem(showErrors: true);
                if (!applied) return;
              } else if (!skipPendingAddCheck && selectedProduct != null) {
                final pendingProdName = selectedProduct!.name;
                final pendingQty = double.tryParse(qtyController.text) ?? 0.0;
                final String? choice = await showDialog<String>(
                  context: context,
                  builder: (confirmCtx) => AlertDialog(
                    backgroundColor: const Color(0xFF1E293B),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    title: const Row(
                      children: [
                        Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 22),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Produk Belum Ditambahkan',
                            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    content: Text(
                      'Anda memilih "$pendingProdName" (Qty: ${pendingQty.toInt()}) di form kiri, namun belum menekan tombol "+ Tambah ke Invoice".\n\nApakah ingin ikut ditambahkan sebelum menyimpan ke database?',
                      style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(confirmCtx, 'cancel'),
                        child: const Text('Batal', style: TextStyle(color: Colors.white70)),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(confirmCtx, 'ignore'),
                        child: const Text('Abaikan & Simpan', style: TextStyle(color: Colors.orangeAccent)),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
                        onPressed: () => Navigator.pop(confirmCtx, 'add'),
                        child: const Text('Tambahkan & Simpan', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                );
                if (choice == null || choice == 'cancel') return;
                if (choice == 'add') {
                  if (pendingQty <= 0) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Qty produk baru harus lebih dari 0!'), backgroundColor: Colors.orange),
                      );
                    }
                    return;
                  }
                  addItem();
                } else {
                  cancelItemEditing();
                }
              }

              if (editedItems.isEmpty) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Minimal harus ada 1 item produk pada invoice.'), backgroundColor: Colors.orange),
                  );
                }
                return;
              }

              setDialogState(() => isSaving = true);
              try {
                final List<model_tr.TransactionItem> newlyShippedOnEdit = [];
                final List<model_tr.TransactionItem> finalItems = editedItems.map((item) {
                  if (!showDeliveredCol) {
                    return item.copyWith(deliveredQty: 0.0);
                  }
                  final double safeDeliv = item.deliveredQty.clamp(0.0, item.qty);
                  if (autoShipAddedQty && (item.qty - safeDeliv) > 0.001) {
                    final double delta = item.qty - safeDeliv;
                    newlyShippedOnEdit.add(
                      item.copyWith(
                        qty: delta,
                        deliveredQty: delta,
                        subtotal: item.isBonus ? 0.0 : delta * item.price * (1 - item.discountPercent / 100),
                      ),
                    );
                    return item.copyWith(deliveredQty: item.qty);
                  }
                  return item.copyWith(deliveredQty: safeDeliv);
                }).toList();

                String finalStatus = tr.status;
                if (showDeliveredCol && tr.status != 'DIPINDAH') {
                  final bool allDone = finalItems.isNotEmpty && finalItems.every((i) => (i.qty - i.deliveredQty) <= 0.001);
                  final bool anyDone = finalItems.any((i) => i.deliveredQty > 0.001);
                  finalStatus = allDone ? 'DIKIRIM' : (anyDone ? 'PARSIAL' : 'PENDING');
                }

                final List<model_tr.DeliveryBatch> finalBatches = List<model_tr.DeliveryBatch>.from(tr.deliveryBatches);
                if (newlyShippedOnEdit.isNotEmpty) {
                  finalBatches.add(
                    model_tr.DeliveryBatch(
                      batchNumber: finalBatches.length + 1,
                      deliveryDate: deliveryDate,
                      items: newlyShippedOnEdit
                          .map((si) => model_tr.DeliveryBatchItem(
                                productId: si.productId,
                                productName: si.productName,
                                qty: si.qty,
                                subtotal: si.subtotal,
                                isBonus: si.isBonus,
                              ))
                          .toList(),
                    ),
                  );
                }

                final double finalGrandTotal = finalItems.fold(0.0, (sum, i) => sum + i.subtotal);

                final updatedTransaction = model_tr.Transaction(
                  invoiceNo: tr.invoiceNo,
                  customerId: selectedCustomer?.id ?? tr.customerId,
                  customerName: selectedCustomer?.customerName ?? tr.customerName,
                  aliasName: selectedCustomer?.aliasName ?? tr.aliasName,
                  date: tr.date,
                  deliveryDate: finalStatus == 'PENDING' ? null : deliveryDate,
                  city: selectedCustomer?.city ?? tr.city,
                  province: selectedCustomer?.province ?? tr.province,
                  country: selectedCustomer?.country ?? tr.country,
                  items: finalItems,
                  grandTotal: finalGrandTotal,
                  note: noteController.text.trim(),
                  status: finalStatus,
                  statusTransfer: tr.statusTransfer,
                  transferDate: tr.transferDate,
                  erpSyncDate: tr.erpSyncDate,
                  createdBy: tr.createdBy,
                  createdAt: tr.createdAt,
                  returnAmount: tr.returnAmount,
                  hasReturn: tr.hasReturn,
                  movedItems: tr.movedItems,
                  movedToInvoice: tr.movedToInvoice,
                  isLocked: tr.isLocked,
                  sourceInvoices: tr.sourceInvoices,
                  lampiranInvoiceNo: tr.lampiranInvoiceNo,
                  isLampiran: tr.isLampiran,
                  deliveryBatches: finalBatches,
                );

                await trProvider.updateTransaction(updatedTransaction);

                if (context.mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        finalStatus == 'PARSIAL'
                            ? 'Transaksi diperbarui (Status menjadi PARSIAL — sisa belum dikirim tersimpan aman).'
                            : 'Transaksi berhasil diperbarui.',
                      ),
                      backgroundColor: Colors.teal,
                    ),
                  );
                }
              } catch (e) {
                setDialogState(() => isSaving = false);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Gagal memperbarui: $e'), backgroundColor: Colors.redAccent),
                  );
                }
              }
            }

            Future<void> handleCloseAttempt() async {
              if (isSaving) return;
              if (!hasAnyChanges) {
                Navigator.pop(context);
                return;
              }
              final String? action = await showDialog<String>(
                context: context,
                builder: (confirmCtx) => AlertDialog(
                  backgroundColor: const Color(0xFF1E293B),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  title: const Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 22),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Perubahan Belum Disimpan!',
                          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  content: Text(
                    'Perubahan pada Invoice #${tr.invoiceNo} belum disimpan ke database.\n\nApakah Anda ingin menyimpan perubahan sebelum keluar?',
                    style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(confirmCtx, 'discard'),
                      child: const Text('Buang Perubahan', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold)),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(confirmCtx, 'stay'),
                      child: const Text('Lanjut Edit', style: TextStyle(color: Colors.white70)),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
                      onPressed: () => Navigator.pop(confirmCtx, 'save'),
                      icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
                      label: const Text('Simpan & Keluar', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              );

              if (action == 'discard' && context.mounted) {
                Navigator.pop(context);
              } else if (action == 'save') {
                await submitChanges();
              }
            }

            // Widget for Data Transaksi Form
            Widget buildTransactionForm() {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Data Transaksi:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 10),
                  SearchableCustomerField(
                    selectedCustomer: selectedCustomer,
                    customers: customers,
                    onSelected: (c) {
                      setDialogState(() {
                        selectedCustomer = c;
                      });
                    },
                  ),
                  if (selectedCustomer != null) ...[
                    const SizedBox(height: 8),
                    _buildDetailRow('ID Customer', selectedCustomer!.id),
                    _buildDetailRow('Alamat', selectedCustomer!.address),
                    _buildDetailRow('Kota/Provinsi', '${selectedCustomer!.city}, ${selectedCustomer!.province}'),
                  ],
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tanggal Pengiriman:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                    subtitle: Text(
                      DateFormat('dd MMMM yyyy').format(deliveryDate),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    trailing: const Icon(Icons.calendar_today_rounded, color: Color(0xFF38BDF8), size: 18),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: deliveryDate,
                        firstDate: DateTime(2025),
                        lastDate: DateTime(2030),
                      );
                      if (picked != null) {
                        setDialogState(() {
                          deliveryDate = picked;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: noteController,
                    maxLines: 2,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: _buildInputDecoration(hint: 'Catatan / Keterangan...'),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                ],
              );
            }

            // Widget for Product Selection & Inputs Form
            Widget buildProductForm() {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Pilih & Tambah Produk:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 10),
                  SearchableProductField(
                    selectedProduct: selectedProduct,
                    products: products,
                    onSelected: (p) {
                      setDialogState(() {
                        selectedProduct = p;
                        if (p != null) {
                          priceController.text = p.price.toStringAsFixed(0);
                          final currentQty = double.tryParse(qtyController.text) ?? 0;
                          if (p.isiKarton > 0 && currentQty > 0) {
                            final karton = currentQty / p.isiKarton;
                            kartonController.text = karton > 0 ? karton.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '') : '';
                          } else {
                            kartonController.clear();
                          }
                        } else {
                          priceController.clear();
                          kartonController.clear();
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        selectedProduct != null
                            ? 'Harga Master: ${_rupiahFormatter.format(selectedProduct!.price)}'
                            : 'Harga Master: Rp 0',
                        style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.bold, fontSize: 11),
                      ),
                      Text(
                        selectedProduct != null
                            ? 'Stok: ${selectedProduct!.stock.toStringAsFixed(0)} pcs'
                            : 'Stok: -',
                        style: TextStyle(
                          color: (selectedProduct != null && selectedProduct!.stock <= 0) ? Colors.redAccent : Colors.greenAccent,
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: priceController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: _buildInputDecoration(hint: 'Harga Transaksi (Rp)', icon: Icons.payments_outlined),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: kartonController,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                          enabled: selectedProduct != null && selectedProduct!.isiKarton > 0,
                          onChanged: onKartonChanged,
                          decoration: _buildInputDecoration(
                            hint: selectedProduct != null && selectedProduct!.isiKarton > 0
                                ? 'Karton (1 = ${selectedProduct!.isiKarton} Pack)'
                                : 'Karton',
                            icon: Icons.inventory_2_outlined,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: qtyController,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                          onChanged: onQtyChanged,
                          decoration: _buildInputDecoration(hint: 'Qty (Pack)', icon: Icons.numbers),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: discountController,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                          decoration: _buildInputDecoration(hint: 'Diskon %', icon: Icons.percent),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  GestureDetector(
                    onTap: () {
                      setDialogState(() {
                        isBonus = !isBonus;
                        if (isBonus) {
                          priceController.text = '0';
                          discountController.text = '0';
                        } else if (selectedProduct != null) {
                          priceController.text = selectedProduct!.price.toStringAsFixed(0);
                          discountController.text = '0';
                        }
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: isBonus ? Colors.green.withOpacity(0.15) : const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isBonus ? Colors.greenAccent : const Color(0xFF334155),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isBonus ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                            color: isBonus ? Colors.greenAccent : const Color(0xFF64748B),
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'BONUS (Gratis / Harga Rp 0)',
                            style: TextStyle(
                              color: isBonus ? Colors.greenAccent : const Color(0xFF94A3B8),
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (editingItemIndex != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF451A03),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amberAccent, width: 1.5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.edit_rounded, color: Colors.amberAccent, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Sedang Mengedit Item #${editingItemIndex! + 1}',
                                  style: const TextStyle(color: Colors.amberAccent, fontSize: 13, fontWeight: FontWeight.w900),
                                ),
                              ),
                              InkWell(
                                onTap: cancelItemEditing,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.red[900],
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: Colors.redAccent),
                                  ),
                                  child: const Text(
                                    '✕ Batal Edit',
                                    style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (showDeliveredCol && editingItemIndex! < editedItems.length) ...[
                            const SizedBox(height: 6),
                            Builder(
                              builder: (_) {
                                final double alreadyDeliv = editedItems[editingItemIndex!].deliveredQty;
                                final double typedQty = double.tryParse(qtyController.text) ?? 0.0;
                                final double rem = (typedQty - alreadyDeliv).clamp(0.0, double.infinity);
                                return Text(
                                  typedQty < alreadyDeliv
                                      ? '📦 Sudah terkirim: ${alreadyDeliv.toInt()} pcs • Qty baru (${typedQty.toInt()}) lebih kecil, selisih ${(alreadyDeliv - typedQty).toInt()} pcs kembali ke stok.'
                                      : '📦 Sudah terkirim: ${alreadyDeliv.toInt()} pcs${rem > 0.001 ? ' • Sisa belum dikirim: ${rem.toInt()} pcs' : ' • Terkirim penuh ✓'}',
                                  style: TextStyle(
                                    color: rem > 0.001 ? Colors.redAccent : Colors.greenAccent,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  ElevatedButton.icon(
                    onPressed: addItem,
                    icon: Icon(editingItemIndex != null ? Icons.save_rounded : Icons.add_rounded, size: 18, color: Colors.white),
                    label: Text(
                      editingItemIndex != null
                          ? 'Simpan Perubahan Item'
                          : (isBonus ? 'Tambah Bonus ke Invoice' : 'Tambah ke Invoice'),
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900),
                    ),
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      backgroundColor: editingItemIndex != null
                          ? const Color(0xFFD97706)
                          : (isBonus ? Colors.green[700] : const Color(0xFF0284C7)),
                    ),
                  ),
                ],
              );
            }

            // Widget for Items Table
            Widget buildItemsTable() {
              final tableContent = Table(
                columnWidths: showDeliveredCol
                    ? (isMobile
                        ? const {
                            0: FixedColumnWidth(160),
                            1: FixedColumnWidth(48),
                            2: FixedColumnWidth(54),
                            3: FixedColumnWidth(82),
                            4: FixedColumnWidth(92),
                            5: FixedColumnWidth(65),
                          }
                        : const {
                            0: FlexColumnWidth(2.1),
                            1: FlexColumnWidth(0.65),
                            2: FlexColumnWidth(0.75),
                            3: FlexColumnWidth(1.1),
                            4: FlexColumnWidth(1.15),
                            5: FlexColumnWidth(0.8),
                          })
                    : (isMobile
                        ? const {
                            0: FixedColumnWidth(170),
                            1: FixedColumnWidth(50),
                            2: FixedColumnWidth(85),
                            3: FixedColumnWidth(95),
                            4: FixedColumnWidth(75),
                          }
                        : const {
                            0: FlexColumnWidth(2.3),
                            1: FlexColumnWidth(0.7),
                            2: FlexColumnWidth(1.2),
                            3: FlexColumnWidth(1.2),
                            4: FlexColumnWidth(0.9),
                          }),
                children: [
                  TableRow(
                    decoration: const BoxDecoration(color: Color(0xFF1E293B)),
                    children: [
                      _buildTableCell('Nama Barang', isHeader: true),
                      _buildTableCell('Qty', isHeader: true, align: TextAlign.center),
                      if (showDeliveredCol)
                        _buildTableCell('Deliv.', isHeader: true, align: TextAlign.center),
                      _buildTableCell('Harga', isHeader: true, align: TextAlign.right),
                      _buildTableCell('Subtotal', isHeader: true, align: TextAlign.right),
                      _buildTableCell('Aksi', isHeader: true, align: TextAlign.center),
                    ],
                  ),
                  ...editedItems.asMap().entries.map((entry) {
                    final index = entry.key;
                    final item = entry.value;
                    final isEditing = (editingItemIndex == index);
                    final bool isItemDone = (item.qty - item.deliveredQty) <= 0.001;
                    final String delivText = item.deliveredQty % 1 == 0
                        ? item.deliveredQty.toInt().toString()
                        : item.deliveredQty.toStringAsFixed(1);

                    return TableRow(
                      decoration: BoxDecoration(
                        color: isEditing ? Colors.amber.withOpacity(0.15) : null,
                      ),
                      children: [
                        InkWell(
                          onTap: () => selectItemForEditing(index),
                          child: _buildTableCell('${item.displayNameWithBonus}\n(${item.weightKg.toStringAsFixed(2)} kg)'),
                        ),
                        InkWell(
                          onTap: () => selectItemForEditing(index),
                          child: _buildTableCell(item.qty.toStringAsFixed(0), align: TextAlign.center),
                        ),
                        if (showDeliveredCol)
                          InkWell(
                            onTap: () => selectItemForEditing(index),
                            child: _buildTableCell(
                              delivText,
                              align: TextAlign.center,
                              isBold: !isItemDone,
                              textColor: isItemDone ? Colors.white : Colors.redAccent,
                            ),
                          ),
                        InkWell(
                          onTap: () => selectItemForEditing(index),
                          child: _buildTableCell(item.isBonus ? 'Rp 0' : _rupiahFormatter.format(item.price), align: TextAlign.right),
                        ),
                        InkWell(
                          onTap: () => selectItemForEditing(index),
                          child: _buildTableCell(item.isBonus ? 'Rp 0' : _rupiahFormatter.format(item.subtotal), align: TextAlign.right, isBold: true),
                        ),
                        Center(
                          child: PopupMenuButton<String>(
                            icon: Icon(
                              Icons.more_vert_rounded,
                              color: isEditing ? Colors.amberAccent : const Color(0xFF94A3B8),
                              size: 20,
                            ),
                            color: const Color(0xFF1E293B),
                            elevation: 8,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            onSelected: (value) {
                              if (value == 'edit') {
                                selectItemForEditing(index);
                              } else if (value == 'delete') {
                                setDialogState(() {
                                  if (editingItemIndex == index) {
                                    cancelItemEditing();
                                  } else if (editingItemIndex != null && editingItemIndex! > index) {
                                    editingItemIndex = editingItemIndex! - 1;
                                  }
                                  editedItems.removeAt(index);
                                  hasItemOrFormChanges = true;
                                });
                              }
                            },
                            itemBuilder: (context) => [
                              const PopupMenuItem<String>(
                                value: 'edit',
                                child: Row(
                                  children: [
                                    Icon(Icons.edit_outlined, color: Colors.cyanAccent, size: 18),
                                    SizedBox(width: 10),
                                    Text('Edit Item', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                              const PopupMenuItem<String>(
                                value: 'delete',
                                child: Row(
                                  children: [
                                    Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                                    SizedBox(width: 10),
                                    Text('Hapus Item', style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Daftar Item:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                      Text(
                        '${editedItems.length} / 14 Item',
                        style: TextStyle(
                          color: editedItems.length >= 14 ? Colors.redAccent : const Color(0xFF38BDF8),
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    constraints: BoxConstraints(maxHeight: isMobile ? 260 : 360),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: editedItems.isEmpty
                        ? const Center(child: Text('Belum ada item', style: TextStyle(color: Color(0xFF64748B))))
                        : Scrollbar(
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.vertical,
                              child: isMobile
                                  ? SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(minWidth: 480),
                                        child: tableContent,
                                      ),
                                    )
                                  : tableContent,
                            ),
                          ),
                  ),
                ],
              );
            }

            // Widget for Grand Total Footer
            Widget buildTotalFooter() {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hasUnshippedItemsInEdit) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: Colors.amber.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amberAccent.withOpacity(0.45)),
                      ),
                      child: CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: Colors.amberAccent,
                        checkColor: Colors.black,
                        value: autoShipAddedQty,
                        onChanged: (val) {
                          setDialogState(() {
                            autoShipAddedQty = val ?? false;
                            hasItemOrFormChanges = true;
                          });
                        },
                        title: const Text(
                          'Tambahan Qty / item baru ini langsung dikirim & potong stok sekarang?',
                          style: TextStyle(color: Colors.amberAccent, fontSize: 11.5, fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          autoShipAddedQty
                              ? (isDabActive
                                  ? 'Semua sisa langsung ditandai Terkirim (Mode DAB: stok tidak dipotong).'
                                  : 'Semua sisa langsung ditandai Terkirim & langsung memotong stok gudang saat simpan.')
                              : 'Default Aman: Tambahan belum dikirim (status jadi PARSIAL, sisa tampil Merah di Deliv.).',
                          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10.5),
                        ),
                      ),
                    ),
                  ],
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('TOTAL AKHIR:', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 13)),
                            Text(
                              _rupiahFormatter.format(grandTotal),
                              style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 18),
                            ),
                          ],
                        ),
                        if (hasAnyChanges) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Icon(Icons.circle, size: 8, color: Colors.amberAccent),
                              SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  editingItemIndex != null
                                      ? 'Editan item aktif di form kiri akan otomatis ikut diterapkan saat Anda klik "Simpan Perubahan".'
                                      : 'Ada perubahan yang belum disimpan ke database. Jangan lupa klik "Simpan Perubahan".',
                                  style: const TextStyle(color: Colors.amberAccent, fontSize: 10.5, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            }

            return PopScope(
              canPop: !isSaving && !hasAnyChanges,
              onPopInvoked: (didPop) {
                if (!didPop && !isSaving) {
                  handleCloseAttempt();
                }
              },
              child: AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              insetPadding: isMobile
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 16)
                  : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
              titlePadding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, isMobile ? 14 : 20, isMobile ? 12 : 20, 8),
              contentPadding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 20, vertical: isMobile ? 8 : 14),
              actionsPadding: EdgeInsets.fromLTRB(isMobile ? 12 : 20, 8, isMobile ? 12 : 20, isMobile ? 12 : 16),
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Edit Transaksi #${tr.invoiceNo}',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: isMobile ? 15 : 18),
                      ),
                      if (isDabActive) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.amber.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.amberAccent),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.shield_rounded, color: Colors.amberAccent, size: 12),
                              SizedBox(width: 4),
                              Text('DAB MODE (BYPASS STOK)', style: TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)),
                    onPressed: isSaving ? null : handleCloseAttempt,
                  ),
                ],
              ),
              content: SizedBox(
                width: isMobile ? double.maxFinite : 980,
                height: MediaQuery.of(context).size.height * (isMobile ? 0.66 : 0.75),
                child: Column(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isDabActive)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF78350F).withOpacity(0.35),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amberAccent.withOpacity(0.6)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 18),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Mode DAB Aktif: Menghapus item atau mengubah data faktur ini TIDAK AKAN mengubah/mengembalikan stok fisik gudang.',
                                style: TextStyle(color: Color(0xFFFDE68A), fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: isMobile
                          ? ClipRect(
                              child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  buildTransactionForm(),
                                  const SizedBox(height: 16),
                                  const Divider(color: Color(0xFF334155)),
                                  const SizedBox(height: 10),
                                  buildProductForm(),
                                  const SizedBox(height: 16),
                                  const Divider(color: Color(0xFF334155)),
                                  const SizedBox(height: 10),
                                  buildItemsTable(),
                                  const SizedBox(height: 14),
                                  buildTotalFooter(),
                                ],
                              ),
                            ),
                          )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Left Form Panel
                                Expanded(
                                  flex: 4,
                                  child: SingleChildScrollView(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        buildTransactionForm(),
                                        const SizedBox(height: 16),
                                        const Divider(color: Color(0xFF334155)),
                                        const SizedBox(height: 10),
                                        buildProductForm(),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 20),
                                // Right Table Panel
                                Expanded(
                                  flex: 5,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(child: buildItemsTable()),
                                      const SizedBox(height: 12),
                                      buildTotalFooter(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
              actions: isMobile
                  ? [
                      Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              onPressed: isSaving ? null : handleCloseAttempt,
                              child: const Text('Batal', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 13)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isDabActive
                                    ? const Color(0xFFD97706)
                                    : (hasAnyChanges ? const Color(0xFF059669) : const Color(0xFF0284C7)),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              onPressed: (selectedCustomer == null && tr.customerName.isEmpty) || editedItems.isEmpty || isSaving ? null : () => submitChanges(),
                              child: isSaving
                                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : Text(
                                      isDabActive
                                          ? 'Simpan (Bypass Stok)'
                                          : (hasAnyChanges ? 'Simpan Perubahan*' : 'Simpan Perubahan'),
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                            ),
                          ),
                        ],
                      )
                    ]
                  : [
                      TextButton(
                        onPressed: isSaving ? null : handleCloseAttempt,
                        child: const Text('Batal', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 13)),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDabActive
                              ? const Color(0xFFD97706)
                              : (hasAnyChanges ? const Color(0xFF059669) : const Color(0xFF0284C7)),
                        ),
                        onPressed: (selectedCustomer == null && tr.customerName.isEmpty) || editedItems.isEmpty || isSaving ? null : () => submitChanges(),
                        child: isSaving
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : Text(isDabActive ? 'Simpan (Bypass Stok)' : (hasAnyChanges ? 'Simpan Perubahan*' : 'Simpan Perubahan')),
                      ),
                    ],
            ),
            );
          },
        );
      },
    );
  }

  Map<String, String> _resolveCustomerDisplay(model_tr.Transaction tr, List<Customer> masterCustomers) {
    String storeName = tr.aliasName.trim();
    String ownerName = tr.customerName.trim();

    if (ownerName.isEmpty || ownerName.toUpperCase() == storeName.toUpperCase()) {
      Customer? matched;
      if (tr.customerId.isNotEmpty) {
        try {
          matched = masterCustomers.firstWhere((c) => c.id == tr.customerId);
        } catch (_) {}
      }
      if (matched == null && storeName.isNotEmpty) {
        try {
          matched = masterCustomers.firstWhere((c) => c.aliasName.trim().toUpperCase() == storeName.toUpperCase());
        } catch (_) {}
      }
      if (matched == null && storeName.isNotEmpty) {
        try {
          matched = masterCustomers.firstWhere((c) => c.customerName.trim().toUpperCase() == storeName.toUpperCase());
        } catch (_) {}
      }

      if (matched != null) {
        if (storeName.isEmpty && matched.aliasName.trim().isNotEmpty) {
          storeName = matched.aliasName.trim();
        }
        if (matched.customerName.trim().isNotEmpty && matched.customerName.trim().toUpperCase() != storeName.toUpperCase()) {
          ownerName = matched.customerName.trim();
        }
      }
    }

    final hasStore = storeName.isNotEmpty;
    final hasOwner = ownerName.isNotEmpty && ownerName.toUpperCase() != storeName.toUpperCase();

    final firstLine = hasStore ? storeName : (hasOwner ? ownerName : '-');
    final secondLine = (hasStore && hasOwner) ? '($ownerName)' : '';
    final fullDisplay = (hasStore && hasOwner) ? '$storeName ($ownerName)' : firstLine;

    return {
      'firstLine': firstLine,
      'secondLine': secondLine,
      'fullDisplay': fullDisplay,
    };
  }

  Future<void> _handlePrintOrDownloadPdf(
    model_tr.Transaction tr, {
    bool isDownload = false,
    String optionType = 'TANGGAL_AWAL',
    DateTime? chosenDeliveryDate,
  }) async {
    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final currentUser = authProvider.currentUser;

      final masterCustomers = Provider.of<CustomerProvider>(context, listen: false).customers;
      final customerInfo = _resolveCustomerDisplay(tr, masterCustomers);

      Customer? c;
      if (tr.customerId.isNotEmpty) {
        try {
          c = masterCustomers.firstWhere((cust) => cust.id == tr.customerId);
        } catch (_) {}
      }

      final String resolvedStore = (customerInfo['firstLine'] != null && customerInfo['firstLine'] != '-')
          ? customerInfo['firstLine']!
          : tr.aliasName;
      final String resolvedOwner = (customerInfo['secondLine'] != null && customerInfo['secondLine']!.isNotEmpty)
          ? customerInfo['secondLine']!.replaceAll(RegExp(r'[\(\)]'), '').trim()
          : tr.customerName;
      final String formattedCustomer = customerInfo['fullDisplay'] ??
          (resolvedStore.isNotEmpty ? '$resolvedStore (${resolvedOwner.isNotEmpty ? resolvedOwner : tr.customerName})' : tr.customerName);

      final String resolvedAlias = resolvedStore.isNotEmpty ? resolvedStore : (tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName);
      final String resolvedCustName = resolvedOwner.isNotEmpty ? resolvedOwner : (tr.customerName.isNotEmpty ? tr.customerName : resolvedStore);
      final String resolvedCity = (c != null && c.city.isNotEmpty) ? c.city : tr.city;
      final String resolvedProvince = (c != null && c.province.isNotEmpty) ? c.province : tr.province;
      final String resolvedCountry = (c != null && c.country.isNotEmpty) ? c.country : tr.country;

      // 1. Log print action to Firestore for Developer Monitoring
      try {
        await _firebaseService.logInvoicePrint(
          invoiceNo: tr.invoiceNo,
          customerName: formattedCustomer,
          originalDate: tr.date,
          originalDeliveryDate: tr.deliveryDate,
          printedDeliveryDate: chosenDeliveryDate ?? (tr.deliveryDate ?? tr.date),
          optionType: optionType,
          actionType: isDownload ? 'DOWNLOAD' : 'PRINT',
          userId: currentUser?.uid ?? 'unknown',
          userName: (currentUser?.name.isNotEmpty == true) ? currentUser!.name : (currentUser?.username ?? 'User'),
          userUsername: currentUser?.username ?? '',
          userRole: currentUser?.role ?? 'kacab',
          isDeveloper: currentUser?.isDeveloper == true,
          grandTotal: tr.grandTotal,
        );
      } catch (logErr) {
        debugPrint('Error logging invoice print in _handlePrintOrDownloadPdf: $logErr');
      }

      final toPrint = model_tr.Transaction(
        invoiceNo: tr.invoiceNo,
        customerId: tr.customerId,
        customerName: resolvedCustName,
        aliasName: resolvedAlias,
        date: tr.date,
        deliveryDate: tr.deliveryDate,
        city: resolvedCity,
        province: resolvedProvince,
        country: resolvedCountry,
        items: tr.items,
        grandTotal: tr.grandTotal,
        note: tr.note,
        status: tr.status,
        statusTransfer: tr.statusTransfer,
        transferDate: tr.transferDate,
        erpSyncDate: tr.erpSyncDate,
        createdBy: tr.createdBy,
        createdAt: tr.createdAt,
      );

      final String filename = PrintService.generateInvoiceFilename(toPrint);
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(label: filename.replaceAll('.pdf', '')),
      );

      if (isDownload) {
        final pdf = await PrintService.buildInvoiceDocument(toPrint);
        final bytes = await pdf.save();
        
        await Printing.sharePdf(bytes: bytes, filename: filename);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('PDF $filename berhasil di-download!'),
              backgroundColor: Colors.teal,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } else {
        await PrintService.printInvoice(toPrint);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('PDF Invoice #${toPrint.invoiceNo} siap dicetak!'),
              backgroundColor: Colors.teal,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mencetak / download: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  Future<void> _sendRemotePrintToOffice(
    model_tr.Transaction tr, {
    DateTime? chosenDeliveryDate,
    String optionType = 'TANGGAL_AWAL',
  }) async {
    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final currentUser = authProvider.currentUser;
      final deliveryDate = chosenDeliveryDate ?? (tr.deliveryDate ?? tr.date);

      final masterCustomers = Provider.of<CustomerProvider>(context, listen: false).customers;
      Customer? c;
      try {
        c = masterCustomers.firstWhere((cust) => cust.id == tr.customerId);
      } catch (_) {}

      final String alias = (c != null && c.aliasName.trim().isNotEmpty)
          ? c.aliasName.trim()
          : (tr.aliasName.trim().isNotEmpty ? tr.aliasName.trim() : '');
      final String formattedCustomer = alias.isNotEmpty
          ? '$alias (${tr.customerName.trim()})'
          : tr.customerName.trim();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text('📡 Mengirim perintah cetak Invoice #${tr.invoiceNo} ke komputer kantor...'),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF0284C7),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );

      final cmdId = await _firebaseService.sendRemotePrintCommand(
        invoiceNo: tr.invoiceNo,
        customerName: formattedCustomer,
        deliveryDate: tr.deliveryDate,
        printedDeliveryDate: deliveryDate,
        optionType: optionType,
        requestedByUserId: currentUser?.uid ?? 'developer',
        requestedByUserName: currentUser?.name.isNotEmpty == true
            ? currentUser!.name
            : (currentUser?.username ?? 'Developer'),
        targetUserRole: 'kacab',
        grandTotal: tr.grandTotal,
      );

      if (cmdId != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('✅ Perintah cetak #${tr.invoiceNo} dikirim! Masuk antrean & otomatis tercetak saat PC kantor online.'),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengirim perintah cetak: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  // Show detailed item list in dialog
  void _showDetailDialog(model_tr.Transaction tr) {
    final user = Provider.of<AuthProvider>(context, listen: false).currentUser;
    final isKacab = user?.isKacab ?? false;
    final masterCustomers = Provider.of<CustomerProvider>(context, listen: false).customers;
    final customerInfo = _resolveCustomerDisplay(tr, masterCustomers);
    final isMobile = MediaQuery.of(context).size.width < 600;
    final recProv = Provider.of<ReceivableProvider>(context, listen: false);
    final invClean = tr.invoiceNo.toString().replaceAll('#', '').trim();
    final bool isThisLa = tr.isLampiran || invClean.toUpperCase().startsWith('LA') || tr.sourceInvoices.isNotEmpty;
    final String linkedLaNo = tr.lampiranInvoiceNo.replaceAll('#', '').trim();
    Receivable? matchedRec;
    try {
      matchedRec = recProv.receivables.firstWhere((r) => r.noInvoice == invClean);
    } catch (_) {}

    final bool isDetailLunas = tr.statusTransfer == 'PAID' || (matchedRec != null && matchedRec.isLunas);
    final bool isDetailCicil = !isDetailLunas && matchedRec != null && matchedRec.isPartiallyPaid;
    final String statusBayarDisplay = (tr.status == 'DIPINDAH' || tr.note.startsWith('DIPINDAH'))
        ? 'DIPINDAH'
        : (isDetailLunas
            ? 'PAID'
            : (isDetailCicil
                ? 'DICICIL (${((matchedRec.effectivePaidAmount / (matchedRec.effectiveNominal > 0 ? matchedRec.effectiveNominal : 1)) * 100).toStringAsFixed(0)}%)'
                : 'UNPAID'));

    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final prodMap = {for (var p in productProvider.products) p.name.toLowerCase().trim(): p};
    final prodCodeMap = {for (var p in productProvider.products) p.kodeInduk.toLowerCase().trim(): p};
    final prodIdMap = {for (var p in productProvider.products) p.id: p};

    double grandTotalKarton = 0.0;
    double deliveredTotalKarton = 0.0;
    for (var item in tr.items) {
      Product? product = prodMap[item.productName.toLowerCase().trim()] ??
          prodCodeMap[item.productId.toLowerCase().trim()] ??
          prodIdMap[item.productId];
      final isiKarton = product?.isiKarton ?? 0;
      if (isiKarton > 0 && item.qty > 0) {
        grandTotalKarton += (item.qty / isiKarton);
        deliveredTotalKarton += (item.deliveredQty / isiKarton);
      }
    }
    final remainingTotalKarton = (grandTotalKarton - deliveredTotalKarton).clamp(0.0, grandTotalKarton);
    final String Function(double) fmtKtn = (val) =>
        '${val % 1 == 0 ? val.toInt().toString() : val.toStringAsFixed(1)} Ktn';
    final grandTotalKartonStr = fmtKtn(grandTotalKarton);
    final bool hasPartialOrBatches = tr.status == 'PARSIAL' || tr.hasRemainingDelivery || tr.deliveryBatches.isNotEmpty;

    showDialog(
      context: context,
      builder: (context) {
        bool showPrePPN = false;
        bool showPoSoPrice = false;
        final Set<int> individualPrePPN = <int>{};
        final screenHeight = MediaQuery.of(context).size.height;
        final double dialogBodyHeight = (screenHeight - (isMobile ? 280.0 : 210.0)).clamp(300.0, 680.0);
        return StatefulBuilder(
          builder: (context, setDetailState) {
            return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          insetPadding: isMobile
              ? const EdgeInsets.symmetric(horizontal: 12, vertical: 14)
              : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
          contentPadding: EdgeInsets.all(isMobile ? 12 : 20),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withOpacity(0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.receipt_long_rounded, color: Color(0xFF38BDF8), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Detail Invoice #${tr.invoiceNo}',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isMobile) ...[
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_rounded, color: Color(0xFF94A3B8)),
                      tooltip: 'Menu Opsi Lainnya',
                      color: const Color(0xFF1E293B),
                      elevation: 8,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: const BorderSide(color: Color(0xFF334155)),
                      ),
                      onSelected: (val) {
                        if (val == 'lock') {
                          Navigator.pop(context);
                          _toggleTransactionLock(tr);
                        } else if (val == 'move') {
                          Navigator.pop(context);
                          _showMoveInvoiceItemsDialog(tr);
                        } else if (val == 'odoo') {
                          _prepareOdooTransfer(tr);
                        }
                      },
                      itemBuilder: (ctx) => [
                        if (!isKacab) ...[
                          PopupMenuItem(
                            value: 'lock',
                            child: Row(
                              children: [
                                Icon(
                                  tr.isLocked ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
                                  color: tr.isLocked ? Colors.greenAccent : Colors.amberAccent,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  tr.isLocked ? 'Buka Kunci (Unlock)' : 'Kunci Invoice (Lock)',
                                  style: TextStyle(
                                    color: tr.isLocked ? Colors.greenAccent : Colors.amberAccent,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'move',
                            child: Row(
                              children: [
                                Icon(Icons.swap_horiz_rounded, color: Colors.cyanAccent, size: 18),
                                SizedBox(width: 8),
                                Text(
                                  'Pindah / Gabung Item',
                                  style: TextStyle(color: Colors.cyanAccent, fontSize: 13, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (!isKacab) ...[
                          const PopupMenuItem(
                            value: 'odoo',
                            child: Row(
                              children: [
                                Icon(Icons.rocket_launch_rounded, color: Color(0xFFA855F7), size: 18),
                                SizedBox(width: 8),
                                Text(
                                  'Siapkan ke Odoo',
                                  style: TextStyle(color: Color(0xFFA855F7), fontSize: 13, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              )
            ],
          ),
          content: SizedBox(
            width: isMobile ? double.maxFinite : 920,
            height: dialogBodyHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Information Header Box (Statis - tidak ikut ter-scroll)
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(isMobile ? 10 : 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (isMobile) ...[
                        _buildDetailRow('Pelanggan:', customerInfo['fullDisplay']!, labelWidth: 78),
                        const SizedBox(height: 4),
                        _buildDetailRow('Kota/Provinsi:', '${tr.city}, ${tr.province}', labelWidth: 78),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 14,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _buildDetailRow('Status Kirim:', tr.status, isBadge: true, compactInline: true),
                            _buildDetailRow('Status Bayar:', statusBayarDisplay, isBadge: true, compactInline: true),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Divider(color: Color(0xFF1E293B), height: 1),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: _buildDetailRow(
                                'Tgl Inv:',
                                DateFormat('dd-MM-yy').format(tr.date),
                                labelWidth: 48,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildDetailRow(
                                'Tgl Kirim:',
                                ((tr.status == 'DIKIRIM' || tr.status == 'PARSIAL') && tr.deliveryDate != null)
                                    ? DateFormat('dd-MM-yy').format(tr.deliveryDate!)
                                    : '-',
                                labelWidth: 58,
                              ),
                            ),
                          ],
                        ),
                        if ((tr.statusTransfer == 'PAID' && tr.transferDate != null) || tr.erpSyncDate != null) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              if (tr.statusTransfer == 'PAID' && tr.transferDate != null)
                                _buildDetailRow(
                                  'Tgl PAID:',
                                  DateFormat('dd-MM-yy').format(tr.transferDate!),
                                  compactInline: true,
                                ),
                              if (tr.erpSyncDate != null)
                                _buildDetailRow(
                                  'Tgl ERP:',
                                  DateFormat('dd-MM-yy').format(tr.erpSyncDate!),
                                  compactInline: true,
                                ),
                            ],
                          ),
                        ],
                      ] else ...[
                        Row(
                          children: [
                            Expanded(child: _buildDetailRow('Pelanggan:', customerInfo['fullDisplay']!)),
                            const SizedBox(width: 16),
                            Expanded(child: _buildDetailRow('Kota/Provinsi:', '${tr.city}, ${tr.province}')),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(child: _buildDetailRow('Status Kirim:', tr.status, isBadge: true)),
                            const SizedBox(width: 16),
                            Expanded(child: _buildDetailRow('Status Bayar:', statusBayarDisplay, isBadge: true)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Divider(color: Color(0xFF1E293B)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(child: _buildDetailRow('Tgl Invoice:', DateFormat('dd-MM-yyyy').format(tr.date))),
                            const SizedBox(width: 16),
                            Expanded(
                              child: _buildDetailRow(
                                'Tgl Kirim:',
                                ((tr.status == 'DIKIRIM' || tr.status == 'PARSIAL') && tr.deliveryDate != null)
                                    ? DateFormat('dd-MM-yyyy').format(tr.deliveryDate!)
                                    : '-',
                              ),
                            ),
                          ],
                        ),
                        if ((tr.statusTransfer == 'PAID' && tr.transferDate != null) || tr.erpSyncDate != null) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              if (tr.statusTransfer == 'PAID' && tr.transferDate != null)
                                Expanded(child: _buildDetailRow('Tgl PAID:', DateFormat('dd-MM-yyyy').format(tr.transferDate!)))
                              else
                                const Spacer(),
                              const SizedBox(width: 16),
                              if (tr.erpSyncDate != null)
                                Expanded(
                                  child: _buildDetailRow(
                                    'Tgl ERP:',
                                    "${DateFormat('dd-MM-yyyy').format(tr.erpSyncDate!)}${tr.lampiranInvoiceNo.trim().isNotEmpty ? ' (via #${tr.lampiranInvoiceNo.replaceAll('#', '').trim()})' : ''}",
                                  ),
                                )
                              else
                                const Spacer(),
                            ],
                          ),
                        ],
                        if (tr.transferReceiptUrl != null && tr.transferReceiptUrl!.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          InkWell(
                            onTap: () => _showReceiptImageDialog(context, tr.transferReceiptUrl!),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0284C7).withOpacity(0.2),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.6)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.photo_camera_rounded, color: Color(0xFF38BDF8), size: 14),
                                  SizedBox(width: 6),
                                  Text('📷 Lihat Foto Bukti Transfer (Arsip Jateng)', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 10),
                
                // Section Label with Item Counter Badge (Statis)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Daftar Barang:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0284C7).withOpacity(0.2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${tr.items.length} Item',
                        style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),

                // Table Container with Internal Scroll (HANYA DAFTAR PRODUK INI YANG BISA DI-SCROLL!)
                Expanded(
                  child: Container(
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: Scrollbar(
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.vertical,
                        padding: const EdgeInsets.only(bottom: 10),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            return SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                                child: Table(
                                  columnWidths: isMobile
                                      ? const {
                                          0: FixedColumnWidth(35), // No
                                          1: FixedColumnWidth(190), // Nama Barang
                                          2: FixedColumnWidth(50), // Qty
                                          3: FixedColumnWidth(75), // Total Karton
                                          4: FixedColumnWidth(70), // Delivered
                                          5: FixedColumnWidth(140), // Harga Unit
                                          6: FixedColumnWidth(100), // Total
                                          7: FixedColumnWidth(60), // Disc (%)
                                          8: FixedColumnWidth(95), // Disc (Rp)
                                          9: FixedColumnWidth(125), // Subtotal
                                        }
                                      : const {
                                          0: FlexColumnWidth(0.35), // No
                                          1: FlexColumnWidth(2.0), // Nama Barang (Spacious)
                                          2: FlexColumnWidth(0.55), // Qty
                                          3: FlexColumnWidth(0.78), // Total Karton
                                          4: FlexColumnWidth(0.72), // Delivered
                                          5: FlexColumnWidth(1.5), // Harga Unit
                                          6: FlexColumnWidth(1.12), // Total
                                          7: FlexColumnWidth(0.68), // Disc %
                                          8: FlexColumnWidth(1.02), // Disc Rp
                                          9: FlexColumnWidth(1.3), // Subtotal
                                        },
                                  children: [
                                    TableRow(
                                      decoration: const BoxDecoration(color: Color(0xFF1E293B)),
                                      children: [
                                        _buildTableCell('No', isHeader: true, align: TextAlign.center),
                                        _buildTableCell('Nama Barang', isHeader: true),
                                        _buildTableCell('Qty', isHeader: true, align: TextAlign.center),
                                        _buildTableCell('Total Karton', isHeader: true, align: TextAlign.center),
                                        _buildTableCell('Delivered', isHeader: true, align: TextAlign.center),
                                        // Tappable Harga Unit header — toggle pre-PPN display
                                         Padding(
                                           padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                                           child: InkWell(
                                             onTap: () {
                                               setDetailState(() {
                                                 showPoSoPrice = !showPoSoPrice;
                                                 showPrePPN = showPoSoPrice;
                                                 if (!showPoSoPrice) individualPrePPN.clear();
                                               });
                                             },
                                             borderRadius: BorderRadius.circular(4),
                                             child: Row(
                                               mainAxisAlignment: MainAxisAlignment.end,
                                               mainAxisSize: MainAxisSize.min,
                                               children: [
                                                 Text(
                                                   showPoSoPrice ? 'Harga Unit\n(PT PO/SO)' : 'Harga Unit',
                                                   textAlign: TextAlign.right,
                                                   style: TextStyle(
                                                     color: showPoSoPrice ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                                     fontSize: 11,
                                                     fontWeight: FontWeight.bold,
                                                   ),
                                                 ),
                                                 const SizedBox(width: 3),
                                                 Icon(
                                                   showPoSoPrice ? Icons.toggle_on_rounded : Icons.toggle_off_outlined,
                                                   color: showPoSoPrice ? const Color(0xFF38BDF8) : const Color(0xFF64748B),
                                                   size: 18,
                                                 ),
                                               ],
                                             ),
                                           ),
                                         ),
                                        _buildTableCell('Total', isHeader: true, align: TextAlign.right),
                                        _buildTableCell('Disc (%)', isHeader: true, align: TextAlign.center),
                                        _buildTableCell('Disc (Rp)', isHeader: true, align: TextAlign.right),
                                        _buildTableCell('Subtotal', isHeader: true, align: TextAlign.right),
                                      ],
                                    ),
                                    ...tr.items.asMap().entries.map((entry) {
                                      final index = entry.key;
                                      final item = entry.value;
                                      final totalBeforeDisc = item.isBonus ? 0.0 : item.qty * item.price;
                                      final discRp = item.isBonus ? 0.0 : totalBeforeDisc * (item.discountPercent / 100);
                                      final bool showRowPrePpn = !item.isBonus && (showPrePPN || individualPrePPN.contains(index));
                                      final isEven = index % 2 == 0;

                                      Product? product = prodMap[item.productName.toLowerCase().trim()] ??
                                          prodCodeMap[item.productId.toLowerCase().trim()] ??
                                          prodIdMap[item.productId];
                                      final isiKarton = product?.isiKarton ?? 0;
                                      final totalKarton = (isiKarton > 0 && item.qty > 0) ? (item.qty / isiKarton) : 0.0;
                                      final totalKartonStr = (isiKarton > 0 && item.qty > 0)
                                          ? ((totalKarton % 1 == 0 ? totalKarton.toInt().toString() : totalKarton.toStringAsFixed(1)) + ' Ktn')
                                          : '-';

                                      final double effectiveDelivered = (tr.status == 'DIKIRIM' && item.deliveredQty <= 0)
                                          ? item.qty
                                          : item.deliveredQty;
                                      final bool isAllDelivered = (item.qty - effectiveDelivered) <= 0.001;
                                      final String deliveredStr = effectiveDelivered % 1 == 0
                                          ? effectiveDelivered.toInt().toString()
                                          : effectiveDelivered.toStringAsFixed(1);

                                      return TableRow(
                                        decoration: BoxDecoration(
                                          color: isEven ? Colors.transparent : Colors.white.withOpacity(0.02),
                                          border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.04))),
                                        ),
                                        children: [
                                          _buildTableCell('${index + 1}', align: TextAlign.center),
                                          _buildTableCell('${item.displayNameWithBonus}\n(${item.weightKg.toStringAsFixed(2)} kg)'),
                                          _buildTableCell(item.qty.toStringAsFixed(0), align: TextAlign.center),
                                          _buildTableCell(totalKartonStr, align: TextAlign.center, isBold: totalKarton > 0),
                                          _buildTableCell(
                                            deliveredStr,
                                            align: TextAlign.center,
                                            isBold: !isAllDelivered,
                                            textColor: isAllDelivered ? Colors.white : Colors.redAccent,
                                          ),
                                          // Tappable Harga Unit cell (Per-row click or toggled by Header)
                                          Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                            child: InkWell(
                                              onTap: item.isBonus
                                                  ? null
                                                  : () {
                                                      setDetailState(() {
                                                        if (individualPrePPN.contains(index)) {
                                                          individualPrePPN.remove(index);
                                                        } else {
                                                          individualPrePPN.add(index);
                                                        }
                                                      });
                                                    },
                                              borderRadius: BorderRadius.circular(4),
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                                child: Column(
                                                  mainAxisAlignment: MainAxisAlignment.center,
                                                  crossAxisAlignment: CrossAxisAlignment.end,
                                                  children: [
                                                    Text(
                                                      item.isBonus ? 'Rp 0' : _rupiahFormatter.format(item.price),
                                                      textAlign: TextAlign.right,
                                                      style: const TextStyle(color: Colors.white, fontSize: 12),
                                                    ),
                                                    if (showRowPrePpn) ...[
                                                      const SizedBox(height: 2),
                                                      FittedBox(
                                                        fit: BoxFit.scaleDown,
                                                        alignment: Alignment.centerRight,
                                                        child: Text(
                                                          'Sblm: Rp ${NumberFormat('#,##0.##', 'id_ID').format(item.price / 1.11)}',
                                                          textAlign: TextAlign.right,
                                                          style: const TextStyle(
                                                            color: Colors.amberAccent,
                                                            fontSize: 10.5,
                                                            fontWeight: FontWeight.bold,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                    if ((showPoSoPrice || individualPrePPN.contains(index)) && product != null && product.pricePoSo > 0) ...[
                                                      const SizedBox(height: 2),
                                                      FittedBox(
                                                        fit: BoxFit.scaleDown,
                                                        alignment: Alignment.centerRight,
                                                        child: Text(
                                                          'PO/SO: ${_rupiahFormatter.format(product.pricePoSo)}',
                                                          textAlign: TextAlign.right,
                                                          style: const TextStyle(
                                                            color: Color(0xFF38BDF8),
                                                            fontSize: 10,
                                                            fontWeight: FontWeight.w600,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                          _buildDualAmountCell(
                                            item.isBonus ? 'Rp 0' : _rupiahFormatter.format(totalBeforeDisc),
                                            prePpnAmount: totalBeforeDisc > 0 ? totalBeforeDisc / 1.11 : null,
                                            showPrePpn: showRowPrePpn,
                                          ),
                                          _buildTableCell(item.isBonus ? '-' : (item.discountPercent > 0 ? '${item.discountPercent.toStringAsFixed(1)}%' : '-'), align: TextAlign.center),
                                          _buildDualAmountCell(
                                            item.isBonus ? '-' : (discRp > 0 ? _rupiahFormatter.format(discRp) : '-'),
                                            prePpnAmount: discRp > 0 ? discRp / 1.11 : null,
                                            showPrePpn: showRowPrePpn && discRp > 0,
                                          ),
                                          _buildDualAmountCell(
                                            item.isBonus ? 'Rp 0' : _rupiahFormatter.format(item.subtotal),
                                            prePpnAmount: item.subtotal > 0 ? item.subtotal / 1.11 : null,
                                            showPrePpn: showRowPrePpn,
                                            isBold: true,
                                          ),
                                        ],
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),

                // Delivery Batches History Section (Kloter 1, 2, dst.)
                if (tr.deliveryBatches.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.local_shipping_rounded, color: Colors.amberAccent, size: 15),
                          SizedBox(width: 6),
                          Text(
                            'Riwayat Kloter Pengiriman:',
                            style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.amberAccent.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${tr.deliveryBatches.length} Kloter',
                          style: const TextStyle(color: Colors.amberAccent, fontSize: 10.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    constraints: BoxConstraints(maxHeight: isMobile ? 74 : 92),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amberAccent.withOpacity(0.3)),
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: tr.deliveryBatches.map((batch) {
                        double batchKtn = 0.0;
                        final itemLabels = batch.items.map((bi) {
                          final p = prodMap[bi.productName.toLowerCase().trim()] ??
                              prodCodeMap[bi.productId.toLowerCase().trim()] ??
                              prodIdMap[bi.productId];
                          final isi = p?.isiKarton ?? 0;
                          if (isi > 0) {
                            final k = bi.qty / isi;
                            batchKtn += k;
                            return '${bi.productName} (${fmtKtn(k)})';
                          }
                          return '${bi.productName} (${bi.qty.toInt()} pcs)';
                        }).join(', ');
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.amberAccent.withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'Kloter ${batch.batchNumber} • ${DateFormat('dd-MM-yyyy').format(batch.deliveryDate)}',
                                  style: const TextStyle(color: Colors.amberAccent, fontSize: 10.5, fontWeight: FontWeight.bold),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '$itemLabels — ${batchKtn > 0 ? '${fmtKtn(batchKtn)} • ' : ''}${_rupiahFormatter.format(batch.totalSubtotal)}',
                                  style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      ),
                    ),
                  ),
                ],

                // Moved Items History Section (shown only if items were moved)
                if (tr.movedItems.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          children: [
                            const Icon(Icons.history_rounded, color: Colors.purpleAccent, size: 16),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Riwayat Item Dipindah → Invoice #${tr.movedToInvoice}',
                                style: const TextStyle(color: Colors.purpleAccent, fontWeight: FontWeight.bold, fontSize: 13),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.purpleAccent.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${tr.movedItems.length} Item',
                          style: const TextStyle(color: Colors.purpleAccent, fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    constraints: BoxConstraints(maxHeight: isMobile ? 100 : 120),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.purpleAccent.withOpacity(0.3)),
                    ),
                    child: Scrollbar(
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.vertical,
                        padding: const EdgeInsets.only(bottom: 10),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            return SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                                child: Table(
                                  columnWidths: isMobile
                                      ? const {
                                          0: FixedColumnWidth(35),
                                          1: FixedColumnWidth(190),
                                          2: FixedColumnWidth(50),
                                          3: FixedColumnWidth(75),
                                          4: FixedColumnWidth(140),
                                          5: FixedColumnWidth(100),
                                          6: FixedColumnWidth(60),
                                          7: FixedColumnWidth(95),
                                          8: FixedColumnWidth(125),
                                        }
                                      : const {
                                          0: FlexColumnWidth(0.35),
                                          1: FlexColumnWidth(2.3),
                                          2: FlexColumnWidth(0.65),
                                          3: FlexColumnWidth(0.85),
                                          4: FlexColumnWidth(1.55),
                                          5: FlexColumnWidth(1.2),
                                          6: FlexColumnWidth(0.75),
                                          7: FlexColumnWidth(1.1),
                                          8: FlexColumnWidth(1.4),
                                        },
                                  children: [
                                    TableRow(
                                      decoration: BoxDecoration(color: Colors.purpleAccent.withOpacity(0.12)),
                                      children: [
                                        _buildTableCell('No', isHeader: true, align: TextAlign.center),
                                        _buildTableCell('Nama Barang', isHeader: true),
                                        _buildTableCell('Qty', isHeader: true, align: TextAlign.center),
                                        _buildTableCell('Total Karton', isHeader: true, align: TextAlign.center),
                                        _buildTableCell(showPrePPN ? 'Harga Unit\n(Sblm PPN)' : 'Harga Unit', isHeader: true, align: TextAlign.right),
                                        _buildTableCell('Total', isHeader: true, align: TextAlign.right),
                                        _buildTableCell('Disc (%)', isHeader: true, align: TextAlign.center),
                                        _buildTableCell('Disc (Rp)', isHeader: true, align: TextAlign.right),
                                        _buildTableCell('Subtotal', isHeader: true, align: TextAlign.right),
                                      ],
                                    ),
                                    ...tr.movedItems.asMap().entries.map((entry) {
                                      final index = entry.key;
                                      final item = entry.value;
                                      final isEven = index % 2 == 0;
                                      final totalBeforeDisc = item.isBonus ? 0.0 : item.qty * item.price;
                                      final discRp = item.isBonus ? 0.0 : totalBeforeDisc * (item.discountPercent / 100);

                                      Product? product = prodMap[item.productName.toLowerCase().trim()] ??
                                          prodCodeMap[item.productId.toLowerCase().trim()] ??
                                          prodIdMap[item.productId];
                                      final isiKarton = product?.isiKarton ?? 0;
                                      final totalKarton = (isiKarton > 0 && item.qty > 0) ? (item.qty / isiKarton) : 0.0;
                                      final totalKartonStr = (isiKarton > 0 && item.qty > 0)
                                          ? ((totalKarton % 1 == 0 ? totalKarton.toInt().toString() : totalKarton.toStringAsFixed(1)) + ' Ktn')
                                          : '-';

                                      return TableRow(
                                        decoration: BoxDecoration(
                                          color: isEven ? Colors.transparent : Colors.white.withOpacity(0.02),
                                          border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.04))),
                                        ),
                                        children: [
                                          _buildTableCell('${index + 1}', align: TextAlign.center),
                                          _buildTableCell('${item.displayNameWithBonus}\n(${item.weightKg.toStringAsFixed(2)} kg)'),
                                          _buildTableCell(item.qty.toStringAsFixed(0), align: TextAlign.center),
                                          _buildTableCell(totalKartonStr, align: TextAlign.center, isBold: totalKarton > 0),
                                          // Tappable Harga Unit cell
                                          Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                            child: Column(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                Text(
                                                  item.isBonus ? 'Rp 0' : _rupiahFormatter.format(item.price),
                                                  textAlign: TextAlign.right,
                                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                                ),
                                                if (showPoSoPrice && product != null && product.pricePoSo > 0) ...[
                                                  const SizedBox(height: 2),
                                                  FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    alignment: Alignment.centerRight,
                                                    child: Text(
                                                      'PO/SO: ${_rupiahFormatter.format(product.pricePoSo)}',
                                                      textAlign: TextAlign.right,
                                                      style: const TextStyle(
                                                        color: Color(0xFF38BDF8),
                                                        fontSize: 10,
                                                        fontWeight: FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                                if (!item.isBonus && showPrePPN) ...[
                                                  const SizedBox(height: 2),
                                                  FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    alignment: Alignment.centerRight,
                                                    child: Text(
                                                      'Sblm: Rp ${NumberFormat('#,##0.##', 'id_ID').format(item.price / 1.11)}',
                                                      textAlign: TextAlign.right,
                                                      style: const TextStyle(
                                                        color: Colors.amberAccent,
                                                        fontSize: 10.5,
                                                        fontWeight: FontWeight.bold,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          _buildDualAmountCell(
                                            item.isBonus ? 'Rp 0' : _rupiahFormatter.format(totalBeforeDisc),
                                            prePpnAmount: totalBeforeDisc > 0 ? totalBeforeDisc / 1.11 : null,
                                            showPrePpn: !item.isBonus && showPrePPN,
                                          ),
                                          _buildTableCell(item.isBonus ? '-' : (item.discountPercent > 0 ? '${item.discountPercent.toStringAsFixed(1)}%' : '-'), align: TextAlign.center),
                                          _buildDualAmountCell(
                                            item.isBonus ? '-' : (discRp > 0 ? _rupiahFormatter.format(discRp) : '-'),
                                            prePpnAmount: discRp > 0 ? discRp / 1.11 : null,
                                            showPrePpn: !item.isBonus && showPrePPN && discRp > 0,
                                          ),
                                          _buildDualAmountCell(
                                            item.isBonus ? 'Rp 0' : _rupiahFormatter.format(item.subtotal),
                                            prePpnAmount: item.subtotal > 0 ? item.subtotal / 1.11 : null,
                                            showPrePpn: !item.isBonus && showPrePPN,
                                            isBold: true,
                                          ),
                                        ],
                                      );
                                    }),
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

                SizedBox(height: isMobile ? 8 : 10),

                // 1. Dedicated Note / Catatan Card (Statis, dibatasi tinggi agar tidak menindih tabel)
                if (tr.note.isNotEmpty) ...[
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.all(isMobile ? 8 : 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.35)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0284C7).withOpacity(0.2),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.sticky_note_2_outlined, color: Color(0xFF38BDF8), size: 14),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'Catatan / Keterangan:',
                              style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11.5),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: isMobile ? 46 : 64),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              tr.note,
                              style: const TextStyle(color: Color(0xFFF1F5F9), fontSize: 11.5, height: 1.3),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: isMobile ? 6 : 8),
                ],

                // 2. Dedicated Grand Total Card (Statis - tidak ikut ter-scroll)
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 14, vertical: isMobile ? 8 : 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'GrandTotal Karton:',
                            style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.w600, fontSize: 12),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7).withOpacity(0.2),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                            ),
                            child: Text(
                              grandTotalKartonStr,
                              style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      if (showPrePPN || individualPrePPN.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        const Divider(color: Color(0xFF1E293B), height: 1),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Untaxed Amount (Sblm PPN 11%):',
                              style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.w600, fontSize: 11.5),
                            ),
                            Text(
                              'Rp ${NumberFormat('#,##0.##', 'id_ID').format(tr.grandTotal / 1.11)}',
                              style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Taxes (PPN 11%):',
                              style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w600, fontSize: 11.5),
                            ),
                            Text(
                              'Rp ${NumberFormat('#,##0.##', 'id_ID').format(tr.grandTotal - (tr.grandTotal / 1.11))}',
                              style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 6),
                      const Divider(color: Color(0xFF1E293B), height: 1),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'GRAND TOTAL:',
                            style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          Text(
                            _rupiahFormatter.format(tr.grandTotal),
                            style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 17),
                          ),
                        ],
                      ),
                      if (tr.status == 'PARSIAL' || (hasPartialOrBatches && remainingTotalKarton > 0.001)) ...[
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Terkirim: ${fmtKtn(deliveredTotalKarton)} (${_rupiahFormatter.format(tr.deliveredTotal)})',
                              style: const TextStyle(color: Colors.amberAccent, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                            Text(
                              'Sisa Belum Dikirim: ${fmtKtn(remainingTotalKarton)}',
                              style: const TextStyle(color: Colors.orangeAccent, fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        actions: [
          if (isMobile) ...[
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isKacab && (tr.status == 'PENDING' || tr.status == 'PARSIAL')) ...[
                  ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _showUpdateDeliveryStatusDialog(tr);
                    },
                    icon: const Icon(Icons.local_shipping_rounded, color: Colors.white, size: 16),
                    label: Text(
                      tr.status == 'PARSIAL' ? 'Kirim Sisa Barang' : 'Update Status Kirim',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    if (!isKacab) ...[
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(context);
                            _showEditTransactionDialog(tr);
                          },
                          icon: const Icon(Icons.edit_note_rounded, color: Colors.white, size: 16),
                          label: const Text('Edit Transaksi', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFD97706),
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _showPrintDialog(tr, isDownload: true),
                        icon: const Icon(Icons.download_rounded, color: Colors.redAccent, size: 16),
                        label: const Text('Download PDF', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 12)),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Colors.redAccent, width: 1.5),
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _showPrintDialog(tr, isDownload: false),
                        icon: const Icon(Icons.print_rounded, color: Colors.white, size: 16),
                        label: const Text('Cetak / Print', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFF475569)),
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        child: const Text('Tutup', style: TextStyle(color: Color(0xFFCBD5E1), fontWeight: FontWeight.bold, fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ],
            )
          ] else ...[
              if (!isKacab) ...[
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    _toggleTransactionLock(tr);
                  },
                  icon: Icon(
                    tr.isLocked ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
                    color: tr.isLocked ? Colors.greenAccent : Colors.amberAccent,
                    size: 18,
                  ),
                  label: Text(
                    tr.isLocked ? 'Buka Kunci' : 'Kunci Invoice',
                    style: TextStyle(
                      color: tr.isLocked ? Colors.greenAccent : Colors.amberAccent,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: tr.isLocked ? Colors.greenAccent : Colors.amberAccent, width: 1.5),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    _showEditTransactionDialog(tr);
                  },
                  icon: const Icon(Icons.edit_note_rounded, color: Colors.white, size: 18),
                  label: const Text('Edit Transaksi', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD97706),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                if (isThisLa) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _showManageLaSourcesDialog(tr);
                    },
                    icon: const Icon(Icons.playlist_add_rounded, color: Colors.purpleAccent, size: 18),
                    label: const Text('Kelola / Tambah Asal', style: TextStyle(color: Colors.purpleAccent, fontWeight: FontWeight.bold, fontSize: 13)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.purpleAccent, width: 1.5),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
                if (tr.status == 'PENDING' || tr.status == 'PARSIAL') ...[
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _showUpdateDeliveryStatusDialog(tr);
                    },
                    icon: const Icon(Icons.local_shipping_rounded, color: Colors.white, size: 17),
                    label: Text(
                      tr.status == 'PARSIAL' ? 'Kirim Sisa Barang' : 'Update Kirim',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
              ],
                            OutlinedButton.icon(
                onPressed: () => _showPrintDialog(tr, isDownload: true),
                icon: const Icon(Icons.download_rounded, color: Colors.redAccent, size: 18),
                label: const Text('Download PDF', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 13)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Colors.redAccent, width: 1.5),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              if (!isKacab) ...[
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: () => _prepareOdooTransfer(tr),
                  icon: const Icon(Icons.rocket_launch_rounded, color: Colors.white, size: 16),
                  label: const Text('Siapkan ke Odoo', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF7C3AED),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: () => _showPrintDialog(tr, isDownload: false),
                icon: const Icon(Icons.print_rounded, color: Colors.white, size: 18),
                label: const Text('Cetak / Print', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0284C7),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF475569)),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                child: const Text('Tutup', style: TextStyle(color: Color(0xFFCBD5E1), fontWeight: FontWeight.bold, fontSize: 13)),
              ),
            ],
          ],
        );
          },
        );
      },
    );
  }

  void _showInsufficientStockWarningDialog(BuildContext context, String rawError) {
    final String cleanMessage = rawError.replaceAll("Exception: ", "").replaceAll("STOK_TIDAK_CUKUP:\n", "").trim();

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent, size: 26),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'TIDAK BISA UPDATE STATUS PENGIRIMAN',
                  style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Stok fisik di Master Barang tidak mencukupi untuk melakukan pengiriman transaksi ini:',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.redAccent.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.redAccent.withOpacity(0.4)),
                ),
                child: Text(
                  cleanMessage,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 13, height: 1.4, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Harap perbarui stok di menu Master Barang / Input Stok terlebih dahulu!',
                style: TextStyle(color: Colors.amberAccent, fontSize: 12, fontStyle: FontStyle.italic),
              ),
            ],
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF334155)),
              onPressed: () => Navigator.pop(context),
              child: const Text('Tutup', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  // Update delivery status (DIKIRIM / PENDING) & delivery date dialog
  void _showUpdateDeliveryStatusDialog(model_tr.Transaction tr) {
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final isDabActive = trProvider.isDabModeActive;

    if (tr.isLocked && !isDabActive) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invoice #${tr.invoiceNo} sedang dikunci (LOCKED) 🔒. Buka kunci terlebih dahulu untuk mengubah status pengiriman.'),
          backgroundColor: Colors.amber[900],
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    String currentDeliveryStatus = (tr.status == 'DIKIRIM' || tr.status == 'PENDING') ? tr.status : 'DIKIRIM';
    DateTime currentDeliveryDate = (tr.status == 'PARSIAL') ? DateTime.now() : (tr.deliveryDate ?? DateTime.now());
    bool isSubmitting = false;

    final bool isLampiranTr = tr.isLampiran || tr.invoiceNo.toString().toUpperCase().startsWith('LA');
    final Map<int, bool> checkedShipItems = {};
    final Map<int, TextEditingController> shipQtyControllers = {};
    for (int i = 0; i < tr.items.length; i++) {
      final item = tr.items[i];
      final double rem = item.remainingQty;
      final bool isDone = rem <= 0.001;
      checkedShipItems[i] = !isDone;
      shipQtyControllers[i] = TextEditingController(
        text: isDone ? '0' : (rem % 1 == 0 ? rem.toInt().toString() : rem.toStringAsFixed(2)),
      );
    }
    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final bool showPartialChecklist = !isLampiranTr && tr.items.isNotEmpty && tr.status != 'DIKIRIM';

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              title: Row(
                children: [
                  Text('Update Status Pengiriman #${tr.invoiceNo}', style: const TextStyle(color: Colors.white)),
                  if (isDabActive) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.amber.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: Colors.amberAccent),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.shield_rounded, color: Colors.amberAccent, size: 12),
                          SizedBox(width: 4),
                          Text('DAB MODE', style: TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              content: SizedBox(
                width: 540,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  if (isSubmitting) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.4)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(color: Color(0xFF38BDF8)),
                          const SizedBox(height: 16),
                          Text(
                            isDabActive
                                ? 'Memproses Update Status (Bypass Stok DAB)...'
                                : (currentDeliveryStatus == 'DIKIRIM'
                                    ? 'Memproses Potong Stok & Update Status DIKIRIM...'
                                    : 'Memproses Mengembalikan Stok & Update Status PENDING...'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Mohon tunggu sebentar, sedang menyinkronkan data...',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    if (isDabActive) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF78350F).withOpacity(0.35),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amberAccent.withOpacity(0.6)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 18),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Mode DAB Aktif: Mengubah status ke DIKIRIM TIDAK AKAN memotong stok fisik gudang.',
                                style: TextStyle(color: Color(0xFFFDE68A), fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const Text(
                      'Pilih Status Barang Delivered:',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: currentDeliveryStatus,
                      dropdownColor: const Color(0xFF1E293B),
                      style: const TextStyle(color: Colors.white),
                      decoration: _buildInputDecoration(hint: 'Status Pengiriman'),
                      items: [
                        DropdownMenuItem(
                          value: 'DIKIRIM',
                          child: Text(
                            tr.status == 'PARSIAL'
                                ? (isDabActive ? 'KIRIM LANJUTAN / SELESAIKAN (Mode DAB)' : 'KIRIM LANJUTAN / SELESAIKAN (Stok Berkurang)')
                                : (isDabActive ? 'DIKIRIM (Bypass Stok - Mode DAB)' : 'DIKIRIM (Stok Berkurang)'),
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'PENDING',
                          child: Text(isDabActive ? 'PENDING (Bypass Stok - Mode DAB)' : 'PENDING (Batalkan Semua / Belum Dikirim)'),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            currentDeliveryStatus = val;
                          });
                        }
                      },
                    ),
                    if (currentDeliveryStatus == 'DIKIRIM') ...[
                      const SizedBox(height: 14),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          tr.status == 'PARSIAL' ? 'Tanggal Dikirim (Kloter Ini):' : 'Tanggal Dikirim:',
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                        ),
                        subtitle: Text(
                          DateFormat('dd MMMM yyyy').format(currentDeliveryDate),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        trailing: const Icon(Icons.calendar_today_rounded, color: Color(0xFF38BDF8)),
                        onTap: () async {
                          final pickedDate = await showDatePicker(
                            context: context,
                            initialDate: currentDeliveryDate,
                            firstDate: DateTime(2025),
                            lastDate: DateTime(2030),
                          );
                          if (pickedDate != null) {
                            setDialogState(() {
                              currentDeliveryDate = pickedDate;
                            });
                          }
                        },
                      ),
                      if (showPartialChecklist) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Expanded(
                                    child: Text(
                                      '📦 Checklist Barang Dikirim (Kloter Ini)',
                                      style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 12),
                                    ),
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: () {
                                          setDialogState(() {
                                            for (int i = 0; i < tr.items.length; i++) {
                                              final rem = tr.items[i].remainingQty;
                                              if (rem > 0.001) {
                                                checkedShipItems[i] = true;
                                                shipQtyControllers[i]?.text = rem % 1 == 0 ? rem.toInt().toString() : rem.toStringAsFixed(2);
                                              }
                                            }
                                          });
                                        },
                                        child: const Text('Semua Sisa', style: TextStyle(color: Colors.greenAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                                      ),
                                      const SizedBox(width: 6),
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: () {
                                          setDialogState(() {
                                            for (int i = 0; i < tr.items.length; i++) {
                                              checkedShipItems[i] = false;
                                            }
                                          });
                                        },
                                        child: const Text('Kosongkan', style: TextStyle(color: Colors.orangeAccent, fontSize: 11)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Centang & atur Qty yang dikirim sekarang. Barang yang tidak dicentang / sisa kurang tetap PENDING (status menjadi PARSIAL).',
                                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                              ),
                              const SizedBox(height: 8),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxHeight: 260),
                                child: ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: tr.items.length,
                                  separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 10),
                                  itemBuilder: (ctx, i) {
                                    final item = tr.items[i];
                                    final double rem = item.remainingQty;
                                    final bool isDone = rem <= 0.001;
                                    final bool isChecked = checkedShipItems[i] ?? false;

                                    int isiKarton = 0;
                                    try {
                                      final pMatch = productProvider.products.firstWhere(
                                        (p) => p.id.trim().toUpperCase() == item.productId.trim().toUpperCase() ||
                                            p.name.trim().toUpperCase() == item.productName.trim().toUpperCase(),
                                      );
                                      isiKarton = pMatch.isiKarton;
                                    } catch (_) {}

                                    final double parsedInput = double.tryParse(shipQtyControllers[i]?.text ?? '') ?? 0.0;
                                    final double clampedInput = parsedInput.clamp(0.0, rem);
                                    final String ktnHint = isiKarton > 0
                                        ? ' (${(clampedInput / isiKarton).toStringAsFixed(clampedInput % isiKarton == 0 ? 0 : 1)} Ktn)'
                                        : '';

                                    return Opacity(
                                      opacity: isDone ? 0.65 : 1.0,
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.center,
                                        children: [
                                          Checkbox(
                                            value: isDone ? true : isChecked,
                                            activeColor: isDone ? Colors.green : const Color(0xFF38BDF8),
                                            onChanged: isDone
                                                ? null
                                                : (v) {
                                                    setDialogState(() {
                                                      checkedShipItems[i] = v ?? false;
                                                      if ((v ?? false) && (double.tryParse(shipQtyControllers[i]?.text ?? '') ?? 0) <= 0) {
                                                        shipQtyControllers[i]?.text = rem % 1 == 0 ? rem.toInt().toString() : rem.toStringAsFixed(2);
                                                      }
                                                    });
                                                  },
                                          ),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  '${item.productName}${item.isBonus ? ' [BONUS]' : ''}',
                                                  style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  isDone
                                                      ? 'Order: ${item.qty % 1 == 0 ? item.qty.toInt() : item.qty} • Terkirim penuh ✓'
                                                      : 'Order: ${item.qty % 1 == 0 ? item.qty.toInt() : item.qty} | Sudah: ${item.deliveredQty % 1 == 0 ? item.deliveredQty.toInt() : item.deliveredQty} | Sisa: ${rem % 1 == 0 ? rem.toInt() : rem}${isiKarton > 0 ? ' (${(rem / isiKarton).toStringAsFixed(rem % isiKarton == 0 ? 0 : 1)} Ktn)' : ''}',
                                                  style: TextStyle(
                                                    color: isDone ? Colors.greenAccent : const Color(0xFF94A3B8),
                                                    fontSize: 10,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          if (isDone)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: Colors.green.withOpacity(0.18),
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(color: Colors.greenAccent.withOpacity(0.5)),
                                              ),
                                              child: const Text('✓ Done', style: TextStyle(color: Colors.greenAccent, fontSize: 10, fontWeight: FontWeight.bold)),
                                            )
                                          else
                                            Column(
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                SizedBox(
                                                  width: 78,
                                                  height: 32,
                                                  child: TextField(
                                                    controller: shipQtyControllers[i],
                                                    enabled: isChecked,
                                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                      color: isChecked ? Colors.white : Colors.white38,
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.bold,
                                                    ),
                                                    decoration: InputDecoration(
                                                      isDense: true,
                                                      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                                      filled: true,
                                                      fillColor: const Color(0xFF1E293B),
                                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Colors.white24)),
                                                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                                                    ),
                                                    onChanged: (_) => setDialogState(() {}),
                                                  ),
                                                ),
                                                if (ktnHint.isNotEmpty)
                                                  Padding(
                                                    padding: const EdgeInsets.only(top: 2),
                                                    child: Text(
                                                      ktnHint.trim(),
                                                      style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 9.5, fontWeight: FontWeight.w600),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                              Builder(
                                builder: (_) {
                                  double totalShipNow = 0.0;
                                  double totalRemAll = 0.0;
                                  for (int i = 0; i < tr.items.length; i++) {
                                    final rem = tr.items[i].remainingQty;
                                    totalRemAll += rem;
                                    if (rem > 0.001 && (checkedShipItems[i] ?? false)) {
                                      final q = (double.tryParse(shipQtyControllers[i]?.text ?? '') ?? 0.0).clamp(0.0, rem);
                                      totalShipNow += q;
                                    }
                                  }
                                  final bool willBeFull = totalShipNow > 0.001 && (totalRemAll - totalShipNow) <= 0.001;
                                  return Container(
                                    margin: const EdgeInsets.only(top: 8),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: willBeFull
                                          ? Colors.green.withOpacity(0.12)
                                          : (totalShipNow > 0.001 ? Colors.amber.withOpacity(0.12) : Colors.red.withOpacity(0.12)),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: willBeFull
                                            ? Colors.greenAccent.withOpacity(0.4)
                                            : (totalShipNow > 0.001 ? Colors.amberAccent.withOpacity(0.4) : Colors.redAccent.withOpacity(0.4)),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          willBeFull ? Icons.check_circle_outline : Icons.local_shipping_outlined,
                                          size: 14,
                                          color: willBeFull ? Colors.greenAccent : (totalShipNow > 0.001 ? Colors.amberAccent : Colors.redAccent),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            totalShipNow <= 0.001
                                                ? 'Belum ada item yang dipilih untuk dikirim.'
                                                : (willBeFull
                                                    ? 'Total dikirim kloter ini: ${totalShipNow % 1 == 0 ? totalShipNow.toInt() : totalShipNow.toStringAsFixed(1)} unit → Status akhir: DIKIRIM (100% Selesai)'
                                                    : 'Dikirim kloter ini: ${totalShipNow % 1 == 0 ? totalShipNow.toInt() : totalShipNow.toStringAsFixed(1)} / ${totalRemAll % 1 == 0 ? totalRemAll.toInt() : totalRemAll.toStringAsFixed(1)} sisa → Status akhir: PARSIAL'),
                                            style: TextStyle(
                                              color: willBeFull ? Colors.greenAccent : (totalShipNow > 0.001 ? Colors.amberAccent : Colors.redAccent),
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.info_outline_rounded, color: Color(0xFF38BDF8), size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (isDabActive)
                                  const Text(
                                    'Mode DAB: Perubahan status pengiriman tidak akan menambah atau mengurangi stok barang di database produk.',
                                    style: TextStyle(color: Color(0xFFFDE68A), fontSize: 11, fontWeight: FontWeight.bold),
                                  )
                                else if (tr.isLampiran || tr.invoiceNo.toString().toUpperCase().startsWith('LA'))
                                  Text(
                                    currentDeliveryStatus == 'DIKIRIM'
                                        ? 'Invoice Lampiran: Mengubah ke DIKIRIM akan otomatis memotong stok untuk invoice sampel (SA) yang masih PENDING dan menandai seluruh sampel DIKIRIM (tanpa double stock).'
                                        : 'Invoice Lampiran: Mengubah ke PENDING akan mengembalikan stok untuk seluruh invoice sampel (SA) dan mengubah statusnya menjadi PENDING.',
                                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                  )
                                else
                                  Text(
                                    currentDeliveryStatus == 'DIKIRIM'
                                        ? 'Status DIKIRIM akan otomatis mengurangi stok barang pada database produk.'
                                        : 'Status PENDING mengembalikan stok barang ke database produk.',
                                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                  ),
                                if (tr.lampiranInvoiceNo.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    'ℹ️ Terhubung dengan Lampiran #${tr.lampiranInvoiceNo}. Status Lampiran akan otomatis tersinkronisasi jika seluruh sampel terkirim.',
                                    style: const TextStyle(color: Colors.cyanAccent, fontSize: 10, fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
                ),
              ),
              actions: [
                if (!isSubmitting)
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Batal', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 13)),
                  ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isSubmitting
                        ? Colors.grey[800]
                        : (isDabActive ? const Color(0xFFD97706) : const Color(0xFF0284C7)),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          Map<int, double>? shipMap;
                          if (currentDeliveryStatus == 'DIKIRIM' && showPartialChecklist) {
                            shipMap = {};
                            for (int i = 0; i < tr.items.length; i++) {
                              final rem = tr.items[i].remainingQty;
                              if (rem > 0.001 && (checkedShipItems[i] ?? false)) {
                                final q = (double.tryParse(shipQtyControllers[i]?.text ?? '') ?? 0.0).clamp(0.0, rem);
                                if (q > 0.001) {
                                  shipMap[i] = q;
                                }
                              }
                            }
                            if (shipMap.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Pilih minimal 1 item dengan Qty > 0 untuk dikirim, atau ubah status menjadi PENDING.'),
                                  backgroundColor: Colors.orangeAccent,
                                ),
                              );
                              return;
                            }
                          }
                          setDialogState(() {
                            isSubmitting = true;
                          });
                          try {
                            final trProvider = Provider.of<TransactionProvider>(context, listen: false);
                            await trProvider.updateDeliveryStatus(
                              tr.invoiceNo,
                              currentDeliveryStatus,
                              currentDeliveryDate,
                              bypassStock: isDabActive,
                              shipQtyPerItemIndex: shipMap,
                            );
                            if (context.mounted) {
                              Navigator.pop(context);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(isDabActive
                                      ? '✅ Status pengiriman berhasil diperbarui (Bypass Stok DAB)!'
                                      : '✅ Status pengiriman & stok berhasil diperbarui!'),
                                  backgroundColor: Colors.teal,
                                ),
                              );
                            }
                          } catch (e) {
                            setDialogState(() {
                              isSubmitting = false;
                            });
                            if (context.mounted) {
                              String errStr = e.toString();
                              try {
                                final dyn = e as dynamic;
                                if (dyn.error != null) {
                                  errStr += " ${dyn.error}";
                                }
                                if (dyn.message != null) {
                                  errStr += " ${dyn.message}";
                                }
                              } catch (_) {}

                              if (errStr.contains("STOK_TIDAK_CUKUP")) {
                                _showInsufficientStockWarningDialog(context, errStr);
                              } else {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Gagal mengupdate status: $e'), backgroundColor: Colors.redAccent),
                                );
                              }
                            }
                          }
                        },
                  icon: isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.save_rounded, color: Colors.white, size: 18),
                  label: Text(
                    isSubmitting ? 'Memproses...' : 'Simpan',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // Update payment transfer status dialog
  // Update payment transfer status dialog (Integrated with Receivable & Cicilan)
  Future<void> _showUpdateStatusDialog(model_tr.Transaction tr) async {
    if (tr.isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invoice #${tr.invoiceNo} sedang dikunci (LOCKED) 🔒. Buka kunci terlebih dahulu untuk mengubah status pembayaran.'),
          backgroundColor: Colors.amber[900],
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final receivableProvider = Provider.of<ReceivableProvider>(context, listen: false);
    final customerProvider = Provider.of<CustomerProvider>(context, listen: false);
    final invClean = tr.invoiceNo.toString().replaceAll('#', '').trim();

    // 1. Find or sync receivable
    Receivable? rec;
    try {
      rec = receivableProvider.receivables.firstWhere(
        (r) => r.noInvoice == invClean,
      );
    } catch (_) {
      rec = null;
    }

    if (rec == null) {
      // Sync from transaction to receivables
      await FirebaseService().syncReceivableFromTransaction(tr);
      await receivableProvider.fetchReceivables();
      try {
        rec = receivableProvider.receivables.firstWhere(
          (r) => r.noInvoice == invClean,
        );
      } catch (_) {
        rec = null;
      }
    }

    // Fallback if still null
    rec ??= Receivable(
      id: invClean,
      noInvoice: invClean,
      tglKirim: tr.deliveryDate ?? tr.date,
      toko: tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName,
      kota: tr.city,
      nominal: tr.grandTotal,
      isLunas: tr.statusTransfer == 'PAID',
      paidAmount: tr.statusTransfer == 'PAID' ? tr.grandTotal : 0.0,
    );

    // 2. Find customer for deposit balance
    Customer? matchedCust;
    final q = (rec.toko.isNotEmpty ? rec.toko : tr.customerName).trim().toLowerCase();
    for (var c in customerProvider.customers) {
      if (c.aliasName.trim().toLowerCase() == q || c.customerName.trim().toLowerCase() == q) {
        matchedCust = c;
        break;
      }
    }

    // 3. Open integrated payment dialog
    if (mounted) {
      await showReceivablePaymentDialog(
        context,
        item: rec,
        customerId: matchedCust?.id,
        depositBalance: matchedCust?.depositBalance ?? 0.0,
      );
      if (mounted) {
        setState(() {});
      }
    }
  }

  void _showUpdateErpStatusDialog(model_tr.Transaction tr) {
    final String deliveryStatus = (tr.status ?? '').toUpperCase();
    final bool isSent = (deliveryStatus == 'DIKIRIM');

    if (!isSent) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 28),
              SizedBox(width: 10),
              Text('Tidak Bisa Update ERP', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Transaksi #${tr.invoiceNo} belum berstatus DIKIRIM (Status saat ini: $deliveryStatus).',
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amberAccent.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amberAccent.withOpacity(0.3)),
                ),
                child: const Text(
                  'Aturan Sistem: Barang harus berstatus DIKIRIM (fisik barang sudah keluar gudang) terlebih dahulu sebelum dapat di-input / di-update ke Laporan ERP.',
                  style: TextStyle(color: Colors.amberAccent, fontSize: 12, height: 1.4),
                ),
              ),
            ],
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
              onPressed: () => Navigator.pop(context),
              child: const Text('Mengerti', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
      return;
    }

    if (tr.status == 'DIPINDAH' || tr.items.isEmpty || tr.note.startsWith('DIPINDAH')) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.block_rounded, color: Colors.purpleAccent, size: 24),
              SizedBox(width: 8),
              Text('Status ERP Dikunci', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.purpleAccent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.purpleAccent.withOpacity(0.3)),
                ),
                child: const Text(
                  'Invoice ini berstatus DIPINDAH / digabung ke invoice lain, sehingga TIDAK DAPAT disinkronkan ke ERP.\n\nHanya Invoice Tujuan yang disinkronkan ke Laporan ERP.',
                  style: TextStyle(color: Colors.purpleAccent, fontSize: 12, height: 1.4),
                ),
              ),
            ],
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
              onPressed: () => Navigator.pop(context),
              child: const Text('Mengerti', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
      return;
    }

    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final trClean = tr.invoiceNo.toString().replaceAll('#', '').trim().toUpperCase();
    final bool isLaInvoice = tr.isLampiran ||
        trClean.startsWith('LA') ||
        _firebaseService.getResolvedSourceInvoices(tr).isNotEmpty;

    // Check if this is a child invoice linked to an LA
    if (!isLaInvoice) {
      String linkedLaNo = tr.lampiranInvoiceNo.replaceAll('#', '').trim();
      model_tr.Transaction? parentLaTr;
      if (linkedLaNo.isNotEmpty) {
        parentLaTr = trProvider.transactions.where((t) =>
            t.invoiceNo.toString().replaceAll('#', '').trim().toUpperCase() == linkedLaNo.toUpperCase()).firstOrNull;
      }
      if (parentLaTr == null) {
        // Reverse check across transactions
        parentLaTr = trProvider.transactions.where((t) {
          final isTLa = t.isLampiran || t.invoiceNo.toString().toUpperCase().replaceAll('#', '').startsWith('LA');
          if (!isTLa) return false;
          final sources = _firebaseService.getResolvedSourceInvoices(t).map((s) => s.toUpperCase()).toSet();
          return sources.contains(trClean);
        }).firstOrNull;
        if (parentLaTr != null) {
          linkedLaNo = parentLaTr.invoiceNo.toString().replaceAll('#', '').trim();
        }
      }

      if (parentLaTr != null) {
        final parentCleanNo = parentLaTr.invoiceNo.toString().replaceAll('#', '').trim();
        if (parentLaTr.erpSyncDate != null) {
          // Case 1: Parent LA is already synced to ERP -> Child is locked to prevent stock discrepancy!
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.lock_rounded, color: Colors.amberAccent, size: 24),
                  SizedBox(width: 8),
                  Text('Faktur Anak Terkunci', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.amber.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amberAccent.withOpacity(0.3)),
                    ),
                    child: Text(
                      'Faktur ini tergabung dalam Faktur Lampiran #$parentCleanNo yang sudah sinkron ke ERP (${DateFormat('dd-MM-yyyy').format(parentLaTr!.erpSyncDate!)}).\n\nStatus ERP faktur anak dikunci agar data Stok Opname dan Laporan ERP tetap konsisten.\n\nJika ingin mengubah tanggal atau membatalkan ERP, silakan lakukan langsung melalui faktur induk #$parentCleanNo.',
                      style: const TextStyle(color: Color(0xFFFDE68A), fontSize: 12.5, height: 1.45),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Tutup', style: TextStyle(color: Colors.white70)),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16, color: Colors.white),
                  label: Text('Buka Status ERP #$parentCleanNo', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showUpdateErpStatusDialog(parentLaTr!);
                  },
                ),
              ],
            ),
          );
          return;
        } else {
          // Case 2: Parent LA is NOT yet in ERP -> Recommend syncing via parent LA
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: Color(0xFF38BDF8), size: 24),
                  SizedBox(width: 8),
                  Text('Faktur Bagian dari Lampiran', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                    ),
                    child: Text(
                      'Faktur ini tergabung dalam Faktur Lampiran #$parentCleanNo yang saat ini BELUM masuk ke ERP.\n\nSangat disarankan untuk memperbarui status ERP langsung melalui Faktur Lampiran #$parentCleanNo agar seluruh faktur sample otomatis tersinkronisasi bersamaan.',
                      style: const TextStyle(color: Color(0xFFBAE6FD), fontSize: 12.5, height: 1.45),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Batal', style: TextStyle(color: Colors.white70)),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
                  icon: const Icon(Icons.hub_rounded, size: 16, color: Colors.white),
                  label: Text('Buka Update ERP #$parentCleanNo', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showUpdateErpStatusDialog(parentLaTr!);
                  },
                ),
              ],
            ),
          );
          return;
        }
      }
    }

    final List<String> childSourceIds = isLaInvoice ? _firebaseService.getResolvedSourceInvoices(tr) : [];
    final bool initialHasSync = tr.erpSyncDate != null;
    final DateTime? initialSyncDate = tr.erpSyncDate;
    bool hasSync = tr.erpSyncDate != null;
    DateTime? currentSyncDate = tr.erpSyncDate ?? DateTime.now();
    bool isSubmitting = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final bool hasChanges = () {
              if (hasSync != initialHasSync) return true;
              if (hasSync) {
                if (initialSyncDate == null) return true;
                return currentSyncDate?.year != initialSyncDate.year ||
                    currentSyncDate?.month != initialSyncDate.month ||
                    currentSyncDate?.day != initialSyncDate.day ||
                    currentSyncDate?.hour != initialSyncDate.hour ||
                    currentSyncDate?.minute != initialSyncDate.minute;
              }
              return false;
            }();

            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              title: Text('Update Status ERP #${tr.invoiceNo}', style: const TextStyle(color: Colors.white)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isLaInvoice && childSourceIds.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0284C7).withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.hub_rounded, color: Color(0xFF38BDF8), size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Faktur Lampiran ini menggabungkan ${childSourceIds.length} faktur sample (#${childSourceIds.take(3).join(', ')}${childSourceIds.length > 3 ? '...' : ''}). Menyimpan tanggal ERP di sini akan otomatis menyinkronkan seluruh faktur anak tersebut.',
                              style: const TextStyle(color: Color(0xFFBAE6FD), fontSize: 11.5, height: 1.35),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (isSubmitting) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.4)),
                      ),
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: Color(0xFF38BDF8)),
                          SizedBox(height: 16),
                          Text(
                            'Memproses Update Status ERP...',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'Mohon tunggu sebentar, sedang menyinkronkan data dengan server',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    DropdownButtonFormField<bool>(
                      value: hasSync,
                      dropdownColor: const Color(0xFF1E293B),
                      style: const TextStyle(color: Colors.white),
                      decoration: _buildInputDecoration(hint: 'Status Sync ERP'),
                      items: const [
                        DropdownMenuItem(value: false, child: Text('BELUM ERP (Kosong)')),
                        DropdownMenuItem(value: true, child: Text('SUDAH ERP (Masuk ERP)')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            hasSync = val;
                          });
                        }
                      },
                    ),
                    if (hasSync) ...[
                      const SizedBox(height: 16),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Tanggal Masuk ERP:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                        subtitle: Text(
                          DateFormat('dd MMMM yyyy HH:mm').format(currentSyncDate!),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        trailing: const Icon(Icons.calendar_today_rounded, color: Color(0xFF38BDF8)),
                        onTap: () async {
                          final pickedDate = await showDatePicker(
                            context: context,
                            initialDate: currentSyncDate ?? DateTime.now(),
                            firstDate: DateTime(2025),
                            lastDate: DateTime(2030),
                          );
                          if (pickedDate != null) {
                            if (context.mounted) {
                              final pickedTime = await showTimePicker(
                                context: context,
                                initialTime: TimeOfDay.fromDateTime(currentSyncDate!),
                              );
                              if (pickedTime != null) {
                                setDialogState(() {
                                  currentSyncDate = DateTime(
                                    pickedDate.year,
                                    pickedDate.month,
                                    pickedDate.day,
                                    pickedTime.hour,
                                    pickedTime.minute,
                                  );
                                });
                              }
                            }
                          }
                        },
                      ),
                      if (!hasChanges && initialHasSync) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withOpacity(0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF10B981).withOpacity(0.3)),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 16),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Status ERP sudah aktif & tersimpan. Ubah status atau tanggal jika ingin memperbarui.',
                                  style: TextStyle(color: Color(0xFF10B981), fontSize: 11, fontWeight: FontWeight.w500),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                ],
              ),
              actions: [
                if (!isSubmitting)
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Batal', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 13)),
                  ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: (isSubmitting || !hasChanges) ? Colors.grey[800] : const Color(0xFF0284C7),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                  onPressed: (isSubmitting || !hasChanges)
                      ? null
                      : () async {
                          setDialogState(() {
                            isSubmitting = true;
                          });
                          try {
                            final trProvider = Provider.of<TransactionProvider>(context, listen: false);
                            final dateVal = hasSync ? currentSyncDate : null;
                            
                            await trProvider.updateErpStatus(tr.invoiceNo, dateVal);
                            if (context.mounted) {
                              Navigator.pop(context);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    isLaInvoice && childSourceIds.isNotEmpty
                                        ? '✅ Status ERP #${tr.invoiceNo} & ${childSourceIds.length} faktur anak berhasil disinkronkan!'
                                        : '✅ Status ERP berhasil diperbarui!',
                                  ),
                                  backgroundColor: Colors.teal,
                                ),
                              );
                            }
                          } catch (e) {
                            setDialogState(() {
                              isSubmitting = false;
                            });
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Gagal mengupdate status ERP: $e'), backgroundColor: Colors.redAccent),
                              );
                            }
                          }
                        },
                  icon: isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Icon(
                          Icons.save_rounded,
                          color: (isSubmitting || !hasChanges) ? Colors.white38 : Colors.white,
                          size: 18,
                        ),
                  label: Text(
                    isSubmitting ? 'Memproses...' : 'Simpan',
                    style: TextStyle(
                      color: (isSubmitting || !hasChanges) ? Colors.white38 : Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // Unified Update Status Dialog (Consolidating Barang, Bayar, and ERP)
  void _showUnifiedUpdateStatusDialog(model_tr.Transaction tr) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.amberAccent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.published_with_changes_rounded, color: Colors.amberAccent, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Update Status Invoice #${tr.invoiceNo}',
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName,
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.greenAccent.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.local_shipping_outlined, color: Colors.greenAccent, size: 20),
                  ),
                  title: const Text('Update Status Barang', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                  subtitle: Text('Status saat ini: ${tr.status}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                  trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showUpdateDeliveryStatusDialog(tr);
                  },
                ),
                const Divider(color: Color(0xFF334155), height: 1),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.tealAccent.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.payment_rounded, color: Colors.tealAccent, size: 20),
                  ),
                  title: const Text('Update Status Bayar', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                  subtitle: Text('Status transfer: ${tr.statusTransfer}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                  trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showUpdateStatusDialog(tr);
                  },
                ),
                const Divider(color: Color(0xFF334155), height: 1),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.amberAccent.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.inventory_rounded, color: Colors.amberAccent, size: 20),
                  ),
                  title: const Text('Update Status ERP', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                  subtitle: Text(
                    tr.erpSyncDate != null ? 'Synced ERP (${DateFormat("dd-MM-yyyy").format(tr.erpSyncDate!)})' : 'Belum Sync ERP',
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showUpdateErpStatusDialog(tr);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
          ],
        );
      },
    );
  }

  // Move or merge items from source invoice to target invoice
  void _showMoveInvoiceItemsDialog(model_tr.Transaction sourceTr) {
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final allTxs = trProvider.transactions;
    final otherTxs = allTxs.where((t) => t.invoiceNo.toString() != sourceTr.invoiceNo.toString()).toList();

    if (otherTxs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak ada invoice lain sebagai tujuan pemindahan.'), backgroundColor: Colors.orangeAccent),
      );
      return;
    }

    final Set<int> selectedIndices = {};
    final Map<int, TextEditingController> qtyControllers = {};
    final Map<int, TextEditingController> discControllers = {};

    for (int i = 0; i < sourceTr.items.length; i++) {
      final item = sourceTr.items[i];
      qtyControllers[i] = TextEditingController(text: item.qty.toString());
      discControllers[i] = TextEditingController(text: item.discountPercent.toStringAsFixed(1));
    }

    model_tr.Transaction? selectedTargetTr = otherTxs.first;
    String targetSearchQuery = '';
    bool isSaving = false;
    bool deductStockOnMoveToShipped = false;
    final bool isDabActive = Provider.of<TransactionProvider>(context, listen: false).isDabModeActive;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final filteredTargets = otherTxs.where((t) {
              if (targetSearchQuery.trim().isEmpty) return true;
              final q = targetSearchQuery.toLowerCase();
              final invNo = '#${t.invoiceNo}'.toLowerCase();
              final cust = t.customerName.toLowerCase();
              final alias = t.aliasName.toLowerCase();
              return invNo.contains(q) || cust.contains(q) || alias.contains(q);
            }).toList();

            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.cyanAccent.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.swap_horiz_rounded, color: Colors.cyanAccent, size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pindah / Gabung Item Invoice #${sourceTr.invoiceNo}',
                          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          'Asal Toko: ${sourceTr.aliasName.isNotEmpty ? sourceTr.aliasName : sourceTr.customerName}',
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 650,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Notice Banner
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.cyanAccent.withOpacity(0.3)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.info_outline_rounded, color: Colors.cyanAccent, size: 18),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Fitur ini memindahkan rincian produk (Qty & Custom Diskon) ke Invoice Tujuan tanpa mempengaruhi stok gudang.',
                                style: TextStyle(color: Colors.cyanAccent, fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Section 1: Item Selection
                      const Text(
                        '1. Pilih Produk & Atur Qty / Diskon Yang Dipindah:',
                        style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),

                      Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Column(
                          children: List.generate(sourceTr.items.length, (index) {
                            final item = sourceTr.items[index];
                            final isChecked = selectedIndices.contains(index);

                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                border: index < sourceTr.items.length - 1
                                    ? const Border(bottom: BorderSide(color: Color(0xFF334155)))
                                    : null,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Checkbox(
                                        value: isChecked,
                                        activeColor: Colors.cyanAccent,
                                        checkColor: Colors.black,
                                        onChanged: (val) {
                                          setDialogState(() {
                                            if (val == true) {
                                              selectedIndices.add(index);
                                            } else {
                                              selectedIndices.remove(index);
                                            }
                                          });
                                        },
                                      ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.productName,
                                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                            ),
                                            Text(
                                              'Harga Satuan: ${_rupiahFormatter.format(item.price)} | Qty Invoice Asal: ${item.qty} Pcs',
                                              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),

                                  // Inputs if item is checked
                                  if (isChecked) ...[
                                    const SizedBox(height: 8),
                                    Padding(
                                      padding: const EdgeInsets.only(left: 40.0),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              controller: qtyControllers[index],
                                              keyboardType: TextInputType.number,
                                              style: const TextStyle(color: Colors.white, fontSize: 12),
                                              decoration: InputDecoration(
                                                labelText: 'Qty Dipindah (Pcs)',
                                                labelStyle: const TextStyle(color: Colors.cyanAccent, fontSize: 11),
                                                isDense: true,
                                                filled: true,
                                                fillColor: const Color(0xFF1E293B),
                                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: TextField(
                                              controller: discControllers[index],
                                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                              style: const TextStyle(color: Colors.white, fontSize: 12),
                                              decoration: InputDecoration(
                                                labelText: 'Custom Diskon (%)',
                                                labelStyle: const TextStyle(color: Colors.amberAccent, fontSize: 11),
                                                isDense: true,
                                                filled: true,
                                                fillColor: const Color(0xFF1E293B),
                                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          }),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Section 2: Target Invoice Selection
                      const Text(
                        '2. Pilih No Invoice Tujuan (Target Merge):',
                        style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),

                      // Target Search Field
                      TextField(
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        decoration: InputDecoration(
                          hintText: 'Cari No Invoice Tujuan / Nama Toko / Alias...',
                          hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 18),
                          isDense: true,
                          filled: true,
                          fillColor: const Color(0xFF0F172A),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onChanged: (val) {
                          setDialogState(() {
                            targetSearchQuery = val;
                            final matches = otherTxs.where((t) {
                              if (val.trim().isEmpty) return true;
                              final q = val.toLowerCase();
                              final invNo = '#${t.invoiceNo}'.toLowerCase();
                              final cust = t.customerName.toLowerCase();
                              final alias = t.aliasName.toLowerCase();
                              return invNo.contains(q) || cust.contains(q) || alias.contains(q);
                            }).toList();
                            if (matches.isNotEmpty) {
                              selectedTargetTr = matches.first;
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 8),

                      // Target Invoice Dropdown
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF38BDF8)),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<model_tr.Transaction>(
                            value: (selectedTargetTr != null && filteredTargets.contains(selectedTargetTr))
                                ? selectedTargetTr
                                : (filteredTargets.isNotEmpty ? filteredTargets.first : null),
                            dropdownColor: const Color(0xFF1E293B),
                            isExpanded: true,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            items: filteredTargets.map((tr) {
                              final alias = tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName;
                              return DropdownMenuItem<model_tr.Transaction>(
                                value: tr,
                                child: Text(
                                  '#${tr.invoiceNo} - $alias (${tr.city}) - Total: ${_rupiahFormatter.format(tr.grandTotal)}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                                ),
                              );
                            }).toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setDialogState(() {
                                    selectedTargetTr = val;
                                  });
                                }
                              },
                            ),
                          ),
                        ),
                        if ((sourceTr.status == 'PENDING' || sourceTr.status == 'PARSIAL') &&
                            filteredTargets.isNotEmpty &&
                            (((selectedTargetTr != null && filteredTargets.contains(selectedTargetTr))
                                        ? selectedTargetTr!
                                        : filteredTargets.first)
                                    .status ==
                                'DIKIRIM' ||
                                ((selectedTargetTr != null && filteredTargets.contains(selectedTargetTr))
                                        ? selectedTargetTr!
                                        : filteredTargets.first)
                                    .status ==
                                'PARSIAL')) ...[
                          const SizedBox(height: 10),
                          Container(
                            decoration: BoxDecoration(
                              color: Colors.amber.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amberAccent.withOpacity(0.45)),
                            ),
                            child: CheckboxListTile(
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              activeColor: Colors.amberAccent,
                              checkColor: Colors.black,
                              value: deductStockOnMoveToShipped,
                              onChanged: (val) {
                                setDialogState(() {
                                  deductStockOnMoveToShipped = val ?? false;
                                });
                              },
                              title: const Text(
                                'Item pindahan langsung dikirim & potong stok?',
                                style: TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                deductStockOnMoveToShipped
                                    ? (isDabActive
                                        ? 'Item langsung ditandai Terkirim di invoice tujuan (Mode DAB: stok tidak dipotong).'
                                        : 'Item langsung ditandai Terkirim di invoice tujuan & memotong stok fisik gudang sekarang.')
                                    : 'Default Aman: Item masuk sebagai Belum Dikirim (status tujuan menjadi PARSIAL) & tidak memotong stok sebelum dikirim.',
                                style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10.5),
                              ),
                            ),
                          ),
                        ],
                      ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
                ),
                ElevatedButton.icon(
                  icon: isSaving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                      : const Icon(Icons.swap_horiz_rounded, size: 18, color: Colors.black),
                  label: Text(
                    isSaving ? 'Memindahkan...' : 'Pindahkan Item Sekarang',
                    style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.cyanAccent,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (selectedIndices.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Silakan pilih minimal 1 item untuk dipindahkan.'), backgroundColor: Colors.orangeAccent),
                            );
                            return;
                          }

                          final target = (selectedTargetTr != null && filteredTargets.contains(selectedTargetTr))
                              ? selectedTargetTr
                              : (filteredTargets.isNotEmpty ? filteredTargets.first : null);
                          if (target == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Silakan pilih Invoice Tujuan terlebih dahulu.'), backgroundColor: Colors.orangeAccent),
                            );
                            return;
                          }

                          setDialogState(() => isSaving = true);

                          try {
                            final List<model_tr.TransactionItem> newSourceItems = List.from(sourceTr.items);
                            final List<model_tr.TransactionItem> newTargetItems = List.from(target.items);
                            final List<model_tr.TransactionItem> movedItemsHistory = List.from(sourceTr.movedItems); // Preserve previous moved items
                            final List<model_tr.TransactionItem> newlyShippedItems = [];
                            final bool targetShippedMode = (sourceTr.status == 'PENDING' || sourceTr.status == 'PARSIAL') &&
                                (target.status == 'DIKIRIM' || target.status == 'PARSIAL') &&
                                deductStockOnMoveToShipped;

                            // Process moving selected items
                            final List<int> sortedIndices = selectedIndices.toList()..sort((a, b) => b.compareTo(a));

                            for (int idx in sortedIndices) {
                              final origItem = sourceTr.items[idx];
                              final double moveQty = double.tryParse(qtyControllers[idx]?.text ?? '') ?? origItem.qty;
                              final double customDisc = double.tryParse(discControllers[idx]?.text ?? '') ?? origItem.discountPercent;

                              if (moveQty <= 0) continue;

                              final double validMoveQty = moveQty > origItem.qty ? origItem.qty : moveQty;
                              final double remainingQty = origItem.qty - validMoveQty;
                              final double origDelivered = (sourceTr.status == 'DIKIRIM' && origItem.deliveredQty <= 0)
                                  ? origItem.qty
                                  : origItem.deliveredQty;
                              final double sourceRemainingDelivered = origDelivered.clamp(0.0, remainingQty);
                              final double movedDelivered = (origDelivered - sourceRemainingDelivered).clamp(0.0, validMoveQty);

                              double effectiveTargetDelivered = movedDelivered;
                              if (targetShippedMode && effectiveTargetDelivered + 0.001 < validMoveQty) {
                                final double deltaToShip = validMoveQty - effectiveTargetDelivered;
                                effectiveTargetDelivered = validMoveQty;
                                newlyShippedItems.add(
                                  origItem.copyWith(
                                    qty: deltaToShip,
                                    deliveredQty: deltaToShip,
                                    subtotal: deltaToShip * origItem.price * (1 - customDisc / 100),
                                    discountPercent: customDisc,
                                  ),
                                );
                              }

                              // Save moved item to history
                              final double movedSubtotal = validMoveQty * origItem.price * (1 - origItem.discountPercent / 100);
                              movedItemsHistory.add(
                                model_tr.TransactionItem(
                                  productId: origItem.productId,
                                  productName: origItem.productName,
                                  price: origItem.price,
                                  qty: validMoveQty,
                                  discountPercent: origItem.discountPercent,
                                  subtotal: movedSubtotal,
                                  sizeGrams: origItem.sizeGrams,
                                  isBonus: origItem.isBonus,
                                  deliveredQty: movedDelivered,
                                ),
                              );

                              if (remainingQty > 0) {
                                final double newSubtotal = remainingQty * origItem.price * (1 - origItem.discountPercent / 100);
                                newSourceItems[idx] = model_tr.TransactionItem(
                                  productId: origItem.productId,
                                  productName: origItem.productName,
                                  price: origItem.price,
                                  qty: remainingQty,
                                  discountPercent: origItem.discountPercent,
                                  subtotal: newSubtotal,
                                  sizeGrams: origItem.sizeGrams,
                                  isBonus: origItem.isBonus,
                                  deliveredQty: sourceRemainingDelivered,
                                );
                              } else {
                                newSourceItems.removeAt(idx);
                              }

                              // Add item to target invoice with custom Qty & Custom Discount
                              // Merge with existing item if same productId already exists in target
                              final existingIdx = newTargetItems.indexWhere(
                                (ti) => ti.productId == origItem.productId && ti.isBonus == origItem.isBonus,
                              );
                              if (existingIdx >= 0) {
                                // Merge: combine qty, recalculate weighted average discount & subtotal
                                final existing = newTargetItems[existingIdx];
                                final double existingDelivered = (target.status == 'DIKIRIM' && existing.deliveredQty <= 0)
                                    ? existing.qty
                                    : existing.deliveredQty;
                                final double mergedQty = existing.qty + validMoveQty;
                                // Weighted average discount: (existQty * existDisc + moveQty * moveDisc) / totalQty
                                final double weightedDisc = (existing.qty * existing.discountPercent + validMoveQty * customDisc) / mergedQty;
                                final double mergedSubtotal = mergedQty * origItem.price * (1 - weightedDisc / 100);
                                newTargetItems[existingIdx] = model_tr.TransactionItem(
                                  productId: origItem.productId,
                                  productName: origItem.productName,
                                  price: origItem.price,
                                  qty: mergedQty,
                                  discountPercent: double.parse(weightedDisc.toStringAsFixed(2)),
                                  subtotal: mergedSubtotal,
                                  sizeGrams: origItem.sizeGrams,
                                  isBonus: origItem.isBonus,
                                  deliveredQty: existingDelivered + effectiveTargetDelivered,
                                );
                              } else {
                                final double targetItemSubtotal = validMoveQty * origItem.price * (1 - customDisc / 100);
                                newTargetItems.add(
                                  model_tr.TransactionItem(
                                    productId: origItem.productId,
                                    productName: origItem.productName,
                                    price: origItem.price,
                                    qty: validMoveQty,
                                    discountPercent: customDisc,
                                    subtotal: targetItemSubtotal,
                                    sizeGrams: origItem.sizeGrams,
                                    isBonus: origItem.isBonus,
                                    deliveredQty: effectiveTargetDelivered,
                                  ),
                                );
                              }
                            }

                            // Recalculate Grand Totals
                            final double newSourceTotal = newSourceItems.fold(0.0, (sum, i) => sum + i.subtotal);
                            final double newTargetTotal = newTargetItems.fold(0.0, (sum, i) => sum + i.subtotal);

                            final bool allItemsMoved = newSourceItems.isEmpty;
                            String newSourceStatus;
                            if (allItemsMoved) {
                              newSourceStatus = 'DIPINDAH';
                            } else if (sourceTr.status == 'PARSIAL' || sourceTr.status == 'DIKIRIM') {
                              final allSrcDone = newSourceItems.every((i) {
                                final d = (sourceTr.status == 'DIKIRIM' && i.deliveredQty <= 0) ? i.qty : i.deliveredQty;
                                return d + 0.001 >= i.qty;
                              });
                              final anySrcDone = newSourceItems.any((i) {
                                final d = (sourceTr.status == 'DIKIRIM' && i.deliveredQty <= 0) ? i.qty : i.deliveredQty;
                                return d > 0.001;
                              });
                              newSourceStatus = allSrcDone ? 'DIKIRIM' : (anySrcDone ? 'PARSIAL' : 'PENDING');
                            } else {
                              newSourceStatus = sourceTr.status;
                            }

                            final bool allTargetDone = newTargetItems.isNotEmpty &&
                                newTargetItems.every((i) {
                                  final d = (target.status == 'DIKIRIM' && i.deliveredQty <= 0) ? i.qty : i.deliveredQty;
                                  return d + 0.001 >= i.qty;
                                });
                            final bool anyTargetDone = newTargetItems.any((i) {
                              final d = (target.status == 'DIKIRIM' && i.deliveredQty <= 0) ? i.qty : i.deliveredQty;
                              return d > 0.001;
                            });
                            final String newTargetStatus = allTargetDone
                                ? (anyTargetDone ? 'DIKIRIM' : 'PENDING')
                                : (anyTargetDone ? 'PARSIAL' : 'PENDING');

                            final List<model_tr.DeliveryBatch> newTargetBatches = List.from(target.deliveryBatches);
                            if (newlyShippedItems.isNotEmpty) {
                              newTargetBatches.add(
                                model_tr.DeliveryBatch(
                                  batchNumber: newTargetBatches.length + 1,
                                  deliveryDate: DateTime.now(),
                                  items: newlyShippedItems
                                      .map((si) => model_tr.DeliveryBatchItem(
                                            productId: si.productId,
                                            productName: si.productName,
                                            qty: si.qty,
                                            subtotal: si.subtotal,
                                            isBonus: si.isBonus,
                                          ))
                                      .toList(),
                                ),
                              );
                            }

                            final String newSourceNote = allItemsMoved
                                ? 'DIPINDAH KE INVOICE #${target.invoiceNo}'
                                : (sourceTr.note.contains('Sebagian item dipindah')
                                    ? sourceTr.note
                                    : '${sourceTr.note} (Sebagian item dipindah ke Invoice #${target.invoiceNo})').trim();
                            final DateTime? newSourceErpSyncDate = allItemsMoved ? null : sourceTr.erpSyncDate;

                            final updatedSourceTr = model_tr.Transaction(
                              invoiceNo: sourceTr.invoiceNo,
                              customerId: sourceTr.customerId,
                              customerName: sourceTr.customerName,
                              aliasName: sourceTr.aliasName,
                              date: sourceTr.date,
                              deliveryDate: sourceTr.deliveryDate,
                              city: sourceTr.city,
                              province: sourceTr.province,
                              country: sourceTr.country,
                              items: newSourceItems,
                              grandTotal: newSourceTotal,
                              note: newSourceNote,
                              status: newSourceStatus,
                              statusTransfer: (allItemsMoved || newSourceTotal <= 0) ? 'PAID' : sourceTr.statusTransfer,
                              transferDate: (allItemsMoved || newSourceTotal <= 0) ? (sourceTr.transferDate ?? DateTime.now()) : sourceTr.transferDate,
                              erpSyncDate: newSourceErpSyncDate,
                              createdBy: sourceTr.createdBy,
                              createdAt: sourceTr.createdAt,
                              movedItems: movedItemsHistory,
                              movedToInvoice: target.invoiceNo.toString(),
                              deliveryBatches: sourceTr.deliveryBatches,
                            );

                            final updatedTargetTr = model_tr.Transaction(
                              invoiceNo: target.invoiceNo,
                              customerId: target.customerId,
                              customerName: target.customerName,
                              aliasName: target.aliasName,
                              date: target.date,
                              deliveryDate: target.deliveryDate ?? (newlyShippedItems.isNotEmpty ? DateTime.now() : null),
                              city: target.city,
                              province: target.province,
                              country: target.country,
                              items: newTargetItems,
                              grandTotal: newTargetTotal,
                              note: target.note,
                              status: newTargetStatus,
                              statusTransfer: target.statusTransfer,
                              transferDate: target.transferDate,
                              erpSyncDate: target.erpSyncDate,
                              createdBy: target.createdBy,
                              createdAt: target.createdAt,
                              movedItems: target.movedItems,
                              movedToInvoice: target.movedToInvoice,
                              deliveryBatches: newTargetBatches,
                            );

                            final FirebaseService dbService = FirebaseService();
                            await dbService.moveInvoiceItems(
                              sourceTr: updatedSourceTr,
                              targetTr: updatedTargetTr,
                              newlyShippedItems: isDabActive ? const [] : newlyShippedItems,
                            );

                            if (mounted) {
                              Navigator.pop(ctx);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('🎉 Berhasil memindahkan item dari Invoice #${sourceTr.invoiceNo} ke Invoice #${target.invoiceNo}!'),
                                  backgroundColor: Colors.green,
                                ),
                              );
                            }
                          } catch (e) {
                            setDialogState(() => isSaving = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Gagal memindahkan item: $e'), backgroundColor: Colors.redAccent),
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
    );
  }

  // ============================================================
  // SKIM MUATAN KENDARAAN (Vehicle Loading Summary Dialog)
  // ============================================================
  void _showVehicleLoadingDialog(List<model_tr.Transaction> selectedList) {
    if (selectedList.isEmpty) return;

    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final summary = VehicleLoadingService.calculateLoadingSummary(
      transactions: selectedList,
      products: productProvider.products,
    );
    final screenW = MediaQuery.of(context).size.width;
    final screenH = MediaQuery.of(context).size.height;
    final isMobile = screenW < 700;

    showDialog(
      context: context,
      builder: (context) {
        int tabIndex = 0; // 0 = Rekap Kode Induk, 1 = Per Invoice/Drop Point
        bool showOnlyDeficit = false;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              insetPadding: EdgeInsets.symmetric(
                horizontal: isMobile ? 8 : 24,
                vertical: isMobile ? 12 : 20,
              ),
              contentPadding: EdgeInsets.fromLTRB(
                isMobile ? 10 : 18,
                isMobile ? 10 : 16,
                isMobile ? 10 : 18,
                isMobile ? 10 : 14,
              ),
              title: Padding(
                padding: EdgeInsets.only(bottom: isMobile ? 2 : 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: EdgeInsets.all(isMobile ? 6 : 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.local_shipping_rounded,
                            color: const Color(0xFF10B981),
                            size: isMobile ? 18 : 22,
                          ),
                        ),
                        SizedBox(width: isMobile ? 8 : 12),
                        Text(
                          'Skim Muatan Kendaraan',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: isMobile ? 15 : 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        color: const Color(0xFF64748B),
                        size: isMobile ? 20 : 24,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              content: SizedBox(
                width: isMobile ? double.maxFinite : (screenW * 0.92).clamp(960.0, 1200.0),
                height: isMobile ? (screenH * 0.93) : (screenH * 0.92).clamp(720.0, 920.0),
                child: Column(
                  children: [
                    // ── 4 Metric Cards (Clean, Compact & Responsive) ──
                    if (isMobile) ...[
                      // Mobile: 2 Rows of 2 Cards
                      Row(
                        children: [
                          Expanded(
                            child: _buildLoadingMetricCard(
                              '📦',
                              'Total Karton',
                              summary.grandTotalKartonStr,
                              const Color(0xFF10B981),
                              isMobile: true,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _buildLoadingMetricCard(
                              '🔢',
                              'Total Qty',
                              '${NumberFormat('#,##0', 'id_ID').format(summary.grandTotalQty)} Pcs',
                              const Color(0xFF38BDF8),
                              isMobile: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Expanded(
                            child: _buildLoadingMetricCard(
                              '⚖️',
                              'Total Berat',
                              '${summary.grandTotalWeightKg.toStringAsFixed(1)} Kg',
                              const Color(0xFFFBBF24),
                              isMobile: true,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _buildLoadingMetricCard(
                              '🏷️',
                              'SKU Induk',
                              '${summary.items.length} Macam',
                              const Color(0xFFA78BFA),
                              isMobile: true,
                            ),
                          ),
                        ],
                      ),
                      if (summary.totalDeficitSkuCount > 0) ...[
                        const SizedBox(height: 5),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444).withOpacity(0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.5)),
                          ),
                          child: Row(
                            children: [
                              const Text('🚨', style: TextStyle(fontSize: 15)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Perhatian: ${summary.totalDeficitSkuCount} SKU kurang stok! Butuh order pabrik: ${summary.totalDeficitKartonStr}.',
                                  style: const TextStyle(color: Color(0xFFEF4444), fontSize: 10.5, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ] else ...[
                      // Website / Desktop: 1 Horizontal Row of 5 Cards
                      Row(
                        children: [
                          Expanded(
                            child: _buildLoadingMetricCard(
                              '📦',
                              'Total Karton',
                              summary.grandTotalKartonStr,
                              const Color(0xFF10B981),
                              isMobile: false,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildLoadingMetricCard(
                              '🔢',
                              'Total Qty',
                              '${NumberFormat('#,##0', 'id_ID').format(summary.grandTotalQty)} Pcs',
                              const Color(0xFF38BDF8),
                              isMobile: false,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildLoadingMetricCard(
                              '⚖️',
                              'Total Berat',
                              '${summary.grandTotalWeightKg.toStringAsFixed(1)} Kg',
                              const Color(0xFFFBBF24),
                              isMobile: false,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildLoadingMetricCard(
                              '🏷️',
                              'SKU Induk',
                              '${summary.items.length} Macam',
                              const Color(0xFFA78BFA),
                              isMobile: false,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildLoadingMetricCard(
                              summary.totalDeficitSkuCount > 0 ? '🚨' : '✅',
                              summary.totalDeficitSkuCount > 0 ? 'Butuh Restock' : 'Stok Gudang',
                              summary.totalDeficitSkuCount > 0
                                  ? '${summary.totalDeficitKartonStr} (${summary.totalDeficitSkuCount} SKU)'
                                  : 'Aman Cukup',
                              summary.totalDeficitSkuCount > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                              isMobile: false,
                            ),
                          ),
                        ],
                      ),
                    ],
                    SizedBox(height: isMobile ? 6 : 8),

                    // ── Tab Bar ──
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setDialogState(() => tabIndex = 0),
                              child: Container(
                                padding: EdgeInsets.symmetric(vertical: isMobile ? 6 : 7),
                                decoration: BoxDecoration(
                                  color: tabIndex == 0 ? const Color(0xFF10B981).withOpacity(0.2) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  border: tabIndex == 0 ? Border.all(color: const Color(0xFF10B981), width: 1) : null,
                                ),
                                child: Center(
                                  child: Text(
                                    '📦 Rekap Kode Induk',
                                    style: TextStyle(
                                      color: tabIndex == 0 ? const Color(0xFF10B981) : const Color(0xFF94A3B8),
                                      fontWeight: FontWeight.bold,
                                      fontSize: isMobile ? 11 : 12,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setDialogState(() => tabIndex = 1),
                              child: Container(
                                padding: EdgeInsets.symmetric(vertical: isMobile ? 6 : 7),
                                decoration: BoxDecoration(
                                  color: tabIndex == 1 ? const Color(0xFF38BDF8).withOpacity(0.2) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  border: tabIndex == 1 ? Border.all(color: const Color(0xFF38BDF8), width: 1) : null,
                                ),
                                child: Center(
                                  child: Text(
                                    '🏪 Per Faktur / Drop Point',
                                    style: TextStyle(
                                      color: tabIndex == 1 ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                      fontWeight: FontWeight.bold,
                                      fontSize: isMobile ? 11 : 12,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: isMobile ? 6 : 8),

                    // ── Tab Content ──
                    Expanded(
                      child: tabIndex == 0
                          ? _buildLoadingKodeIndukTab(
                              summary,
                              isMobile,
                              showOnlyDeficit: showOnlyDeficit,
                              onToggleDeficitFilter: (val) => setDialogState(() => showOnlyDeficit = val),
                            )
                          : _buildLoadingDropPointTab(summary, isMobile),
                    ),

                    SizedBox(height: isMobile ? 6 : 8),

                    // ── Action Buttons ──
                    if (isMobile) ...[
                      // Mobile: 1 Row with 3 Compact Buttons
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () {
                                final text = VehicleLoadingService.generateWhatsAppText(summary);
                                Clipboard.setData(ClipboardData(text: text));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('📋 Rekap Muatan disalin ke clipboard!'),
                                    backgroundColor: Color(0xFF10B981),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 13, color: Colors.black),
                              label: const Text(
                                'WA Sopir',
                                style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 10),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF10B981),
                                padding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () {
                                final text = VehicleLoadingService.generateRestockFactoryOrderWhatsAppText(summary);
                                Clipboard.setData(ClipboardData(text: text));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('🏭 Format Order Pabrik berhasil disalin!'),
                                    backgroundColor: Color(0xFFD97706),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.factory_rounded, size: 13, color: Colors.white),
                              label: const Text(
                                'Order Pabrik',
                                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 10),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFD97706),
                                padding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () async {
                                try {
                                  await VehicleLoadingService.printLoadingSheetPdf(summary);
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Gagal cetak PDF: $e'), backgroundColor: Colors.red),
                                    );
                                  }
                                }
                              },
                              icon: const Icon(Icons.print_rounded, size: 13, color: Colors.black),
                              label: const Text(
                                'Surat Muat',
                                style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 10),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF38BDF8),
                                padding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      // Desktop: Center-aligned 3 Buttons
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ElevatedButton.icon(
                            onPressed: () {
                              final text = VehicleLoadingService.generateWhatsAppText(summary);
                              Clipboard.setData(ClipboardData(text: text));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('📋 Rekap Muatan berhasil disalin ke clipboard! Paste di WhatsApp grup sopir/checker.'),
                                  backgroundColor: Color(0xFF10B981),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 15, color: Colors.black),
                            label: const Text('Salin Format WA Sopir', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF10B981),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                            ),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton.icon(
                            onPressed: () {
                              final text = VehicleLoadingService.generateRestockFactoryOrderWhatsAppText(summary);
                              Clipboard.setData(ClipboardData(text: text));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('🏭 Format Order Pabrik berhasil disalin! Paste di WhatsApp pabrik/supplier.'),
                                  backgroundColor: Color(0xFFD97706),
                                ),
                              );
                            },
                            icon: const Icon(Icons.factory_rounded, size: 15, color: Colors.white),
                            label: const Text('Salin Order Pabrik (WA)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFD97706),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                            ),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton.icon(
                            onPressed: () async {
                              try {
                                await VehicleLoadingService.printLoadingSheetPdf(summary);
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Gagal cetak PDF: $e'), backgroundColor: Colors.red),
                                  );
                                }
                              }
                            },
                            icon: const Icon(Icons.print_rounded, size: 15, color: Colors.black),
                            label: const Text('Cetak PDF Surat Muat', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF38BDF8),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildLoadingMetricCard(
    String emoji,
    String label,
    String value,
    Color accentColor, {
    bool isMobile = false,
  }) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isMobile ? 8 : 10,
        vertical: isMobile ? 5 : 7,
      ),
      decoration: BoxDecoration(
        color: accentColor.withOpacity(0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accentColor.withOpacity(0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(emoji, style: TextStyle(fontSize: isMobile ? 16 : 18)),
          SizedBox(width: isMobile ? 6 : 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: const Color(0xFF94A3B8),
                    fontSize: isMobile ? 8.5 : 9.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  value,
                  style: TextStyle(
                    color: accentColor,
                    fontSize: isMobile ? 12.5 : 14,
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingKodeIndukTab(
    VehicleLoadingSummary summary,
    bool isMobile, {
    required bool showOnlyDeficit,
    required ValueChanged<bool> onToggleDeficitFilter,
  }) {
    final displayedItems = showOnlyDeficit
        ? summary.items.where((i) => i.isDeficit).toList()
        : summary.items;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        children: [
          // ── Filter Bar & Deficit Alert ──
          Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(
              horizontal: isMobile ? 8 : 12,
              vertical: isMobile ? 6 : 8,
            ),
            decoration: const BoxDecoration(
              color: Color(0xFF1E293B),
              border: Border(bottom: BorderSide(color: Color(0xFF334155))),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // Filter chip: Semua SKU
                    InkWell(
                      onTap: () => onToggleDeficitFilter(false),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: isMobile ? 8 : 10,
                          vertical: isMobile ? 4 : 5,
                        ),
                        decoration: BoxDecoration(
                          color: !showOnlyDeficit
                              ? const Color(0xFF38BDF8).withOpacity(0.2)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: !showOnlyDeficit
                                ? const Color(0xFF38BDF8)
                                : const Color(0xFF475569),
                          ),
                        ),
                        child: Text(
                          'Semua SKU (${summary.items.length})',
                          style: TextStyle(
                            color: !showOnlyDeficit ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                            fontWeight: FontWeight.bold,
                            fontSize: isMobile ? 10 : 11,
                          ),
                        ),
                      ),
                    ),

                    // Filter chip: Butuh Restock (Order Pabrik)
                    InkWell(
                      onTap: () => onToggleDeficitFilter(true),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: isMobile ? 8 : 10,
                          vertical: isMobile ? 4 : 5,
                        ),
                        decoration: BoxDecoration(
                          color: showOnlyDeficit
                              ? const Color(0xFFEF4444).withOpacity(0.25)
                              : (summary.totalDeficitSkuCount > 0
                                  ? const Color(0xFFEF4444).withOpacity(0.12)
                                  : Colors.transparent),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: showOnlyDeficit
                                ? const Color(0xFFEF4444)
                                : (summary.totalDeficitSkuCount > 0
                                    ? const Color(0xFFEF4444).withOpacity(0.6)
                                    : const Color(0xFF475569)),
                            width: showOnlyDeficit ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              summary.totalDeficitSkuCount > 0 ? '🚨' : '📦',
                              style: TextStyle(fontSize: isMobile ? 11 : 12),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Butuh Restock (${summary.totalDeficitSkuCount})',
                              style: TextStyle(
                                color: summary.totalDeficitSkuCount > 0
                                    ? const Color(0xFFEF4444)
                                    : const Color(0xFF94A3B8),
                                fontWeight: FontWeight.bold,
                                fontSize: isMobile ? 10 : 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),

                // Deficit Alert Summary
                if (summary.totalDeficitSkuCount > 0)
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isMobile ? 6 : 9,
                      vertical: isMobile ? 3 : 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.factory_rounded, size: 13, color: Color(0xFFEF4444)),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'Defisit Muatan: ${summary.totalDeficitKartonStr} (${NumberFormat('#,##0', 'id_ID').format(summary.totalDeficitQty.toInt())} Pcs)',
                            style: TextStyle(
                              color: const Color(0xFFEF4444),
                              fontWeight: FontWeight.bold,
                              fontSize: isMobile ? 9.5 : 10.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isMobile ? 6 : 9,
                      vertical: isMobile ? 3 : 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withOpacity(0.12),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xFF10B981).withOpacity(0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_circle_rounded, size: 13, color: Color(0xFF10B981)),
                        const SizedBox(width: 4),
                        Text(
                          'Stok Gudang Cukup',
                          style: TextStyle(
                            color: const Color(0xFF10B981),
                            fontWeight: FontWeight.bold,
                            fontSize: isMobile ? 9.5 : 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          // ── Table Content or Empty State ──
          Expanded(
            child: displayedItems.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.task_alt_rounded, size: 48, color: Color(0xFF10B981)),
                          const SizedBox(height: 10),
                          const Text(
                            'Alhamdulillah! Semua Stok Gudang Mencukupi',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Tidak ada barang yang defisit atau butuh order restock ke pabrik.',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 14),
                          ElevatedButton.icon(
                            onPressed: () => onToggleDeficitFilter(false),
                            icon: const Icon(Icons.list_alt_rounded, size: 14),
                            label: const Text('Tampilkan Semua SKU'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF334155),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : isMobile
                    ? ListView.builder(
                        padding: const EdgeInsets.all(8),
                        itemCount: displayedItems.length,
                        itemBuilder: (context, idx) {
                          final item = displayedItems[idx];
                          final accentColor = item.isDeficit ? const Color(0xFFEF4444) : const Color(0xFF10B981);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: item.isDeficit
                                  ? const Color(0xFFEF4444).withOpacity(0.09)
                                  : const Color(0xFF1E293B).withOpacity(0.65),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: item.isDeficit
                                    ? const Color(0xFFEF4444).withOpacity(0.45)
                                    : const Color(0xFF334155),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text('${idx + 1}.', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold)),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: accentColor.withOpacity(0.16),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: accentColor.withOpacity(0.45)),
                                      ),
                                      child: Text(
                                        item.kodeInduk,
                                        style: TextStyle(color: accentColor, fontWeight: FontWeight.bold, fontSize: 10),
                                      ),
                                    ),
                                    const Spacer(),
                                    if (item.isDeficit)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEF4444).withOpacity(0.2),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.6)),
                                        ),
                                        child: Text(
                                          'ORDER: ${item.deficitKtnFormatted} (${NumberFormat('#,##0', 'id_ID').format(item.deficitPcs.toInt())} pcs)',
                                          style: const TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 9.5),
                                        ),
                                      )
                                    else if (item.remainingStockPcs == 0)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF59E0B).withOpacity(0.15),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.4)),
                                        ),
                                        child: const Text('⚠️ Pas 0 Ktn', style: TextStyle(color: Color(0xFFF59E0B), fontSize: 9.5, fontWeight: FontWeight.w600)),
                                      )
                                    else
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF10B981).withOpacity(0.12),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: const Color(0xFF10B981).withOpacity(0.35)),
                                        ),
                                        child: Text(
                                          '✅ Sisa ${item.remainingStockKtnFormatted}',
                                          style: const TextStyle(color: Color(0xFF10B981), fontSize: 9.5, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  item.canonicalProductName,
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      'Muat: ${item.totalKartonFormatted} (${NumberFormat('#,##0', 'id_ID').format(item.totalQty)} pcs)',
                                      style: const TextStyle(color: Color(0xFF10B981), fontSize: 10.5, fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      'Stok: ${item.currentStockKtnFormatted}',
                                      style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 10.5),
                                    ),
                                    Text(
                                      'Sisa: ${item.remainingStockKtnFormatted}',
                                      style: TextStyle(
                                        color: item.isDeficit ? const Color(0xFFEF4444) : const Color(0xFF94A3B8),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      'Berat: ${item.totalWeightKg.toStringAsFixed(1)} kg',
                                      style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 10.5),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 7),
                                Wrap(
                                  spacing: 5,
                                  runSpacing: 5,
                                  children: item.allocations.map((alloc) {
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF38BDF8).withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.35)),
                                      ),
                                      child: Text(
                                        '#${alloc.invoiceNo} ${alloc.customerName}: ${alloc.kartonFormatted}',
                                        style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 9.5, fontWeight: FontWeight.w600),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ],
                            ),
                          );
                        },
                      )
                    : Scrollbar(
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.vertical,
                      padding: const EdgeInsets.only(bottom: 6),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columnSpacing: 14,
                          horizontalMargin: 10,
                          headingRowHeight: 34,
                          dataRowMinHeight: 40,
                          dataRowMaxHeight: double.infinity,
                          headingRowColor: MaterialStateProperty.all(const Color(0xFF10B981).withOpacity(0.15)),
                          headingTextStyle: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 10.5),
                          columns: const [
                            DataColumn(label: Text('NO')),
                            DataColumn(label: Text('KODE INDUK')),
                            DataColumn(label: Text('NAMA BARANG FISIK')),
                            DataColumn(label: Text('ISI/KTN'), numeric: true),
                            DataColumn(label: Text('TOTAL KTN'), numeric: true),
                            DataColumn(label: Text('TOTAL PCS'), numeric: true),
                            DataColumn(label: Text('STOK GUDANG'), numeric: true),
                            DataColumn(label: Text('SISA STOK'), numeric: true),
                            DataColumn(label: Text('STATUS RESTOCK (ORDER PABRIK)')),
                            DataColumn(label: Text('BERAT'), numeric: true),
                            DataColumn(label: Text('ALOKASI TOKO / FAKTUR')),
                          ],
                          rows: displayedItems.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final item = entry.value;
                            final isEven = idx % 2 == 0;

                            return DataRow(
                              color: MaterialStateProperty.all(
                                item.isDeficit
                                    ? const Color(0xFFEF4444).withOpacity(0.12)
                                    : (isEven ? Colors.transparent : Colors.white.withOpacity(0.02)),
                              ),
                              cells: [
                                DataCell(Text('${idx + 1}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5))),
                                DataCell(
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: item.isDeficit
                                          ? const Color(0xFFEF4444).withOpacity(0.2)
                                          : const Color(0xFF10B981).withOpacity(0.15),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                        color: item.isDeficit
                                            ? const Color(0xFFEF4444).withOpacity(0.5)
                                            : const Color(0xFF10B981).withOpacity(0.4),
                                      ),
                                    ),
                                    child: Text(
                                      item.kodeInduk,
                                      style: TextStyle(
                                        color: item.isDeficit ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10.5,
                                      ),
                                    ),
                                  ),
                                ),
                                DataCell(
                                  ConstrainedBox(
                                    constraints: BoxConstraints(maxWidth: isMobile ? 180 : 240),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          item.canonicalProductName,
                                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        if (item.isDeficit)
                                          const Text(
                                            '🚨 Stok kurang untuk muatan ini',
                                            style: TextStyle(color: Color(0xFFFCA5A5), fontSize: 9, fontWeight: FontWeight.w500),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                DataCell(Text('${item.isiKarton}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5))),
                                DataCell(
                                  Text(
                                    item.totalKartonFormatted,
                                    style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 11.5),
                                  ),
                                ),
                                DataCell(Text(NumberFormat('#,##0', 'id_ID').format(item.totalQty), style: const TextStyle(color: Colors.white, fontSize: 10.5))),
                                // STOK GUDANG
                                DataCell(
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        item.currentStockKtnFormatted,
                                        style: const TextStyle(color: Color(0xFFE2E8F0), fontWeight: FontWeight.bold, fontSize: 11),
                                      ),
                                      Text(
                                        '${NumberFormat('#,##0', 'id_ID').format(item.currentStockPcs.toInt())} pcs',
                                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 9),
                                      ),
                                    ],
                                  ),
                                ),
                                // SISA STOK
                                DataCell(
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        item.remainingStockKtnFormatted,
                                        style: TextStyle(
                                          color: item.isDeficit
                                              ? const Color(0xFFEF4444)
                                              : (item.remainingStockPcs == 0 ? const Color(0xFFF59E0B) : const Color(0xFF10B981)),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11,
                                        ),
                                      ),
                                      Text(
                                        '${item.remainingStockPcs >= 0 ? "+" : ""}${NumberFormat('#,##0', 'id_ID').format(item.remainingStockPcs.toInt())} pcs',
                                        style: TextStyle(
                                          color: item.isDeficit
                                              ? const Color(0xFFFCA5A5)
                                              : (item.remainingStockPcs == 0 ? const Color(0xFFFDE68A) : const Color(0xFF6EE7B7)),
                                          fontSize: 9,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                // STATUS RESTOCK (ORDER PABRIK)
                                DataCell(
                                  item.isDeficit
                                      ? Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEF4444).withOpacity(0.2),
                                            borderRadius: BorderRadius.circular(5),
                                            border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.6)),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(Icons.warning_amber_rounded, size: 13, color: Color(0xFFEF4444)),
                                              const SizedBox(width: 4),
                                              Text(
                                                'ORDER: ${item.deficitKtnFormatted} (${NumberFormat('#,##0', 'id_ID').format(item.deficitPcs.toInt())} pcs)',
                                                style: const TextStyle(
                                                  color: Color(0xFFEF4444),
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 10,
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      : (item.remainingStockPcs == 0
                                          ? Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF59E0B).withOpacity(0.15),
                                                borderRadius: BorderRadius.circular(5),
                                                border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.4)),
                                              ),
                                              child: const Text(
                                                '⚠️ Pas 0 Ktn',
                                                style: TextStyle(
                                                  color: Color(0xFFF59E0B),
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            )
                                          : Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF10B981).withOpacity(0.12),
                                                borderRadius: BorderRadius.circular(5),
                                                border: Border.all(color: const Color(0xFF10B981).withOpacity(0.3)),
                                              ),
                                              child: Text(
                                                '✅ Cukup (Sisa ${item.remainingStockKtnFormatted})',
                                                style: const TextStyle(
                                                  color: Color(0xFF10B981),
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            )),
                                ),
                                DataCell(Text('${item.totalWeightKg.toStringAsFixed(1)} kg', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 10.5))),
                                DataCell(
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(maxWidth: isMobile ? 260 : 480),
                                      child: Wrap(
                                        spacing: 4,
                                        runSpacing: 4,
                                        children: item.allocations.map((alloc) {
                                          return Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF38BDF8).withOpacity(0.12),
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                                            ),
                                            child: Text(
                                              '#${alloc.invoiceNo} ${alloc.customerName}: ${alloc.kartonFormatted}',
                                              style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 9.5, fontWeight: FontWeight.w600),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingDropPointTab(VehicleLoadingSummary summary, bool isMobile) {
    return ListView.builder(
      itemCount: summary.invoiceSummaries.length,
      itemBuilder: (context, index) {
        final inv = summary.invoiceSummaries[index];

        // Find items allocated to this invoice
        final allocatedItems = <MapEntry<VehicleLoadingItem, VehicleLoadingAllocation>>[];
        for (var item in summary.items) {
          for (var alloc in item.allocations) {
            if (alloc.invoiceNo == inv.invoiceNo) {
              allocatedItems.add(MapEntry(item, alloc));
            }
          }
        }

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: EdgeInsets.all(isMobile ? 8 : 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF334155)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Invoice header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Row(
                      children: [
                        Icon(Icons.store_rounded, color: const Color(0xFF38BDF8), size: isMobile ? 16 : 18),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '#${inv.invoiceNo} - ${inv.customerName}',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: isMobile ? 12.5 : 13.5),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      inv.totalKartonFormatted,
                      style: TextStyle(color: const Color(0xFF10B981), fontSize: isMobile ? 11 : 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                '📍 ${inv.city.toUpperCase()} • ${inv.itemCount} Item • ${inv.totalWeightKg.toStringAsFixed(1)} kg',
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
              ),
              const Divider(color: Color(0xFF1E293B), height: 12),

              // Items allocated to this invoice
              ...allocatedItems.asMap().entries.map((entry) {
                final idx = entry.key;
                final item = entry.value.key;
                final alloc = entry.value.value;

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 20,
                        child: Text('${idx + 1}', style: const TextStyle(color: Color(0xFF64748B), fontSize: 9.5)),
                      ),
                      SizedBox(
                        width: 78,
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withOpacity(0.1),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: const Color(0xFF10B981).withOpacity(0.3)),
                        ),
                        child: Text(item.kodeInduk, style: const TextStyle(color: Color(0xFF10B981), fontSize: 9, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          alloc.originalItemName,
                          style: TextStyle(color: Colors.white, fontSize: isMobile ? 11 : 11.5),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        alloc.kartonFormatted,
                        style: TextStyle(color: const Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: isMobile ? 11 : 11.5),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '(${alloc.qty.toInt()} pcs)',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 9.5),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        );
      },
    );
  }

  // ============================================================
  // SKIM ERP & REKONSILIASI STOK OPNAME (Stok Awal vs Belum ERP)
  // ============================================================
  void _showErpSkimDialog(List<model_tr.Transaction> selectedList) {
    if (selectedList.isEmpty) return;

    // Filter to invoices that are Belum ERP (erpSyncDate == null and not DIPINDAH)
    final unErpList = selectedList.where((t) => t.erpSyncDate == null && t.status != 'DIPINDAH').toList();
    if (unErpList.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('⚠️ Tidak ada invoice dengan status BELUM ERP di antara pilihan.'),
          backgroundColor: Color(0xFFD97706),
        ),
      );
      return;
    }

    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final screenW = MediaQuery.of(context).size.width;
    final screenH = MediaQuery.of(context).size.height;
    final isMobile = screenW < 750;

    final availablePeriods = [
      {'val': '12-2026', 'label': '12-2026 (Stok Akhir Desember 2026)'},
      {'val': '11-2026', 'label': '11-2026 (Stok Akhir November 2026)'},
      {'val': '10-2026', 'label': '10-2026 (Stok Akhir Oktober 2026)'},
      {'val': '01-2027', 'label': '01-2027 (Stok Akhir Januari 2027)'},
    ];

    String selectedPeriod = '12-2026';
    String filterStatus = 'SEMUA'; // 'SEMUA', 'KLOP', 'SISA', 'DEFISIT'
    String searchQuery = '';
    Map<String, double>? targetStockMap;
    bool isLoading = true;
    bool isBackgroundSyncing = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void fetchStock({bool forceRefresh = false}) async {
              final reqPeriod = selectedPeriod;
              if (forceRefresh || targetStockMap == null) {
                setDialogState(() {
                  if (targetStockMap == null) isLoading = true;
                  isBackgroundSyncing = true;
                });
              }
              try {
                // Phase 1: Instant cache render
                if (!forceRefresh) {
                  final cachedRes = await ErpSkimService.fetchErpTargetStockMap(
                    context: dialogCtx,
                    targetMonthYear: reqPeriod,
                    products: productProvider.products,
                    preferCache: true,
                  );
                  if (dialogCtx.mounted && selectedPeriod == reqPeriod) {
                    setDialogState(() {
                      targetStockMap = cachedRes;
                      isLoading = false;
                      isBackgroundSyncing = true;
                    });
                  }
                }

                // Phase 2: Silent background sync (per-month query only)
                final freshRes = await ErpSkimService.fetchErpTargetStockMap(
                  context: dialogCtx,
                  targetMonthYear: reqPeriod,
                  products: productProvider.products,
                  preferCache: false,
                );
                if (dialogCtx.mounted && selectedPeriod == reqPeriod) {
                  setDialogState(() {
                    targetStockMap = freshRes;
                    isLoading = false;
                    isBackgroundSyncing = false;
                  });
                }
              } catch (e) {
                if (dialogCtx.mounted && selectedPeriod == reqPeriod) {
                  setDialogState(() {
                    targetStockMap ??= {};
                    isLoading = false;
                    isBackgroundSyncing = false;
                  });
                }
              }
            }

            if (isLoading && targetStockMap == null) {
              Future.microtask(() => fetchStock());
            }

            final currentPeriodObj = availablePeriods.firstWhere(
              (p) => p['val'] == selectedPeriod,
              orElse: () => {'val': selectedPeriod, 'label': selectedPeriod},
            );
            final currentPeriodLabel = currentPeriodObj['label'] ?? selectedPeriod;

            ErpSkimSummary? summary;
            if (targetStockMap != null) {
              summary = ErpSkimService.calculateSummary(
                unErpTransactions: unErpList,
                products: productProvider.products,
                erpStockMapPcs: targetStockMap!,
                targetMonthYear: selectedPeriod,
                targetLabel: currentPeriodLabel,
              );
            }

            List<ErpSkimItem> displayedItems = [];
            if (summary != null) {
              displayedItems = summary.items.where((it) {
                if (filterStatus == 'KLOP' && !it.isKlop) return false;
                if (filterStatus == 'SISA' && !it.isSurplus) return false;
                if (filterStatus == 'DEFISIT' && !it.isDeficit) return false;
                if (searchQuery.isNotEmpty) {
                  final q = searchQuery.toLowerCase();
                  final matchName = it.canonicalProductName.toLowerCase().contains(q);
                  final matchKode = it.kodeInduk.toLowerCase().contains(q);
                  if (!matchName && !matchKode) return false;
                }
                return true;
              }).toList();
            }

            return AlertDialog(
              backgroundColor: const Color(0xFF0F172A),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              insetPadding: EdgeInsets.symmetric(
                horizontal: isMobile ? 8 : 24,
                vertical: isMobile ? 12 : 20,
              ),
              contentPadding: EdgeInsets.fromLTRB(
                isMobile ? 10 : 20,
                isMobile ? 12 : 18,
                isMobile ? 10 : 20,
                isMobile ? 12 : 16,
              ),
              title: Padding(
                padding: EdgeInsets.only(bottom: isMobile ? 4 : 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: EdgeInsets.all(isMobile ? 6 : 8),
                          decoration: BoxDecoration(
                            color: Colors.amberAccent.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.amberAccent.withOpacity(0.4)),
                          ),
                          child: Icon(
                            Icons.analytics_rounded,
                            color: Colors.amberAccent,
                            size: isMobile ? 18 : 22,
                          ),
                        ),
                        SizedBox(width: isMobile ? 8 : 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Skim Rekap ERP & Rekonsiliasi Stok Opname',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: isMobile ? 14 : 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Audit kesesuaian faktur Belum ERP terhadap Stok Akhir Target',
                              style: TextStyle(
                                color: const Color(0xFF94A3B8),
                                fontSize: isMobile ? 10 : 12,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isBackgroundSyncing)
                          const Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: Tooltip(
                              message: 'Menyinkronkan data terbaru di latar belakang...',
                              child: SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.cyanAccent,
                                ),
                              ),
                            ),
                          )
                        else
                          IconButton(
                            icon: Icon(
                              Icons.refresh_rounded,
                              color: Colors.cyanAccent,
                              size: isMobile ? 18 : 20,
                            ),
                            tooltip: 'Sinkronkan Ulang Stok Akhir ERP',
                            padding: const EdgeInsets.only(right: 8),
                            constraints: const BoxConstraints(),
                            onPressed: () => fetchStock(forceRefresh: true),
                          ),
                        IconButton(
                          icon: Icon(
                            Icons.close_rounded,
                            color: const Color(0xFF64748B),
                            size: isMobile ? 20 : 24,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              content: SizedBox(
                width: isMobile ? screenW * 0.96 : (screenW > 1200 ? 1100 : screenW * 0.9),
                height: screenH * 0.86,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Top Controls: Target Period Dropdown & Search Bar
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.event_note_rounded, size: 16, color: Colors.amberAccent),
                              const SizedBox(width: 8),
                              const Text(
                                'Target Stok Akhir ERP:',
                                style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: Colors.amberAccent.withOpacity(0.5)),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: selectedPeriod,
                                    dropdownColor: const Color(0xFF1E293B),
                                    style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12),
                                    icon: const Icon(Icons.arrow_drop_down, color: Colors.amberAccent, size: 20),
                                    items: availablePeriods.map((p) {
                                      return DropdownMenuItem<String>(
                                        value: p['val']!,
                                        child: Text(p['label']!),
                                      );
                                    }).toList(),
                                    onChanged: (newVal) {
                                      if (newVal != null && newVal != selectedPeriod) {
                                        selectedPeriod = newVal;
                                        targetStockMap = null;
                                        fetchStock();
                                      }
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(
                            width: isMobile ? double.infinity : 260,
                            height: 36,
                            child: TextField(
                              onChanged: (val) {
                                setDialogState(() {
                                  searchQuery = val.trim();
                                });
                              },
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                              decoration: InputDecoration(
                                hintText: 'Cari barang / kode...',
                                hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFF64748B)),
                                suffixIcon: searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 14, color: Colors.white70),
                                        onPressed: () {
                                          setDialogState(() {
                                            searchQuery = '';
                                          });
                                        },
                                      )
                                    : null,
                                filled: true,
                                fillColor: const Color(0xFF0F172A),
                                contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 10),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: const BorderSide(color: Color(0xFF334155)),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: const BorderSide(color: Color(0xFF334155)),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: const BorderSide(color: Colors.cyanAccent),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Metrics Dashboard Cards
                    if (summary != null) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFF334155)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.fact_check_outlined, size: 14, color: Colors.cyanAccent),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Faktur Belum ERP (${summary.selectedTransactions.length})',
                                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    summary.grandTotalKartonBelumErpStr,
                                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    '${NumberFormat('#,##0', 'id_ID').format(summary.grandTotalQtyBelumErp)} Pcs (${summary.grandTotalWeightKg.toStringAsFixed(1)} kg)',
                                    style: const TextStyle(color: Colors.cyanAccent, fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFF334155)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.inventory_2_outlined, size: 14, color: Colors.amberAccent),
                                      const SizedBox(width: 6),
                                      const Text(
                                        'Stok Akhir ERP Target',
                                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    summary.grandTotalErpStockKtnStr,
                                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    '${NumberFormat('#,##0', 'id_ID').format(summary.grandTotalErpStockPcs)} Pcs',
                                    style: const TextStyle(color: Colors.amberAccent, fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: isMobile ? 1 : 2,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: summary.isAllKlop
                                    ? const Color(0xFF065F46).withOpacity(0.4)
                                    : const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: summary.isAllKlop ? const Color(0xFF10B981) : const Color(0xFF334155),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        summary.isAllKlop ? Icons.check_circle_rounded : Icons.balance_rounded,
                                        size: 14,
                                        color: summary.isAllKlop ? const Color(0xFF10B981) : Colors.amberAccent,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        summary.isAllKlop ? 'Status Rekonsiliasi: 100% KLOP' : 'Status Rekonsiliasi',
                                        style: TextStyle(
                                          color: summary.isAllKlop ? const Color(0xFF34D399) : const Color(0xFF94A3B8),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  if (summary.isAllKlop) ...[
                                    const Text(
                                      'SEMUA PAS (SESUAI FISIK REAL)',
                                      style: TextStyle(color: Color(0xFF10B981), fontSize: 14, fontWeight: FontWeight.bold),
                                    ),
                                    const Text(
                                      'Sisa stok ERP tepat sesuai dengan stok fisik gudang!',
                                      style: TextStyle(color: Color(0xFF6EE7B7), fontSize: 10),
                                    ),
                                  ] else ...[
                                    Row(
                                      children: [
                                        Text(
                                          '🟢 Klop: ${summary.klopCount}  ',
                                          style: const TextStyle(color: Color(0xFF34D399), fontSize: 12, fontWeight: FontWeight.bold),
                                        ),
                                        if (summary.surplusCount > 0)
                                          Text(
                                            '🟡 Sisa: ${summary.surplusCount}  ',
                                            style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.bold),
                                          ),
                                        if (summary.deficitCount > 0)
                                          Text(
                                            '🔴 Defisit: ${summary.deficitCount}',
                                            style: const TextStyle(color: Colors.redAccent, fontSize: 12, fontWeight: FontWeight.bold),
                                          ),
                                      ],
                                    ),
                                    Text(
                                      'Selisih Bersih vs Fisik: ${summary.grandTotalVarianceKtnStr} (${summary.grandTotalVariancePcsStr})',
                                      style: const TextStyle(color: Colors.white70, fontSize: 10),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Filter Status Chips
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _buildSkimFilterChip(
                              label: 'Semua (${summary.items.length})',
                              isSelected: filterStatus == 'SEMUA',
                              activeColor: Colors.cyanAccent,
                              onTap: () => setDialogState(() => filterStatus = 'SEMUA'),
                            ),
                            const SizedBox(width: 8),
                            _buildSkimFilterChip(
                              label: '🟢 Klop Fisik (${summary.klopCount})',
                              isSelected: filterStatus == 'KLOP',
                              activeColor: const Color(0xFF10B981),
                              onTap: () => setDialogState(() => filterStatus = 'KLOP'),
                            ),
                            const SizedBox(width: 8),
                            _buildSkimFilterChip(
                              label: '🟡 Sisa di ERP (${summary.surplusCount})',
                              isSelected: filterStatus == 'SISA',
                              activeColor: Colors.amberAccent,
                              onTap: () => setDialogState(() => filterStatus = 'SISA'),
                            ),
                            const SizedBox(width: 8),
                            _buildSkimFilterChip(
                              label: '🔴 Defisit / Kurang (${summary.deficitCount})',
                              isSelected: filterStatus == 'DEFISIT',
                              activeColor: Colors.redAccent,
                              onTap: () => setDialogState(() => filterStatus = 'DEFISIT'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],

                    // Main Comparison Table
                    Expanded(
                      child: isLoading
                          ? const Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircularProgressIndicator(color: Colors.amberAccent),
                                  SizedBox(height: 12),
                                  Text(
                                    'Mengambil data Stok Akhir ERP & menghitung rekonsiliasi...',
                                    style: TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ],
                              ),
                            )
                          : (displayedItems.isEmpty
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.inbox_rounded, size: 48, color: Color(0xFF64748B)),
                                      const SizedBox(height: 8),
                                      Text(
                                        summary != null && summary.items.isEmpty
                                            ? 'Tidak ada item barang dalam faktur belum ERP yang dipilih.'
                                            : 'Tidak ada data barang yang sesuai dengan filter.',
                                        style: const TextStyle(color: Colors.white70, fontSize: 13),
                                      ),
                                    ],
                                  ),
                                )
                              : Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1E293B),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFF334155)),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.vertical,
                                      child: SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: DataTable(
                                          headingRowColor: MaterialStateProperty.all(const Color(0xFF0F172A)),
                                          headingTextStyle: const TextStyle(
                                            color: Color(0xFF94A3B8),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                          ),
                                          dataRowMinHeight: 46,
                                          dataRowMaxHeight: 56,
                                          columnSpacing: 14,
                                          horizontalMargin: 12,
                                          columns: const [
                                            DataColumn(label: Text('NO')),
                                            DataColumn(label: Text('KODE INDUK')),
                                            DataColumn(label: Text('NAMA BARANG')),
                                            DataColumn(label: Text('ISI/KTN'), numeric: true),
                                            DataColumn(label: Text('STOK AKHIR ERP'), numeric: true),
                                            DataColumn(label: Text('FAKTUR BELUM ERP'), numeric: true),
                                            DataColumn(label: Text('SISA ERP (FISIK)'), numeric: true),
                                            DataColumn(label: Center(child: Text('STATUS'))),
                                            DataColumn(label: Center(child: Text('DETAIL FAKTUR'))),
                                          ],
                                          rows: displayedItems.asMap().entries.map((entry) {
                                            final idx = entry.key + 1;
                                            final it = entry.value;

                                            Color sisaColor;
                                            String statusLabel;
                                            Color statusBg;
                                            Color statusBorder;

                                            if (it.isKlop) {
                                              sisaColor = const Color(0xFF34D399);
                                              statusLabel = it.physicalStockPcs > 0 ? '🟢 KLOP (${it.physicalStockPcs.toInt()})' : '🟢 KLOP (0)';
                                              statusBg = const Color(0xFF065F46).withOpacity(0.5);
                                              statusBorder = const Color(0xFF10B981);
                                            } else if (it.isSurplus) {
                                              sisaColor = Colors.amberAccent;
                                              statusLabel = '🟡 SISA';
                                              statusBg = const Color(0xFF78350F).withOpacity(0.5);
                                              statusBorder = Colors.amberAccent;
                                            } else {
                                              sisaColor = Colors.redAccent;
                                              statusLabel = '🔴 DEFISIT';
                                              statusBg = const Color(0xFF7F1D1D).withOpacity(0.5);
                                              statusBorder = Colors.redAccent;
                                            }

                                            return DataRow(
                                              cells: [
                                                DataCell(Text('$idx', style: const TextStyle(color: Colors.white70, fontSize: 11))),
                                                DataCell(
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: Colors.cyanAccent.withOpacity(0.12),
                                                      borderRadius: BorderRadius.circular(4),
                                                      border: Border.all(color: Colors.cyanAccent.withOpacity(0.3)),
                                                    ),
                                                    child: Text(
                                                      it.kodeInduk,
                                                      style: const TextStyle(color: Colors.cyanAccent, fontSize: 11, fontWeight: FontWeight.bold),
                                                    ),
                                                  ),
                                                ),
                                                DataCell(
                                                  ConstrainedBox(
                                                    constraints: const BoxConstraints(maxWidth: 240),
                                                    child: Text(
                                                      it.canonicalProductName,
                                                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ),
                                                DataCell(Text('${it.isiKarton} Pack', style: const TextStyle(color: Colors.white70, fontSize: 11))),
                                                DataCell(
                                                  Column(
                                                    mainAxisAlignment: MainAxisAlignment.center,
                                                    crossAxisAlignment: CrossAxisAlignment.end,
                                                    children: [
                                                      Text(
                                                        it.erpTargetStockKtnFormatted,
                                                        style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.bold),
                                                      ),
                                                      Text(
                                                        '${NumberFormat('#,##0', 'id_ID').format(it.erpTargetStockPcs)} Pcs',
                                                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                DataCell(
                                                  Column(
                                                    mainAxisAlignment: MainAxisAlignment.center,
                                                    crossAxisAlignment: CrossAxisAlignment.end,
                                                    children: [
                                                      Text(
                                                        it.totalKartonBelumErpFormatted,
                                                        style: const TextStyle(color: Colors.cyanAccent, fontSize: 12, fontWeight: FontWeight.bold),
                                                      ),
                                                      Text(
                                                        '${NumberFormat('#,##0', 'id_ID').format(it.totalQtyBelumErp)} Pcs',
                                                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                DataCell(
                                                  Column(
                                                    mainAxisAlignment: MainAxisAlignment.center,
                                                    crossAxisAlignment: CrossAxisAlignment.end,
                                                    children: [
                                                      Text(
                                                        it.isKlop
                                                            ? (it.physicalStockPcs > 0 ? '${it.remainingStockKtnFormatted} (Klop)' : '0 Ktn (Klop)')
                                                            : '${it.remainingStockKtnFormatted} (${it.varianceFromPhysicalKtnFormatted})',
                                                        style: TextStyle(color: sisaColor, fontSize: 12, fontWeight: FontWeight.bold),
                                                      ),
                                                      Text(
                                                        it.isKlop
                                                            ? (it.physicalStockPcs > 0 ? 'Pas Fisik: ${it.physicalStockPcs.toInt()} Pcs' : 'Pas Fisik: 0 Pcs')
                                                            : 'Sisa ERP: ${it.remainingStockPcs.toInt()} (Fisik: ${it.physicalStockPcs.toInt()})',
                                                        style: TextStyle(color: sisaColor.withOpacity(0.85), fontSize: 10),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                DataCell(
                                                  Center(
                                                    child: Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                      decoration: BoxDecoration(
                                                        color: statusBg,
                                                        borderRadius: BorderRadius.circular(6),
                                                        border: Border.all(color: statusBorder),
                                                      ),
                                                      child: Text(
                                                        statusLabel,
                                                        style: TextStyle(color: statusBorder, fontSize: 10, fontWeight: FontWeight.bold),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                DataCell(
                                                  Center(
                                                    child: IconButton(
                                                      tooltip: 'Lihat Faktur Penyumbang (${it.allocations.length})',
                                                      icon: const Icon(Icons.receipt_long_rounded, size: 16, color: Colors.cyanAccent),
                                                      onPressed: () {
                                                        _showErpSkimItemAllocations(it);
                                                      },
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            );
                                          }).toList(),
                                        ),
                                      ),
                                    ),
                                  ),
                                )),
                    ),
                    const SizedBox(height: 10),

                    // Dialog Footer
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            '* Status KLOP berarti sisa stok ERP setelah dikurangi seluruh faktur belum ERP tepat sama dengan stok fisik gudang (tidak harus 0 jika ada stok fisik real).',
                            style: TextStyle(color: const Color(0xFF64748B), fontSize: isMobile ? 9 : 11, fontStyle: FontStyle.italic),
                          ),
                        ),
                        Row(
                          children: [
                            if (summary != null)
                              ElevatedButton.icon(
                                onPressed: () {
                                  final text = ErpSkimService.generateWhatsAppReport(summary!);
                                  Clipboard.setData(ClipboardData(text: text));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('📋 Rekap Skim ERP berhasil disalin! Silakan paste di WhatsApp.'),
                                      backgroundColor: Color(0xFF10B981),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.share_rounded, size: 15, color: Colors.black),
                                label: Text(
                                  'Salin Rekap WA',
                                  style: TextStyle(color: Colors.black, fontSize: isMobile ? 11 : 12, fontWeight: FontWeight.bold),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF10B981),
                                  padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 14, vertical: 8),
                                ),
                              ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () => Navigator.pop(context),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Colors.white38),
                                padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 16, vertical: 8),
                              ),
                              child: Text(
                                'Tutup',
                                style: TextStyle(color: Colors.white70, fontSize: isMobile ? 11 : 12),
                              ),
                            ),
                          ],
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

  Widget _buildSkimFilterChip({
    required String label,
    required bool isSelected,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withOpacity(0.18) : const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? activeColor : const Color(0xFF334155),
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? activeColor : const Color(0xFF94A3B8),
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            fontSize: 11,
          ),
        ),
      ),
    );
  }

  void _showErpSkimItemAllocations(ErpSkimItem item) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              const Icon(Icons.receipt_long_rounded, color: Colors.cyanAccent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${item.canonicalProductName} (${item.kodeInduk})',
                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Total Terpilih: ${item.totalKartonBelumErpFormatted} (${NumberFormat('#,##0', 'id_ID').format(item.totalQtyBelumErp)} Pcs)',
                  style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12),
                ),
                const SizedBox(height: 10),
                const Divider(color: Color(0xFF334155), height: 1),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 300),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: item.allocations.length,
                    separatorBuilder: (_, __) => const Divider(color: Color(0xFF334155), height: 8),
                    itemBuilder: (ctx, i) {
                      final a = item.allocations[i];
                      return Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '#${a.invoiceNo} · ${a.customerName}',
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  '${a.city.isNotEmpty ? a.city : "-"} ${a.isBonus ? "(BONUS)" : ""}',
                                  style: TextStyle(
                                    color: a.isBonus ? Colors.amberAccent : const Color(0xFF94A3B8),
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                a.kartonFormatted,
                                style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                              Text(
                                '${a.qty.toInt()} Pcs',
                                style: const TextStyle(color: Colors.white70, fontSize: 10),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Tutup', style: TextStyle(color: Colors.cyanAccent)),
            ),
          ],
        );
      },
    );
  }

  void _showCreateLampiranDialog(List<model_tr.Transaction> selectedList, {model_tr.Transaction? initialTargetLa}) {
    if (selectedList.isEmpty) return;

    final firstTr = selectedList.first;
    final masterCustomers = Provider.of<CustomerProvider>(context, listen: false).customers;
    final customerInfo = _resolveCustomerDisplay(firstTr, masterCustomers);
    final String storeName = (customerInfo['firstLine'] != null && customerInfo['firstLine'] != '-')
        ? customerInfo['firstLine']!
        : firstTr.aliasName;
    final String ownerName = (customerInfo['secondLine'] != null && customerInfo['secondLine']!.isNotEmpty)
        ? customerInfo['secondLine']!.replaceAll(RegExp(r'[\(\)]'), '').trim()
        : firstTr.customerName;

    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final prodMap = {for (var p in productProvider.products) p.name.toLowerCase().trim(): p};
    final prodCodeMap = {for (var p in productProvider.products) p.kodeInduk.toLowerCase().trim(): p};
    final prodIdMap = {for (var p in productProvider.products) p.id: p};

    // Find all existing LA transactions of this customer
    final availableLaList = trProvider.transactions.where((t) {
      final tClean = t.invoiceNo.toString().replaceAll('#', '').trim().toUpperCase();
      final isLa = t.isLampiran || tClean.startsWith('LA') || t.sourceInvoices.isNotEmpty;
      if (!isLa) return false;
      if (t.customerId.isNotEmpty && firstTr.customerId.isNotEmpty) {
        return t.customerId == firstTr.customerId;
      }
      return t.customerName.toLowerCase().trim() == firstTr.customerName.toLowerCase().trim();
    }).toList();

    String lampiranMode = (initialTargetLa != null || availableLaList.isNotEmpty) ? 'APPEND' : 'NEW';
    String? selectedTargetLaNo = initialTargetLa != null
        ? initialTargetLa.invoiceNo.toString().replaceAll('#', '').trim()
        : (availableLaList.isNotEmpty ? availableLaList.first.invoiceNo.toString().replaceAll('#', '').trim() : null);

    model_tr.Transaction? getTargetLa() {
      if (selectedTargetLaNo == null || availableLaList.isEmpty) return null;
      try {
        return availableLaList.firstWhere(
          (t) => t.invoiceNo.toString().replaceAll('#', '').trim().toUpperCase() == selectedTargetLaNo!.toUpperCase(),
        );
      } catch (_) {
        return availableLaList.first;
      }
    }

    // Helper to aggregate items from a list of transactions
    List<model_tr.TransactionItem> aggregateItemsFromList(List<model_tr.Transaction> trList) {
      final Map<String, model_tr.TransactionItem> aggregatedMap = {};
      for (var tr in trList) {
        for (var item in tr.items) {
          final key = item.productId.isNotEmpty ? item.productId.trim().toLowerCase() : item.productName.trim().toLowerCase();
          if (aggregatedMap.containsKey(key)) {
            final existing = aggregatedMap[key]!;
            aggregatedMap[key] = model_tr.TransactionItem(
              productId: existing.productId.isNotEmpty ? existing.productId : item.productId,
              productName: existing.productName,
              price: existing.price > 0 ? existing.price : item.price,
              qty: existing.qty + item.qty,
              discountPercent: existing.discountPercent,
              subtotal: existing.subtotal + item.subtotal,
              sizeGrams: existing.sizeGrams > 0 ? existing.sizeGrams : item.sizeGrams,
              isBonus: existing.isBonus && item.isBonus,
            );
          } else {
            aggregatedMap[key] = model_tr.TransactionItem(
              productId: item.productId,
              productName: item.productName,
              price: item.price,
              qty: item.qty,
              discountPercent: item.discountPercent,
              subtotal: item.subtotal,
              sizeGrams: item.sizeGrams,
              isBonus: item.isBonus,
            );
          }
        }
      }
      return aggregatedMap.values.toList();
    }

    final newItemsOnly = aggregateItemsFromList(selectedList);

    // Initial note setup
    final sourceInvoiceListStr = selectedList.map((t) => '#${t.invoiceNo}').join(', ');
    final targetLaInit = getTargetLa();
    final existingSourceIdsInit = targetLaInit != null ? _firebaseService.getResolvedSourceInvoices(targetLaInit) : <String>[];
    final combinedSourceIdsInit = {...existingSourceIdsInit, ...selectedList.map((t) => t.invoiceNo.toString().replaceAll('#', '').trim())}.toList();

    final noteController = TextEditingController(
      text: lampiranMode == 'APPEND' && targetLaInit != null
          ? 'Lampiran penggabungan dari Invoice: #${combinedSourceIdsInit.join(', #')}'
          : 'Lampiran penggabungan dari Invoice: $sourceInvoiceListStr',
    );
    final customLaController = TextEditingController();
    DateTime chosenDeliveryDate = DateTime.now();

    showDialog(
      context: context,
      builder: (ctx) {
        bool isSaving = false;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final targetLa = getTargetLa();
            final existingSourceIds = targetLa != null ? _firebaseService.getResolvedSourceInvoices(targetLa) : <String>[];
            final combinedSourceIds = {...existingSourceIds, ...selectedList.map((t) => t.invoiceNo.toString().replaceAll('#', '').trim())}.toList();

            // Compute display items depending on mode
            final List<model_tr.TransactionItem> displayItems;
            if (lampiranMode == 'APPEND' && targetLa != null) {
              final Map<String, model_tr.TransactionItem> mergedMap = {};
              for (var item in targetLa.items) {
                final key = item.productId.isNotEmpty ? item.productId.trim().toLowerCase() : item.productName.trim().toLowerCase();
                mergedMap[key] = item;
              }
              for (var tr in selectedList) {
                for (var item in tr.items) {
                  final key = item.productId.isNotEmpty ? item.productId.trim().toLowerCase() : item.productName.trim().toLowerCase();
                  if (mergedMap.containsKey(key)) {
                    final existing = mergedMap[key]!;
                    mergedMap[key] = model_tr.TransactionItem(
                      productId: existing.productId.isNotEmpty ? existing.productId : item.productId,
                      productName: existing.productName,
                      price: existing.price > 0 ? existing.price : item.price,
                      qty: existing.qty + item.qty,
                      discountPercent: existing.discountPercent,
                      subtotal: existing.subtotal + item.subtotal,
                      sizeGrams: existing.sizeGrams > 0 ? existing.sizeGrams : item.sizeGrams,
                      isBonus: existing.isBonus && item.isBonus,
                    );
                  } else {
                    mergedMap[key] = model_tr.TransactionItem(
                      productId: item.productId,
                      productName: item.productName,
                      price: item.price,
                      qty: item.qty,
                      discountPercent: item.discountPercent,
                      subtotal: item.subtotal,
                      sizeGrams: item.sizeGrams,
                      isBonus: item.isBonus,
                    );
                  }
                }
              }
              displayItems = mergedMap.values.toList();
            } else {
              displayItems = newItemsOnly;
            }

            final double displayTotalKg = displayItems.fold(0.0, (sum, i) => sum + i.weightKg);
            double displayTotalKarton = 0.0;
            for (var item in displayItems) {
              Product? product = prodMap[item.productName.toLowerCase().trim()] ??
                  prodCodeMap[item.productId.toLowerCase().trim()] ??
                  prodIdMap[item.productId];
              final isiKarton = product?.isiKarton ?? 0;
              if (isiKarton > 0 && item.qty > 0) {
                displayTotalKarton += (item.qty / isiKarton);
              }
            }
            final displayTotalKartonStr = (displayTotalKarton % 1 == 0
                ? displayTotalKarton.toInt().toString()
                : displayTotalKarton.toStringAsFixed(1)) + ' Ktn';

            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.cyanAccent.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      lampiranMode == 'APPEND' ? Icons.link_rounded : Icons.description_rounded,
                      color: Colors.cyanAccent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      lampiranMode == 'APPEND'
                          ? 'Gabungkan Invoice ke Lampiran #${selectedTargetLaNo ?? ""}'
                          : 'Buat Invoice Lampiran (LA) Baru',
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 780,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Mode Selector (if existing LA exists)
                      if (availableLaList.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF334155)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () {
                                    setDialogState(() {
                                      lampiranMode = 'APPEND';
                                      final tgt = getTargetLa();
                                      final ex = tgt != null ? _firebaseService.getResolvedSourceInvoices(tgt) : <String>[];
                                      final comb = {...ex, ...selectedList.map((t) => t.invoiceNo.toString().replaceAll('#', '').trim())}.toList();
                                      noteController.text = 'Lampiran penggabungan dari Invoice: #${comb.join(', #')}';
                                    });
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 9),
                                    decoration: BoxDecoration(
                                      color: lampiranMode == 'APPEND' ? Colors.cyanAccent.withOpacity(0.2) : Colors.transparent,
                                      borderRadius: BorderRadius.circular(8),
                                      border: lampiranMode == 'APPEND' ? Border.all(color: Colors.cyanAccent) : null,
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(Icons.link_rounded, size: 16, color: lampiranMode == 'APPEND' ? Colors.cyanAccent : Colors.white60),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Tambahkan ke LA yang Ada (${availableLaList.length})',
                                          style: TextStyle(
                                            color: lampiranMode == 'APPEND' ? Colors.cyanAccent : Colors.white60,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: InkWell(
                                  onTap: () {
                                    setDialogState(() {
                                      lampiranMode = 'NEW';
                                      noteController.text = 'Lampiran penggabungan dari Invoice: $sourceInvoiceListStr';
                                    });
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 9),
                                    decoration: BoxDecoration(
                                      color: lampiranMode == 'NEW' ? Colors.cyanAccent.withOpacity(0.2) : Colors.transparent,
                                      borderRadius: BorderRadius.circular(8),
                                      border: lampiranMode == 'NEW' ? Border.all(color: Colors.cyanAccent) : null,
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(Icons.add_circle_outline_rounded, size: 16, color: lampiranMode == 'NEW' ? Colors.cyanAccent : Colors.white60),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Buat Invoice LA Baru',
                                          style: TextStyle(
                                            color: lampiranMode == 'NEW' ? Colors.cyanAccent : Colors.white60,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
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
                        const SizedBox(height: 14),
                      ],

                      // Info Header
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                const SizedBox(
                                  width: 140,
                                  child: Text('Pelanggan:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                ),
                                Expanded(
                                  child: Text(
                                    storeName.isNotEmpty ? '$storeName ($ownerName)' : ownerName,
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                const SizedBox(
                                  width: 140,
                                  child: Text('Invoice Yang Dipilih:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                ),
                                Expanded(
                                  child: Text(
                                    '${selectedList.length} Invoice ($sourceInvoiceListStr)',
                                    style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                            if (lampiranMode == 'APPEND' && targetLa != null) ...[
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  const SizedBox(
                                    width: 140,
                                    child: Text('Invoice Tergabung:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                  ),
                                  Expanded(
                                    child: Text(
                                      '${combinedSourceIds.length} Invoice (#${combinedSourceIds.join(', #')})',
                                      style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Mode specifics
                      if (lampiranMode == 'APPEND' && availableLaList.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.cyanAccent.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.cyanAccent.withOpacity(0.3)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.link_rounded, color: Colors.cyanAccent, size: 16),
                                  SizedBox(width: 8),
                                  Text(
                                    'Pilih Invoice Lampiran Tujuan:',
                                    style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              DropdownButtonFormField<String>(
                                value: selectedTargetLaNo,
                                dropdownColor: const Color(0xFF0F172A),
                                style: const TextStyle(color: Colors.white, fontSize: 13),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFF0F172A),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                ),
                                items: availableLaList.map((la) {
                                  final cleanNo = la.invoiceNo.toString().replaceAll('#', '').trim();
                                  final itemCount = la.items.length;
                                  final kg = la.items.fold(0.0, (s, i) => s + i.weightKg).toStringAsFixed(1);
                                  return DropdownMenuItem<String>(
                                    value: cleanNo,
                                    child: Text(
                                      '#$cleanNo (Saat ini: $itemCount item, $kg Kg)',
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    setDialogState(() {
                                      selectedTargetLaNo = val;
                                      final tgt = getTargetLa();
                                      final ex = tgt != null ? _firebaseService.getResolvedSourceInvoices(tgt) : <String>[];
                                      final comb = {...ex, ...selectedList.map((t) => t.invoiceNo.toString().replaceAll('#', '').trim())}.toList();
                                      noteController.text = 'Lampiran penggabungan dari Invoice: #${comb.join(', #')}';
                                    });
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ] else ...[
                        // Counter Auto & Custom LA
                        FutureBuilder<String>(
                          future: _firebaseService.peekNextInvoiceNo(type: 'LA'),
                          builder: (context, snapshot) {
                            final autoLaNo = snapshot.data ?? 'LA1';
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.cyanAccent.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: Colors.cyanAccent.withOpacity(0.3)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.auto_awesome_rounded, color: Colors.cyanAccent, size: 16),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Nomor Invoice Lampiran Berikutnya: $autoLaNo',
                                        style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 13),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    controller: customLaController,
                                    style: const TextStyle(color: Colors.white, fontSize: 13),
                                    decoration: InputDecoration(
                                      labelText: 'No. Invoice LA Custom (Opsional - default: $autoLaNo)',
                                      labelStyle: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12),
                                      hintText: 'Biarkan kosong untuk otomatis $autoLaNo',
                                      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                      isDense: true,
                                      filled: true,
                                      fillColor: const Color(0xFF0F172A),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Aggregated Table Items
                      Text(
                        lampiranMode == 'APPEND'
                            ? 'Pratinjau Total Barang Gabungan di #${selectedTargetLaNo ?? "LA"}:'
                            : 'Rincian Total Barang Gabungan:',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 220),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: SingleChildScrollView(
                          child: Table(
                            columnWidths: const {
                              0: FlexColumnWidth(0.5),
                              1: FlexColumnWidth(2.5),
                              2: FlexColumnWidth(1.0),
                              3: FlexColumnWidth(1.0),
                              4: FlexColumnWidth(1.2),
                            },
                            children: [
                              const TableRow(
                                decoration: BoxDecoration(
                                  color: Color(0xFF1E293B),
                                  border: Border(bottom: BorderSide(color: Color(0xFF334155))),
                                ),
                                children: [
                                  Padding(padding: EdgeInsets.all(8), child: Text('No', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 11), textAlign: TextAlign.center)),
                                  Padding(padding: EdgeInsets.all(8), child: Text('Nama Barang', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 11))),
                                  Padding(padding: EdgeInsets.all(8), child: Text('Total Qty', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 11), textAlign: TextAlign.center)),
                                  Padding(padding: EdgeInsets.all(8), child: Text('Total Karton', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 11), textAlign: TextAlign.center)),
                                  Padding(padding: EdgeInsets.all(8), child: Text('Total Kg', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 11), textAlign: TextAlign.right)),
                                ],
                              ),
                              ...displayItems.asMap().entries.map((entry) {
                                final idx = entry.key;
                                final item = entry.value;
                                Product? p = prodMap[item.productName.toLowerCase().trim()] ??
                                    prodCodeMap[item.productId.toLowerCase().trim()] ??
                                    prodIdMap[item.productId];
                                final isi = p?.isiKarton ?? 0;
                                final ktn = (isi > 0 && item.qty > 0) ? (item.qty / isi) : 0.0;
                                final ktnStr = (isi > 0 && item.qty > 0)
                                    ? ((ktn % 1 == 0 ? ktn.toInt().toString() : ktn.toStringAsFixed(1)) + ' Ktn')
                                    : '-';

                                return TableRow(
                                  decoration: BoxDecoration(
                                    border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.04))),
                                  ),
                                  children: [
                                    Padding(padding: const EdgeInsets.all(8), child: Text('${idx + 1}', style: const TextStyle(color: Colors.white70, fontSize: 11), textAlign: TextAlign.center)),
                                    Padding(padding: const EdgeInsets.all(8), child: Text(item.productName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12))),
                                    Padding(padding: const EdgeInsets.all(8), child: Text(item.qty.toStringAsFixed(0), style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12), textAlign: TextAlign.center)),
                                    Padding(padding: const EdgeInsets.all(8), child: Text(ktnStr, style: const TextStyle(color: Colors.white70, fontSize: 11), textAlign: TextAlign.center)),
                                    Padding(padding: const EdgeInsets.all(8), child: Text('${item.weightKg.toStringAsFixed(2)} Kg', style: const TextStyle(color: Colors.white, fontSize: 11), textAlign: TextAlign.right)),
                                  ],
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Total Karton & Total Kg summary
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Total: ${displayItems.length} Jenis Barang ($displayTotalKartonStr)', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                            Text('Total Berat: ${displayTotalKg.toStringAsFixed(2)} Kg', style: const TextStyle(color: Colors.cyanAccent, fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Catatan Form
                      TextFormField(
                        controller: noteController,
                        maxLines: 2,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        decoration: InputDecoration(
                          labelText: 'Catatan Keterangan Lampiran',
                          labelStyle: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12),
                          filled: true,
                          fillColor: const Color(0xFF0F172A),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Batal', style: TextStyle(color: Colors.white70)),
                ),
                ElevatedButton.icon(
                  onPressed: isSaving
                      ? null
                      : () async {
                          setDialogState(() => isSaving = true);
                          try {
                            if (lampiranMode == 'APPEND') {
                              final tgt = getTargetLa();
                              if (tgt == null) throw Exception("Invoice Lampiran tujuan belum dipilih.");
                              await trProvider.addTransactionsToExistingLampiran(
                                targetLaInvoiceNo: tgt.invoiceNo.toString(),
                                newSourceTransactions: selectedList,
                                customNote: noteController.text.trim().isNotEmpty ? noteController.text.trim() : null,
                              );
                              if (mounted) {
                                setState(() {
                                  _selectedInvoiceNos.clear();
                                });
                                Navigator.pop(ctx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('🎉 Berhasil menambahkan invoice ke Invoice Lampiran #${tgt.invoiceNo}!'),
                                    backgroundColor: Colors.teal,
                                  ),
                                );
                              }
                            } else {
                              final userName = authProvider.currentUser?.name ?? authProvider.currentUser?.username ?? 'Admin';
                              await trProvider.createMergedLampiranTransaction(
                                sourceTransactions: selectedList,
                                customerId: firstTr.customerId,
                                customerName: firstTr.customerName,
                                aliasName: firstTr.aliasName,
                                deliveryDate: chosenDeliveryDate,
                                city: firstTr.city,
                                province: firstTr.province,
                                country: firstTr.country,
                                note: noteController.text.trim(),
                                createdBy: userName,
                                customLaNo: customLaController.text.trim().isNotEmpty ? customLaController.text.trim() : null,
                              );

                              if (mounted) {
                                setState(() {
                                  _selectedInvoiceNos.clear();
                                });
                                Navigator.pop(ctx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('🎉 Berhasil membuat Invoice Lampiran (LA)!'),
                                    backgroundColor: Colors.teal,
                                  ),
                                );
                              }
                            }
                          } catch (e) {
                            setDialogState(() => isSaving = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Gagal memproses Invoice Lampiran: $e'), backgroundColor: Colors.redAccent),
                              );
                            }
                          }
                        },
                  icon: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                        )
                      : Icon(
                          lampiranMode == 'APPEND' ? Icons.link_rounded : Icons.check_circle_rounded,
                          size: 16,
                          color: Colors.black,
                        ),
                  label: Text(
                    isSaving
                        ? 'Menyimpan Invoice...'
                        : (lampiranMode == 'APPEND'
                            ? 'Gabungkan ke #${selectedTargetLaNo ?? "LA"}'
                            : 'Simpan Invoice Lampiran'),
                    style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.cyanAccent,
                    disabledBackgroundColor: Colors.cyanAccent.withOpacity(0.5),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showManageLaSourcesDialog(model_tr.Transaction laTr) {
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final cleanLaNo = laTr.invoiceNo.toString().replaceAll('#', '').trim().toUpperCase();
    final existingSourceIds = _firebaseService.getResolvedSourceInvoices(laTr);

    // Find candidate invoices of the same customer not already linked to an LA
    final candidateInvoices = trProvider.transactions.where((t) {
      final tClean = t.invoiceNo.toString().replaceAll('#', '').trim().toUpperCase();
      final isLa = t.isLampiran || tClean.startsWith('LA') || t.sourceInvoices.isNotEmpty;
      if (isLa) return false;
      if (existingSourceIds.contains(tClean)) return false;
      if (t.lampiranInvoiceNo.isNotEmpty && t.lampiranInvoiceNo.toUpperCase() != cleanLaNo) return false;

      // Match customer
      if (t.customerId.isNotEmpty && laTr.customerId.isNotEmpty) {
        return t.customerId == laTr.customerId;
      }
      return t.customerName.toLowerCase().trim() == laTr.customerName.toLowerCase().trim();
    }).toList();

    if (candidateInvoices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Tidak ada invoice tambahan lain yang tersedia untuk ${laTr.aliasName.isNotEmpty ? laTr.aliasName : laTr.customerName}.'),
          backgroundColor: Colors.orangeAccent,
        ),
      );
      return;
    }

    final Set<String> toAddNos = {};

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.purpleAccent.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.playlist_add_rounded, color: Colors.purpleAccent, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Kelola / Tambah Invoice ke #$cleanLaNo', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                        Text('${laTr.aliasName.isNotEmpty ? laTr.aliasName : laTr.customerName}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 600,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Text(
                        'Invoice asal saat ini (${existingSourceIds.length}): #${existingSourceIds.join(', #')}',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('Pilih Invoice yang Ingin Ditambahkan ke Lampiran Ini:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 8),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 250),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: candidateInvoices.length,
                        separatorBuilder: (_, __) => const Divider(color: Color(0xFF334155), height: 1),
                        itemBuilder: (context, idx) {
                          final cand = candidateInvoices[idx];
                          final candNo = cand.invoiceNo.toString().replaceAll('#', '').trim();
                          final isChecked = toAddNos.contains(candNo);
                          final totalKg = cand.items.fold(0.0, (s, i) => s + i.weightKg);

                          return CheckboxListTile(
                            value: isChecked,
                            activeColor: Colors.cyanAccent,
                            checkColor: Colors.black,
                            title: Row(
                              children: [
                                Text('#$candNo', style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 13)),
                                const SizedBox(width: 8),
                                Text(DateFormat('dd-MM-yyyy').format(cand.date), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                const Spacer(),
                                Text('${cand.items.length} item (${totalKg.toStringAsFixed(2)} Kg)', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                              ],
                            ),
                            subtitle: Text(
                              cand.items.map((i) => '${i.qty.toInt()}x ${i.productName}').join(', '),
                              style: const TextStyle(color: Colors.white38, fontSize: 11),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onChanged: (val) {
                              setDialogState(() {
                                if (val == true) {
                                  toAddNos.add(candNo);
                                } else {
                                  toAddNos.remove(candNo);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Batal', style: TextStyle(color: Colors.white70)),
                ),
                ElevatedButton.icon(
                  onPressed: toAddNos.isEmpty
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          final selectedToAdd = candidateInvoices.where((t) => toAddNos.contains(t.invoiceNo.toString().replaceAll('#', '').trim())).toList();
                          _showCreateLampiranDialog(selectedToAdd, initialTargetLa: laTr);
                        },
                  icon: const Icon(Icons.link_rounded, size: 16),
                  label: Text('Lanjutkan Gabung (${toAddNos.length})'),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.cyanAccent, foregroundColor: Colors.black),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // Print or Download invoice with date options dialog
  void _showPrintDialog(model_tr.Transaction tr, {bool isDownload = false}) {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    int selectedOption = 1; // 1 = Tanggal di Awal, 2 = Input Tanggal Kirim Baru
    DateTime chosenDate = tr.deliveryDate ?? tr.date;

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Text(
                isDownload ? 'Download Invoice #${tr.invoiceNo}' : 'Cetak Invoice #${tr.invoiceNo}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Pilih opsi tanggal pengiriman untuk dicetak pada invoice PDF:',
                    style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  RadioListTile<int>(
                    title: Text(
                      'Gunakan Tanggal Awal (${tr.deliveryDate != null ? DateFormat('dd-MM-yyyy').format(tr.deliveryDate!) : '-'})',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    value: 1,
                    groupValue: selectedOption,
                    activeColor: const Color(0xFF38BDF8),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() {
                          selectedOption = val;
                        });
                      }
                    },
                  ),
                  RadioListTile<int>(
                    title: const Text(
                      'Input Tanggal Kirim Baru',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    value: 2,
                    groupValue: selectedOption,
                    activeColor: const Color(0xFF38BDF8),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() {
                          selectedOption = val;
                        });
                      }
                    },
                  ),
                  if (selectedOption == 2) ...[
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.only(left: 16.0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Tanggal Kirim: ${DateFormat('dd MMMM yyyy').format(chosenDate)}',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                          ),
                          ElevatedButton.icon(
                            onPressed: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: chosenDate,
                                firstDate: DateTime(2025),
                                lastDate: DateTime(2030),
                              );
                              if (picked != null) {
                                setDialogState(() {
                                  chosenDate = picked;
                                });
                              }
                            },
                            icon: const Icon(Icons.date_range_rounded, size: 14, color: Colors.white),
                            label: const Text('Pilih', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0284C7),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Batal', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 13)),
                ),
                if (authProvider.currentUser?.isDeveloper == true && !isDownload)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                    icon: const Icon(Icons.podcasts_rounded, size: 16, color: Colors.white),
                    label: const Text(
                      '📡 Cetak ke Kantor',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    onPressed: () async {
                      Navigator.pop(context);
                      await _sendRemotePrintToOffice(
                        tr,
                        chosenDeliveryDate: chosenDate,
                        optionType: selectedOption == 2 ? 'TANGGAL_BARU' : 'TANGGAL_AWAL',
                      );
                    },
                  ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  ),
                  icon: Icon(
                    isDownload ? Icons.download_rounded : Icons.picture_as_pdf_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                  label: Text(
                    isDownload ? 'Download PDF' : 'Cetak PDF',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  onPressed: () async {
                    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
                    Navigator.pop(context);

                    try {
                      model_tr.Transaction toPrint = tr;

                      if (selectedOption == 2) {
                        // 1. Update the delivery date in the database
                        await trProvider.updateDeliveryDate(tr.invoiceNo, chosenDate);

                        // 2. Build updated model to print with the new delivery date
                        toPrint = model_tr.Transaction(
                          invoiceNo: tr.invoiceNo,
                          customerId: tr.customerId,
                          customerName: tr.customerName,
                          aliasName: tr.aliasName,
                          date: tr.date,
                          deliveryDate: chosenDate,
                          city: tr.city,
                          province: tr.province,
                          country: tr.country,
                          items: tr.items,
                          grandTotal: tr.grandTotal,
                          note: tr.note,
                          status: tr.status,
                          statusTransfer: tr.statusTransfer,
                          transferDate: tr.transferDate,
                          erpSyncDate: tr.erpSyncDate,
                          createdBy: tr.createdBy,
                          createdAt: tr.createdAt,
                        );
                      }

                      await _handlePrintOrDownloadPdf(
                        toPrint,
                        isDownload: isDownload,
                        optionType: selectedOption == 2 ? 'TANGGAL_BARU' : 'TANGGAL_AWAL',
                        chosenDeliveryDate: chosenDate,
                      );
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(content: Text('Gagal memproses PDF: $e'), backgroundColor: Colors.redAccent),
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
    );
  }

  void _showReturnProductDialog(model_tr.Transaction tr) {
    if (tr.isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invoice #${tr.invoiceNo} sedang dikunci (LOCKED) 🔒. Buka kunci terlebih dahulu untuk melakukan retur.'),
          backgroundColor: Colors.amber[900],
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final user = Provider.of<AuthProvider>(context, listen: false).currentUser;
    if (user == null || !user.isDeveloper) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Akses Ditolak: Fitur Retur Produk hanya dapat diakses oleh role Developer.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    if (tr.status != 'DIKIRIM') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Retur Produk hanya dapat dilakukan untuk transaksi berstatus DIKIRIM (Status saat ini: ${tr.status}).'),
          backgroundColor: Colors.orangeAccent,
        ),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => ReturnTransactionDialog(transaction: tr),
    ).then((result) {
      if (result == true) {
        setState(() {});
      }
    });
  }

  Future<void> _confirmCancelReturn(model_tr.Transaction tr) async {
    if (tr.isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invoice #${tr.invoiceNo} sedang dikunci (LOCKED) 🔒. Buka kunci terlebih dahulu untuk membatalkan retur.'),
          backgroundColor: Colors.amber[900],
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final user = Provider.of<AuthProvider>(context, listen: false).currentUser;
    if (user == null || !user.isDeveloper) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Akses Ditolak: Fitur Batalkan Retur hanya dapat diakses oleh role Developer.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
            SizedBox(width: 8),
            Text('Batalkan Retur?', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          'Yakin ingin membatalkan status retur pada Nota #${tr.invoiceNo}?\n\n'
          'Potongan retur sebesar ${_rupiahFormatter.format(tr.returnAmount)} akan dihapus, '
          'tagihan kembali ke semula, dan stok barang BAGUS yang sempat dikembalikan akan dikurangi kembali.',
          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Tidak', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Batalkan Retur', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    try {
      await Provider.of<TransactionProvider>(context, listen: false).cancelTransactionReturn(tr);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Retur pada Nota #${tr.invoiceNo} berhasil dibatalkan.'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal membatalkan retur: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // Toggle Lock/Unlock Transaction
  Future<void> _prepareOdooTransfer(model_tr.Transaction tr) async {
    if (tr.status != 'DIKIRIM') {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🚫 Invoice #${tr.invoiceNo} masih berstatus ${tr.status}. Barang harus DIKIRIM penuh (100%) sebelum disiapkan ke Odoo L.O.R.A!'),
            backgroundColor: Colors.orange[800],
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    if (tr.erpSyncDate == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🚫 Invoice #${tr.invoiceNo} belum memiliki status ERP Sync! Sinkronkan/tandai ERP terlebih dahulu sebelum disiapkan ke Odoo L.O.R.A.'),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    try {
      final customerProvider = Provider.of<CustomerProvider>(context, listen: false);
      final productProvider = Provider.of<ProductProvider>(context, listen: false);

      Customer? matchedCustomer;
      try {
        matchedCustomer = customerProvider.customers.firstWhere(
          (c) => (tr.customerId.isNotEmpty && c.id.trim().toUpperCase() == tr.customerId.trim().toUpperCase()) ||
                 c.customerName.trim().toUpperCase() == tr.customerName.trim().toUpperCase() ||
                 (tr.aliasName.isNotEmpty && c.aliasName.trim().toUpperCase() == tr.aliasName.trim().toUpperCase()) ||
                 (c.aliasName.trim().toUpperCase() == tr.customerName.trim().toUpperCase()) ||
                 (tr.aliasName.isNotEmpty && c.customerName.trim().toUpperCase() == tr.aliasName.trim().toUpperCase()),
        );
      } catch (_) {}

      final ptSoCustomer = matchedCustomer?.effectiveOdooPtSo ??
          (tr.aliasName.isNotEmpty && tr.customerName.isNotEmpty
              ? '${tr.aliasName} (${tr.customerName})'
              : (tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName));

      final cvSoDelivery = matchedCustomer?.effectiveOdooCvSo ??
          (tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName);

      final storeLabel = tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName;
      final vendorRef = '$storeLabel ${tr.city}'.trim();

      double totalCartons = 0.0;
      final List<Map<String, dynamic>> itemsList = [];
      for (final item in tr.items) {
        Product? matchedProduct;
        try {
          // 1. Match by product ID first
          matchedProduct = productProvider.products.firstWhere(
            (p) => p.id.trim().toUpperCase() == item.productId.trim().toUpperCase(),
          );
        } catch (_) {
          try {
            // 2. Match by exact product name
            matchedProduct = productProvider.products.firstWhere(
              (p) => p.name.trim().toUpperCase() == item.productName.trim().toUpperCase(),
            );
          } catch (_) {
            try {
              // 3. Match by kodeInduk
              matchedProduct = productProvider.products.firstWhere(
                (p) => p.kodeInduk.trim().toUpperCase() == item.productId.trim().toUpperCase(),
              );
            } catch (_) {}
          }
        }

        // Cross-check sibling products with same kodeInduk if odooName is empty
        String effectiveOdooName = matchedProduct?.odooName.trim() ?? '';
        if (effectiveOdooName.isEmpty && matchedProduct != null && matchedProduct.kodeInduk.isNotEmpty) {
          try {
            final sibling = productProvider.products.firstWhere(
              (p) => p.kodeInduk.trim().toUpperCase() == matchedProduct!.kodeInduk.trim().toUpperCase() &&
                     p.odooName.trim().isNotEmpty,
            );
            effectiveOdooName = sibling.odooName.trim();
          } catch (_) {}
        }
        if (effectiveOdooName.isEmpty) {
          effectiveOdooName = item.productName;
        }

        double pricePoSo = (matchedProduct != null && matchedProduct.pricePoSo > 0)
            ? matchedProduct.pricePoSo
            : 0.0;
        if (pricePoSo <= 0 && matchedProduct != null && matchedProduct.kodeInduk.isNotEmpty) {
          try {
            final sibling = productProvider.products.firstWhere(
              (p) => p.kodeInduk.trim().toUpperCase() == matchedProduct!.kodeInduk.trim().toUpperCase() &&
                     p.pricePoSo > 0,
            );
            pricePoSo = sibling.pricePoSo;
          } catch (_) {}
        }
        if (pricePoSo <= 0) {
          pricePoSo = item.price;
        }

        final double priceSalePrePpn = double.parse((item.price / 1.11).toStringAsFixed(2));

        final int isiKarton = matchedProduct?.isiKarton ?? 0;
        final double qtyCtn = (isiKarton > 0 && item.qty > 0)
            ? (item.qty / isiKarton)
            : 0.0;
        totalCartons += qtyCtn;

        itemsList.add({
          'productName': item.productName,
          'odooProductName': effectiveOdooName,
          'productId': item.productId,
          'kodeInduk': matchedProduct?.kodeInduk ?? item.productId,
          'isiKarton': isiKarton,
          'quantityPack': item.qty,
          'quantityCarton': double.parse(qtyCtn.toStringAsFixed(2)),
          'priceUnit': item.price,
          'pricePoSo': pricePoSo,
          'priceSalePrePpn': priceSalePrePpn,
          'discountPercent': item.discountPercent,
          'isBonus': item.isBonus,
          'subtotal': item.subtotal,
        });
      }

      final payload = {
        'source': 'LUCIFAX_PFS',
        'invoiceNo': tr.invoiceNo,
        'customerName': tr.customerName,
        'customerAlias': tr.aliasName,
        'city': tr.city,
        'province': tr.province,
        'vendorRef': vendorRef,
        'ptSoCustomer': ptSoCustomer,
        'cvSoDelivery': cvSoDelivery,
        'date': DateFormat('dd-MM-yyyy').format(tr.date),
        'grandTotal': tr.grandTotal,
        'grandTotalCarton': double.parse(totalCartons.toStringAsFixed(1)),
        'timestamp': DateTime.now().toIso8601String(),
        'items': itemsList,
      };

      final payloadJson = jsonEncode(payload);

      // Copy payload to clipboard for instant pasting / extension reading
      await Clipboard.setData(ClipboardData(text: 'LUCIFAX_ODOO_PAYLOAD:$payloadJson'));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.rocket_launch_rounded, color: Colors.amberAccent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '🎉 Data Invoice #${tr.invoiceNo} ($storeLabel) siap diisi ke Odoo!\nBuka tab Odoo dan klik tombol Auto-Fill.',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF7C3AED),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal menyiapkan data Odoo: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

Future<void> _toggleTransactionLock(model_tr.Transaction tr) async {
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final willLock = !tr.isLocked;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(
              willLock ? Icons.lock_outline_rounded : Icons.lock_open_rounded,
              color: willLock ? Colors.amberAccent : Colors.greenAccent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                willLock ? 'Kunci Invoice #${tr.invoiceNo}?' : 'Buka Kunci #${tr.invoiceNo}?',
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          willLock
              ? 'Invoice #${tr.invoiceNo} (${tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName}) akan dikunci dan disembunyikan dari daftar utama (hanya tampil pada filter "STATUS: TERKUNCI"). Status pengiriman, pembayaran, ERP, edit, dan hapus tidak dapat diubah.'
              : 'Invoice #${tr.invoiceNo} (${tr.aliasName.isNotEmpty ? tr.aliasName : tr.customerName}) akan dibuka kuncinya dan kembali muncul di daftar transaksi aktif.',
          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: willLock ? Colors.amber[800] : const Color(0xFF0284C7),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              willLock ? 'Ya, Kunci Invoice 🔒' : 'Ya, Buka Kunci 🔓',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await trProvider.toggleTransactionLock(tr.invoiceNo, willLock);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                willLock
                    ? 'Invoice #${tr.invoiceNo} berhasil dikunci (LOCKED) 🔒'
                    : 'Kunci Invoice #${tr.invoiceNo} berhasil dibuka (UNLOCKED) 🔓',
              ),
              backgroundColor: willLock ? Colors.amber[900] : Colors.teal,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Gagal mengubah status kunci: $e'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }
  }

  void _deleteTransaction(dynamic invoiceNo) {
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final isDabActive = trProvider.isDabModeActive;
    final tr = trProvider.transactions.where((t) => t.invoiceNo.toString() == invoiceNo.toString()).firstOrNull;
    if (tr != null && tr.isLocked && !isDabActive) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invoice #$invoiceNo sedang dikunci (LOCKED) 🔒. Buka kunci terlebih dahulu untuk menghapus.'),
          backgroundColor: Colors.amber[900],
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        bool isDeleting = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return PopScope(
              canPop: !isDeleting,
              child: AlertDialog(
                backgroundColor: const Color(0xFF1E293B),
                title: Row(
                  children: [
                    Text('Hapus Transaksi #$invoiceNo?', style: const TextStyle(color: Colors.white)),
                    if (isDabActive) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.amber.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: Colors.amberAccent),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.shield_rounded, color: Colors.amberAccent, size: 12),
                            SizedBox(width: 4),
                            Text('DAB MODE', style: TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Apakah Anda yakin ingin menghapus transaksi ini? Tindakan ini tidak dapat dibatalkan.',
                      style: TextStyle(color: Color(0xFF94A3B8)),
                    ),
                    if (isDabActive) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF78350F).withOpacity(0.35),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amberAccent.withOpacity(0.6)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 18),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Mode DAB Aktif: Data faktur & piutang akan dihapus MURNI tanpa mengembalikan barang ke stok fisik gudang.',
                                style: TextStyle(color: Color(0xFFFDE68A), fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (isDeleting) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.redAccent.withOpacity(0.4)),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.redAccent),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Sedang menghapus Transaksi #$invoiceNo... Mohon tunggu dan jangan tutup halaman.',
                                style: const TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: isDeleting ? null : () => Navigator.pop(dialogContext),
                    child: Text(
                      'Batal',
                      style: TextStyle(
                        color: isDeleting ? Colors.white24 : Colors.white70,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.redAccent,
                      disabledBackgroundColor: Colors.redAccent.withOpacity(0.5),
                    ),
                    onPressed: isDeleting
                        ? null
                        : () async {
                            setDialogState(() => isDeleting = true);
                            try {
                              final trProvider = Provider.of<TransactionProvider>(context, listen: false);
                              await trProvider.deleteTransaction(invoiceNo);
                              if (dialogContext.mounted) {
                                Navigator.pop(dialogContext);
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Transaksi #$invoiceNo berhasil dihapus${isDabActive ? ' (Bypass Stok DAB)' : ''}.'),
                                    backgroundColor: Colors.redAccent,
                                  ),
                                );
                              }
                            } catch (e) {
                              if (dialogContext.mounted) {
                                setDialogState(() => isDeleting = false);
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Gagal menghapus Transaksi #$invoiceNo: $e'),
                                    backgroundColor: Colors.red[800],
                                  ),
                                );
                              }
                            }
                          },
                    child: isDeleting
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              ),
                              SizedBox(width: 8),
                              Text('Menghapus...', style: TextStyle(color: Colors.white)),
                            ],
                          )
                        : const Text('Hapus', style: TextStyle(color: Colors.white)),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final trProvider = Provider.of<TransactionProvider>(context);
    final masterCustomers = Provider.of<CustomerProvider>(context).customers;
    final user = Provider.of<AuthProvider>(context, listen: false).currentUser;
    final createdBy = user?.uid ?? 'system';
    final isKacab = user?.isKacab ?? false;
    final isDeveloper = user?.isDeveloper ?? false;

    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final Set<String> allProductsSet = {};
    for (var p in productProvider.products) {
      if (p.name.trim().isNotEmpty) allProductsSet.add(p.name.trim());
    }
    for (var tr in trProvider.transactions) {
      for (var item in tr.items) {
        if (item.productName.trim().isNotEmpty) allProductsSet.add(item.productName.trim());
      }
    }
    final allProductsList = allProductsSet.toList()..sort();

    // Apply local queries, month filter, and status filter
    final filteredTransactions = trProvider.transactions.where((tr) {
      // 0. Lock Filter:
      // If _statusFilter is "LOCKED", show ONLY locked transactions.
      // If _statusFilter is anything else, HIDE locked transactions.
      if (_statusFilter == "LOCKED") {
        if (!tr.isLocked) return false;
      } else {
        if (tr.isLocked) return false;
      }

      // 1. Month Filter
      if (_monthFilter != "SEMUA") {
        if (_statusFilter == "ERP_SYNC") {
          final erpMonth = tr.erpSyncDate != null ? DateFormat('MM-yyyy').format(tr.erpSyncDate!) : null;
          final delivMonth = DateFormat('MM-yyyy').format(tr.deliveryDate ?? tr.date);
          if (erpMonth != _monthFilter && delivMonth != _monthFilter) return false;
        } else {
          final effectiveDate = tr.deliveryDate ?? tr.date;
          final effectiveMonth = DateFormat('MM-yyyy').format(effectiveDate);
          if (effectiveMonth != _monthFilter) return false;
        }
      }

      // 2. Status & Type Filter
      if (_statusFilter != "SEMUA" && _statusFilter != "LOCKED") {
        if (_statusFilter == "TYPE_PO") {
          final inv = tr.invoiceNo.toUpperCase().replaceAll('#', '').trim();
          if (inv.startsWith('SA') || inv.startsWith('LA')) return false;
        } else if (_statusFilter == "TYPE_SA") {
          final inv = tr.invoiceNo.toUpperCase().replaceAll('#', '').trim();
          if (!inv.startsWith('SA')) return false;
        } else if (_statusFilter == "TYPE_LA") {
          final inv = tr.invoiceNo.toUpperCase().replaceAll('#', '').trim();
          if (!inv.startsWith('LA')) return false;
        } else if (_statusFilter == "DIKIRIM" || _statusFilter == "PARSIAL" || _statusFilter == "PENDING") {
          if (tr.status != _statusFilter) return false;
        } else if (_statusFilter == "DIPINDAH") {
          final isMoved = tr.status == 'DIPINDAH' ||
              tr.note.startsWith('DIPINDAH') ||
              tr.movedToInvoice.isNotEmpty ||
              tr.movedItems.isNotEmpty ||
              tr.grandTotal <= 0;
          if (!isMoved) return false;
        } else if (_statusFilter == "DICICIL") {
          final isMoved = tr.status == 'DIPINDAH' ||
              tr.note.startsWith('DIPINDAH') ||
              tr.movedToInvoice.isNotEmpty ||
              tr.movedItems.isNotEmpty ||
              tr.grandTotal <= 0;
          if (isMoved) return false;
          final recProv = Provider.of<ReceivableProvider>(context, listen: false);
          final invClean = tr.invoiceNo.toString().replaceAll('#', '').trim();
          Receivable? r;
          try {
            r = recProv.receivables.firstWhere((item) => item.noInvoice == invClean);
          } catch (_) {}
          if (r == null || !r.isPartiallyPaid) return false;
        } else if (_statusFilter == "UNPAID") {
          final isMoved = tr.status == 'DIPINDAH' ||
              tr.note.startsWith('DIPINDAH') ||
              tr.movedToInvoice.isNotEmpty ||
              tr.movedItems.isNotEmpty ||
              tr.grandTotal <= 0;
          if (isMoved) return false;
          final recProv = Provider.of<ReceivableProvider>(context, listen: false);
          final invClean = tr.invoiceNo.toString().replaceAll('#', '').trim();
          Receivable? r;
          try {
            r = recProv.receivables.firstWhere((item) => item.noInvoice == invClean);
          } catch (_) {}
          if (tr.statusTransfer == 'PAID' || (r != null && (r.isLunas || r.isPartiallyPaid))) return false;
        } else if (_statusFilter == "PAID") {
          final isMoved = tr.status == 'DIPINDAH' ||
              tr.note.startsWith('DIPINDAH') ||
              tr.movedToInvoice.isNotEmpty ||
              tr.movedItems.isNotEmpty ||
              tr.grandTotal <= 0;
          if (isMoved) return false;
          if (tr.statusTransfer != 'PAID') return false;
        } else if (_statusFilter == "ERP_SYNC") {
          if (tr.erpSyncDate == null) return false;
        } else if (_statusFilter == "ERP_NOT_SYNC") {
          final isMoved = tr.status == 'DIPINDAH' ||
              tr.note.startsWith('DIPINDAH') ||
              tr.movedToInvoice.isNotEmpty ||
              tr.movedItems.isNotEmpty ||
              tr.grandTotal <= 0;
          if (isMoved) return false;
          if (tr.erpSyncDate != null) return false;
        }
      }

      // 3. Product Filter
      if (_productFilter != "SEMUA") {
        final targetProd = _productFilter.toLowerCase().trim();
        final hasProduct = tr.items.any((item) {
          final pId = item.productId.toLowerCase().trim();
          final pName = item.productName.toLowerCase().trim();
          return pId == targetProd || pName == targetProd || pName.contains(targetProd);
        });
        if (!hasProduct) return false;
      }

      // 4. Text Search Query
      if (_searchQuery.isNotEmpty) {
        final query = _searchQuery.toLowerCase().trim();
        final cleanQuery = query.replaceAll('#', '').trim();

        final invStr = tr.invoiceNo.toString().toLowerCase();
        final matchInvoice = invStr.contains(query) || (cleanQuery.isNotEmpty && invStr.contains(cleanQuery));
        final matchAlias = tr.aliasName.toLowerCase().contains(query);
        final matchCust = tr.customerName.toLowerCase().contains(query);
        final matchDisplay = '${tr.customerName} (${tr.aliasName})'.toLowerCase().contains(query) ||
                             '${tr.aliasName} (${tr.customerName})'.toLowerCase().contains(query);
        final matchNote = tr.note.toLowerCase().contains(query);
        final matchItems = tr.items.any((item) => 
          item.productName.toLowerCase().contains(query) || 
          item.productId.toLowerCase().contains(query)
        );
        final matchDate = DateFormat('dd-MM-yyyy').format(tr.date).contains(query) ||
            (tr.deliveryDate != null && DateFormat('dd-MM-yyyy').format(tr.deliveryDate!).contains(query)) ||
            (tr.transferDate != null && DateFormat('dd-MM-yyyy').format(tr.transferDate!).contains(query)) ||
            (tr.erpSyncDate != null && DateFormat('dd-MM-yyyy').format(tr.erpSyncDate!).contains(query));

        return matchInvoice || matchAlias || matchCust || matchDisplay || matchNote || matchItems || matchDate;
      }

      return true;
    }).toList();

    // Calculate Barang summary for transactions matching active month, status & search filters
    final Map<String, Map<String, dynamic>> shippedProductsMap = {};
    double totalShippedQty = 0.0;
    double totalShippedKg = 0.0;
    double totalShippedRp = 0.0;

    final deliveredTransactionsInScope = filteredTransactions;

    for (var tr in deliveredTransactionsInScope) {
      for (var item in tr.items) {
        final key = item.productId.isNotEmpty ? item.productId : item.productName;
        if (!shippedProductsMap.containsKey(key)) {
          shippedProductsMap[key] = {
            'productId': item.productId,
            'productName': item.productName,
            'totalQty': 0.0,
            'totalKg': 0.0,
            'totalRp': 0.0,
            'invoiceCount': 0,
          };
        }
        shippedProductsMap[key]!['totalQty'] = (shippedProductsMap[key]!['totalQty'] as double) + item.qty;
        shippedProductsMap[key]!['totalKg'] = (shippedProductsMap[key]!['totalKg'] as double) + item.weightKg;
        shippedProductsMap[key]!['totalRp'] = (shippedProductsMap[key]!['totalRp'] as double) + item.subtotal;
        shippedProductsMap[key]!['invoiceCount'] = (shippedProductsMap[key]!['invoiceCount'] as int) + 1;

        totalShippedQty += item.qty;
        totalShippedKg += item.weightKg;
        totalShippedRp += item.subtotal;
      }
    }

    final shippedProductsList = shippedProductsMap.values.toList();
    shippedProductsList.sort((a, b) => (b['totalQty'] as double).compareTo(a['totalQty'] as double));

    // Sort transactions:
    // 1. If active search query, prioritize exact / prefix invoice match (e.g. SA15, LA1, SA)
    // 2. Primary: createdAt descending (newest created invoices always at the top of Page 1)
    // 3. Fallback 1: date descending
    // 4. Fallback 2: invoiceNo descending
    filteredTransactions.sort((a, b) {
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase().trim().replaceAll('#', '');
        if (q.isNotEmpty) {
          final aInv = a.invoiceNo.toLowerCase().replaceAll('#', '').trim();
          final bInv = b.invoiceNo.toLowerCase().replaceAll('#', '').trim();
          final aExact = aInv == q;
          final bExact = bInv == q;
          if (aExact && !bExact) return -1;
          if (!aExact && bExact) return 1;

          final aPrefix = aInv.startsWith(q);
          final bPrefix = bInv.startsWith(q);
          if (aPrefix && !bPrefix) return -1;
          if (!aPrefix && bPrefix) return 1;
        }
      }

      // Primary: createdAt descending (Waktu pembuatan terbaru selalu di atas)
      final createdComp = b.createdAt.compareTo(a.createdAt);
      if (createdComp != 0) return createdComp;

      // Fallback 1: date descending
      final dateComp = b.date.compareTo(a.date);
      if (dateComp != 0) return dateComp;

      // Fallback 2: invoiceNo descending
      return b.invoiceNo.compareTo(a.invoiceNo);
    });

    // Calculate Pagination Slice
    final totalItems = filteredTransactions.length;
    final totalPages = (totalItems / _rowsPerPage).ceil().clamp(1, 99999);
    if (_currentPage > totalPages) {
      _currentPage = totalPages;
    }

    final startIndex = (_currentPage - 1) * _rowsPerPage;
    final endIndex = (startIndex + _rowsPerPage).clamp(0, totalItems);
    final paginatedTransactions = filteredTransactions.sublist(
      startIndex.clamp(0, totalItems),
      endIndex,
    );

    // Build relations between LA invoices and their child source invoices
    final Map<String, String> childToLaMap = {};
    final Map<String, List<String>> laToChildrenMap = {};
    for (var t in trProvider.transactions) {
      final isLa = t.isLampiran ||
          t.invoiceNo.toString().toUpperCase().replaceAll('#', '').trim().startsWith('LA') ||
          t.sourceInvoices.isNotEmpty;
      if (isLa) {
        final sources = _firebaseService.getResolvedSourceInvoices(t);
        final cleanLaNo = t.invoiceNo.toString().replaceAll('#', '').trim();
        laToChildrenMap[cleanLaNo] = sources;
        for (var s in sources) {
          childToLaMap[s] = cleanLaNo;
        }
      }
    }

    final isMobile = MediaQuery.of(context).size.width < 900;
    final double ctrlHeight = isMobile ? 36.0 : 44.0;
    final double ctrlFontSize = isMobile ? 11.0 : 12.0;

    final searchField = TextField(
      controller: _searchController,
      style: const TextStyle(color: Colors.white, fontSize: 13),
      decoration: InputDecoration(
        hintText: 'Cari invoice, pelanggan, tanggal (dd-mm-yyyy), catatan...',
        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 18),
        suffixIcon: _searchController.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear_rounded, color: Color(0xFF94A3B8), size: 18),
                tooltip: 'Hapus Pencarian',
                onPressed: () {
                  _searchController.clear();
                  setState(() {
                    _searchQuery = '';
                    _currentPage = 1;
                  });
                },
              )
            : null,
        filled: true,
        fillColor: const Color(0xFF1E293B),
        contentPadding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 14, vertical: isMobile ? 8 : 12),
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.08)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.08)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 1.5),
        ),
      ),
      onChanged: (val) {
        if (_debounce?.isActive ?? false) _debounce!.cancel();
        _debounce = Timer(const Duration(milliseconds: 300), () {
          setState(() {
            _searchQuery = val;
            _currentPage = 1;
          });
        });
      },
    );

    final filterChipsRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Month / Periode Picker Filter Button
        InkWell(
          onTap: () async {
            final picked = await _showMonthYearPicker(context, _monthFilter);
            if (picked != null) {
              setState(() {
                _monthFilter = picked;
                _currentPage = 1;
              });
            }
          },
          borderRadius: BorderRadius.circular(12),
          child: Container(
            height: ctrlHeight,
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _monthFilter != "SEMUA" ? const Color(0xFF38BDF8) : Colors.transparent,
                width: _monthFilter != "SEMUA" ? 1.5 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.calendar_month_rounded,
                  color: _monthFilter != "SEMUA" ? const Color(0xFF38BDF8) : const Color(0xFF64748B),
                  size: isMobile ? 14 : 16,
                ),
                SizedBox(width: isMobile ? 6 : 8),
                Text(
                  _monthFilter == "SEMUA" ? "SEMUA BULAN" : _monthFilter,
                  style: TextStyle(
                    color: _monthFilter != "SEMUA" ? const Color(0xFF38BDF8) : Colors.white,
                    fontSize: ctrlFontSize,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.arrow_drop_down_rounded,
                  color: _monthFilter != "SEMUA" ? const Color(0xFF38BDF8) : const Color(0xFF64748B),
                  size: isMobile ? 16 : 18,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),

        // Status Filter Dropdown
        Container(
          width: isMobile ? 150 : 175,
          height: ctrlHeight,
          padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _statusFilter != "SEMUA" ? const Color(0xFF38BDF8) : Colors.transparent),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _statusFilter,
              dropdownColor: const Color(0xFF1E293B),
              isExpanded: true,
              style: TextStyle(color: Colors.white, fontSize: ctrlFontSize, fontWeight: FontWeight.bold),
              items: const [
                DropdownMenuItem(value: "SEMUA", child: Text("SEMUA STATUS / TIPE", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "TYPE_PO", child: Text("TIPE: PENJUALAN (PO)", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "TYPE_SA", child: Text("TIPE: SAMPLE (SA)", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "TYPE_LA", child: Text("TIPE: LAMPIRAN (LA)", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "DIKIRIM", child: Text("KIRIM: DIKIRIM", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "PARSIAL", child: Text("KIRIM: PARSIAL (SEBAGIAN)", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "PENDING", child: Text("KIRIM: PENDING", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "DIPINDAH", child: Text("STATUS: DIPINDAH", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "UNPAID", child: Text("BAYAR: UNPAID", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "DICICIL", child: Text("BAYAR: DICICIL", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "PAID", child: Text("BAYAR: PAID", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "ERP_SYNC", child: Text("ERP: SUDAH SYNC", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "ERP_NOT_SYNC", child: Text("ERP: BELUM SYNC", overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: "LOCKED", child: Text("STATUS: TERKUNCI (LOCKED)", overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (val) {
                if (val != null) {
                  setState(() {
                    _statusFilter = val;
                    _currentPage = 1;
                  });
                }
              },
            ),
          ),
        ),
        const SizedBox(width: 8),

        // Product Filter Selector (Searchable Dropdown)
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _showSearchableProductFilterDialog(allProductsList),
          child: Container(
            width: isMobile ? 155 : 185,
            height: ctrlHeight,
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _productFilter != "SEMUA" ? const Color(0xFF38BDF8) : Colors.transparent),
            ),
            child: Row(
              children: [
                Icon(Icons.shopping_bag_outlined, color: _productFilter != "SEMUA" ? const Color(0xFF38BDF8) : const Color(0xFF64748B), size: isMobile ? 14 : 16),
                SizedBox(width: isMobile ? 4 : 6),
                Expanded(
                  child: Text(
                    _productFilter == "SEMUA" ? "SEMUA PRODUK" : _productFilter,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _productFilter != "SEMUA" ? const Color(0xFF38BDF8) : Colors.white,
                      fontSize: ctrlFontSize,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (_productFilter != "SEMUA")
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _productFilter = "SEMUA";
                        _currentPage = 1;
                      });
                    },
                    child: const Icon(Icons.close_rounded, color: Colors.white70, size: 16),
                  )
                else
                  const Icon(Icons.arrow_drop_down_rounded, color: Colors.white70, size: 20),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),

        // Toggle Barang Keluar Summary Button
        SizedBox(
          height: ctrlHeight,
          width: ctrlHeight,
          child: IconButton(
            tooltip: _showRightSummaryPanel ? 'Sembunyikan Total Barang Keluar' : 'Tampilkan Total Barang Keluar',
            style: IconButton.styleFrom(
              backgroundColor: ((isMobile && _mobileActiveTab == 1) || (!isMobile && _showRightSummaryPanel))
                  ? const Color(0xFF38BDF8).withOpacity(0.2)
                  : const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              side: BorderSide(
                color: ((isMobile && _mobileActiveTab == 1) || (!isMobile && _showRightSummaryPanel))
                    ? const Color(0xFF38BDF8)
                    : Colors.transparent,
              ),
            ),
            icon: Icon(
              Icons.inventory_2_rounded,
              color: ((isMobile && _mobileActiveTab == 1) || (!isMobile && _showRightSummaryPanel))
                  ? const Color(0xFF38BDF8)
                  : const Color(0xFF94A3B8),
              size: isMobile ? 17 : 20,
            ),
            onPressed: () {
              setState(() {
                if (isMobile) {
                  _mobileActiveTab = (_mobileActiveTab == 0 ? 1 : 0);
                  _showRightSummaryPanel = true;
                } else {
                  _showRightSummaryPanel = !_showRightSummaryPanel;
                }
              });
            },
          ),
        ),
        if (_monthFilter != "SEMUA" || _statusFilter != "SEMUA" || _productFilter != "SEMUA") ...[
          const SizedBox(width: 8),
          InkWell(
            onTap: () {
              setState(() {
                _monthFilter = "SEMUA";
                _statusFilter = "SEMUA";
                _productFilter = "SEMUA";
                _currentPage = 1;
              });
            },
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: ctrlHeight,
              padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444).withOpacity(0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.filter_alt_off_rounded, color: const Color(0xFFF87171), size: isMobile ? 14 : 16),
                  const SizedBox(width: 6),
                  Text(
                    'Reset Filter',
                    style: TextStyle(color: const Color(0xFFF87171), fontSize: ctrlFontSize, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );

    final actionButtonsRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Grafik Pengiriman Tahunan (Status DIKIRIM) Button - Icon Only
        SizedBox(
          height: ctrlHeight,
          width: ctrlHeight,
          child: Tooltip(
            message: 'Grafik Tahunan',
            child: ElevatedButton(
              onPressed: () {
                int yr = 2026;
                if (_monthFilter != "SEMUA") {
                  final parts = _monthFilter.split('-');
                  if (parts.length == 2) {
                    yr = int.tryParse(parts[1]) ?? yr;
                  }
                }
                YearlyShipmentChartDialog.show(context, initialYear: yr);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6366F1),
                padding: EdgeInsets.zero,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Icon(Icons.bar_chart_rounded, color: Colors.white, size: isMobile ? 17 : 20),
            ),
          ),
        ),
        if (isDeveloper) ...[
          const SizedBox(width: 8),
          // Kirim WA List ERP Button (Developer Only) - Icon Only
          SizedBox(
            height: ctrlHeight,
            width: ctrlHeight,
            child: Tooltip(
              message: 'Kirim WA List ERP',
              child: ElevatedButton(
                onPressed: () => _showShareWhatsappErpModal(context, trProvider.transactions),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  padding: EdgeInsets.zero,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Icon(Icons.mark_chat_read_rounded, color: Colors.white, size: isMobile ? 17 : 20),
              ),
            ),
          ),
        ],
        if (!isKacab) ...[
          const SizedBox(width: 8),
          // Scan Chat WA PO Button (Admin & Developer) - Label: Scan PO
          SizedBox(
            height: ctrlHeight,
            child: ElevatedButton.icon(
              onPressed: () => showAiChatOrderDialog(context),
              icon: Icon(Icons.auto_awesome_rounded, color: Colors.white, size: isMobile ? 14 : 16),
              label: Text('Scan PO', style: TextStyle(color: Colors.white, fontSize: ctrlFontSize, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 12, vertical: 0),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
        const SizedBox(width: 8),
        // Tombol Daftar RO (Repeat Order & Customer Delay Monitoring)
        SizedBox(
          height: ctrlHeight,
          child: ElevatedButton.icon(
            onPressed: () {
              final customers = Provider.of<CustomerProvider>(context, listen: false).customers;
              RepeatOrderDialog.show(
                context,
                allTransactions: trProvider.transactions,
                allCustomers: customers,
                initialMonthFilter: _monthFilter,
              );
            },
            icon: Icon(Icons.published_with_changes_rounded, color: Colors.white, size: isMobile ? 14 : 16),
            label: Text('Daftar RO', style: TextStyle(color: Colors.white, fontSize: ctrlFontSize, fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 12, vertical: 0),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
        if (!isKacab) ...[
          const SizedBox(width: 8),
          // Import Excel Button
          SizedBox(
            height: ctrlHeight,
            child: ElevatedButton.icon(
              onPressed: () => _importTransactionsFromExcel(createdBy),
              icon: Icon(Icons.file_upload_rounded, color: Colors.white, size: isMobile ? 14 : 16),
              label: Text('Import Excel', style: TextStyle(color: Colors.white, fontSize: ctrlFontSize, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal[700],
                padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 12, vertical: 0),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ],
    );

    final mainTableWidget = Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
                      child: trProvider.isLoading
                          ? const Center(child: CircularProgressIndicator())
                          : filteredTransactions.isEmpty
                              ? const Center(
                                  child: Text(
                                    'Tidak ada histori transaksi ditemukan.',
                                    style: TextStyle(color: Color(0xFF64748B)),
                                  ),
                                )
                              : Column(
                                  children: [
                                    if (isDeveloper && _selectedInvoiceNos.isNotEmpty) ...[
                                      Builder(
                                        builder: (context) {
                                          final selectedTrList = trProvider.transactions
                                              .where((t) => _selectedInvoiceNos.contains(t.invoiceNo.toString()))
                                              .toList();

                                          // Determine distinct customers for LA eligibility
                                          final Set<String> distinctCustomerKeys = {};
                                          for (var t in selectedTrList) {
                                            final cInfo = _resolveCustomerDisplay(t, masterCustomers);
                                            final key = (cInfo['firstLine'] != null && cInfo['firstLine'] != '-')
                                                ? cInfo['firstLine']!.trim().toUpperCase()
                                                : (t.aliasName.isNotEmpty ? t.aliasName.trim().toUpperCase() : t.customerName.trim().toUpperCase());
                                            distinctCustomerKeys.add(key);
                                          }
                                          final bool isSameCustomer = distinctCustomerKeys.length == 1;
                                          final bool hasLaSelected = selectedTrList.any((t) {
                                            final tClean = t.invoiceNo.toString().replaceAll('#', '').trim();
                                            return t.isLampiran || tClean.toUpperCase().startsWith('LA') || laToChildrenMap.containsKey(tClean);
                                          });
                                          final bool canCreateOrMergeLa = isSameCustomer && !hasLaSelected;

                                          // Compute quick summary for toolbar
                                          final productProvider = Provider.of<ProductProvider>(context, listen: false);
                                          final loadingSummary = VehicleLoadingService.calculateLoadingSummary(
                                            transactions: selectedTrList,
                                            products: productProvider.products,
                                          );

                                          final String toolbarLabel = isSameCustomer
                                              ? '📌 ${_selectedInvoiceNos.length} Invoice Terpilih (${distinctCustomerKeys.isNotEmpty ? distinctCustomerKeys.first : "-"}) | ${loadingSummary.grandTotalKartonStr}'
                                              : '🚚 ${_selectedInvoiceNos.length} Invoice Terpilih (${distinctCustomerKeys.length} Toko) | Estimasi Muatan: ${loadingSummary.grandTotalKartonStr} (${loadingSummary.grandTotalWeightKg.toStringAsFixed(1)} kg)';

                                          return Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                            margin: const EdgeInsets.only(bottom: 10),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF0284C7).withOpacity(0.18),
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(color: Colors.cyanAccent.withOpacity(0.5)),
                                            ),
                                            child: LayoutBuilder(
                                              builder: (context, constraints) {
                                                final bool isNarrow = constraints.maxWidth < 650;
                                                if (isNarrow) {
                                                  return Column(
                                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          const Icon(Icons.fact_check_rounded, color: Colors.cyanAccent, size: 18),
                                                          const SizedBox(width: 8),
                                                          Expanded(
                                                            child: Text(
                                                              toolbarLabel,
                                                              style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12),
                                                              maxLines: 2,
                                                              overflow: TextOverflow.ellipsis,
                                                            ),
                                                          ),
                                                          const SizedBox(width: 6),
                                                          InkWell(
                                                            onTap: () {
                                                              setState(() {
                                                                _selectedInvoiceNos.clear();
                                                              });
                                                            },
                                                            child: Container(
                                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                              decoration: BoxDecoration(
                                                                borderRadius: BorderRadius.circular(6),
                                                                border: Border.all(color: Colors.white38),
                                                              ),
                                                              child: const Text('Batal', style: TextStyle(color: Colors.white70, fontSize: 11)),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                      const SizedBox(height: 8),
                                                      Row(
                                                        children: [
                                                          Expanded(
                                                            child: ElevatedButton.icon(
                                                              onPressed: () {
                                                                _showVehicleLoadingDialog(selectedTrList);
                                                              },
                                                              icon: const Icon(Icons.local_shipping_rounded, size: 14, color: Colors.black),
                                                              label: const Text('Skim Muatan', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 10)),
                                                              style: ElevatedButton.styleFrom(
                                                                backgroundColor: const Color(0xFF10B981),
                                                                padding: const EdgeInsets.symmetric(vertical: 8),
                                                              ),
                                                            ),
                                                          ),
                                                          const SizedBox(width: 6),
                                                          Expanded(
                                                            child: ElevatedButton.icon(
                                                              onPressed: () {
                                                                _showErpSkimDialog(selectedTrList);
                                                              },
                                                              icon: const Icon(Icons.analytics_rounded, size: 14, color: Colors.black),
                                                              label: const Text('Skim ERP', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 10)),
                                                              style: ElevatedButton.styleFrom(
                                                                backgroundColor: Colors.amberAccent,
                                                                padding: const EdgeInsets.symmetric(vertical: 8),
                                                              ),
                                                            ),
                                                          ),
                                                          const SizedBox(width: 6),
                                                          Expanded(
                                                            child: ElevatedButton.icon(
                                                              onPressed: canCreateOrMergeLa
                                                                  ? () {
                                                                      _showCreateLampiranDialog(selectedTrList);
                                                                    }
                                                                  : null,
                                                              icon: Icon(Icons.description_rounded, size: 14, color: canCreateOrMergeLa ? Colors.black : Colors.white38),
                                                              label: Text(
                                                                'Buat LA',
                                                                style: TextStyle(
                                                                  color: canCreateOrMergeLa ? Colors.black : Colors.white38,
                                                                  fontWeight: FontWeight.bold,
                                                                  fontSize: 10,
                                                                ),
                                                              ),
                                                              style: ElevatedButton.styleFrom(
                                                                backgroundColor: canCreateOrMergeLa ? Colors.cyanAccent : const Color(0xFF334155),
                                                                padding: const EdgeInsets.symmetric(vertical: 8),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                  );
                                                }

                                                // Desktop view
                                                return Row(
                                                  children: [
                                                    const Icon(Icons.fact_check_rounded, color: Colors.cyanAccent, size: 20),
                                                    const SizedBox(width: 8),
                                                    Expanded(
                                                      child: Text(
                                                        toolbarLabel,
                                                        style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 13),
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    OutlinedButton(
                                                      onPressed: () {
                                                        setState(() {
                                                          _selectedInvoiceNos.clear();
                                                        });
                                                      },
                                                      style: OutlinedButton.styleFrom(
                                                        side: const BorderSide(color: Colors.white38),
                                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                                      ),
                                                      child: const Text('Batal', style: TextStyle(color: Colors.white70, fontSize: 12)),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    // Skim Muatan Kendaraan button — always available
                                                    ElevatedButton.icon(
                                                      onPressed: () {
                                                        _showVehicleLoadingDialog(selectedTrList);
                                                      },
                                                      icon: const Icon(Icons.local_shipping_rounded, size: 16, color: Colors.black),
                                                      label: const Text('Skim Muatan', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12)),
                                                      style: ElevatedButton.styleFrom(
                                                        backgroundColor: const Color(0xFF10B981),
                                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    // Skim ERP button
                                                    ElevatedButton.icon(
                                                      onPressed: () {
                                                        _showErpSkimDialog(selectedTrList);
                                                      },
                                                      icon: const Icon(Icons.analytics_rounded, size: 16, color: Colors.black),
                                                      label: const Text('Skim ERP', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12)),
                                                      style: ElevatedButton.styleFrom(
                                                        backgroundColor: Colors.amberAccent,
                                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    // Buat LA button — only enabled if same customer
                                                    ElevatedButton.icon(
                                                      onPressed: canCreateOrMergeLa
                                                          ? () {
                                                              _showCreateLampiranDialog(selectedTrList);
                                                            }
                                                          : null,
                                                      icon: Icon(Icons.description_rounded, size: 16, color: canCreateOrMergeLa ? Colors.black : Colors.white38),
                                                      label: Text(
                                                        'Buat / Gabung LA',
                                                        style: TextStyle(
                                                          color: canCreateOrMergeLa ? Colors.black : Colors.white38,
                                                          fontWeight: FontWeight.bold,
                                                          fontSize: 12,
                                                        ),
                                                      ),
                                                      style: ElevatedButton.styleFrom(
                                                        backgroundColor: canCreateOrMergeLa ? Colors.cyanAccent : const Color(0xFF334155),
                                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                                      ),
                                                    ),
                                                  ],
                                                );
                                              },
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                    Expanded(
                                      child: SingleChildScrollView(
                                        scrollDirection: Axis.vertical,
                                        child: SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: DataTable(
                                            columnSpacing: 16,
                                            horizontalMargin: 12,
                                            headingRowHeight: 48,
                                            dataRowMinHeight: 60,
                                            dataRowMaxHeight: 66,
                                            headingRowColor: MaterialStateProperty.all(const Color(0xFF0F172A)),
                                            headingTextStyle: const TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12),
                                            columns: [
                                              if (isDeveloper)
                                                DataColumn(
                                                  label: Center(
                                                    child: PopupMenuButton<String>(
                                                      tooltip: 'Pilih Centang Khusus Skim ERP / Semua',
                                                      offset: const Offset(0, 36),
                                                      color: const Color(0xFF1E293B),
                                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                                      child: Row(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: const [
                                                          Text('PILIH', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12)),
                                                          SizedBox(width: 2),
                                                          Icon(Icons.arrow_drop_down, color: Color(0xFF94A3B8), size: 16),
                                                        ],
                                                      ),
                                                      onSelected: (action) {
                                                        setState(() {
                                                          if (action == 'clear_all') {
                                                            _selectedInvoiceNos.clear();
                                                            return;
                                                          }
                                                          _selectedInvoiceNos.clear();
                                                          for (var tr in filteredTransactions) {
                                                            final trClean = tr.invoiceNo.toString().replaceAll('#', '').trim();
                                                            final bool isThisLa = tr.isLampiran ||
                                                                trClean.toUpperCase().startsWith('LA') ||
                                                                laToChildrenMap.containsKey(trClean);
                                                            final String linkedLaNo = tr.lampiranInvoiceNo.isNotEmpty
                                                                ? tr.lampiranInvoiceNo.replaceAll('#', '').trim()
                                                                : (childToLaMap[trClean] ?? '');
                                                            final bool isMoved = tr.status == 'DIPINDAH' ||
                                                                tr.note.startsWith('DIPINDAH') ||
                                                                tr.movedToInvoice.isNotEmpty ||
                                                                tr.movedItems.isNotEmpty ||
                                                                (!isThisLa && tr.grandTotal <= 0);
                                                            final bool canSelect = linkedLaNo.isEmpty && !isMoved;
                                                            if (!canSelect || tr.isLocked) continue;

                                                            if (action == 'select_all_filtered') {
                                                              _selectedInvoiceNos.add(tr.invoiceNo.toString());
                                                            } else if (action == 'select_belum_erp_filtered') {
                                                              final bool isBelumErp = tr.erpSyncDate == null && !isMoved;
                                                              if (isBelumErp) {
                                                                _selectedInvoiceNos.add(tr.invoiceNo.toString());
                                                              }
                                                            } else if (action == 'select_pending_filtered') {
                                                              if (tr.status == 'PENDING' || tr.status == 'PARSIAL') {
                                                                _selectedInvoiceNos.add(tr.invoiceNo.toString());
                                                              }
                                                            }
                                                          }
                                                        });
                                                      },
                                                      itemBuilder: (ctx) => [
                                                        const PopupMenuItem(
                                                          value: 'select_all_filtered',
                                                          child: Row(
                                                            children: [
                                                              Icon(Icons.select_all_rounded, color: Colors.lightBlueAccent, size: 16),
                                                              SizedBox(width: 8),
                                                              Text('Centang Semua (Data Tampil)', style: TextStyle(color: Colors.white, fontSize: 12)),
                                                            ],
                                                          ),
                                                        ),
                                                        const PopupMenuItem(
                                                          value: 'select_belum_erp_filtered',
                                                          child: Row(
                                                            children: [
                                                              Icon(Icons.fact_check_rounded, color: Colors.amberAccent, size: 16),
                                                              SizedBox(width: 8),
                                                              Text('Centang Semua Belum ERP', style: TextStyle(color: Colors.white, fontSize: 12)),
                                                            ],
                                                          ),
                                                        ),
                                                        const PopupMenuItem(
                                                          value: 'select_pending_filtered',
                                                          child: Row(
                                                            children: [
                                                              Icon(Icons.local_shipping_outlined, color: Colors.orangeAccent, size: 16),
                                                              SizedBox(width: 8),
                                                              Text('Centang Semua Belum Dikirim (Pending)', style: TextStyle(color: Colors.white, fontSize: 12)),
                                                            ],
                                                          ),
                                                        ),
                                                        const PopupMenuItem(
                                                          value: 'clear_all',
                                                          child: Row(
                                                            children: [
                                                              Icon(Icons.clear_rounded, color: Colors.redAccent, size: 16),
                                                              SizedBox(width: 8),
                                                              Text('Hapus Semua Pilihan', style: TextStyle(color: Colors.white70, fontSize: 12)),
                                                            ],
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              const DataColumn(label: Text('INVOICE')),
                                              const DataColumn(label: Text('TANGGAL')),
                                              const DataColumn(label: Text('PELANGGAN')),
                                              const DataColumn(label: Text('KOTA')),
                                              const DataColumn(label: Text('TOTAL BERAT'), numeric: true),
                                              const DataColumn(label: Text('GRAND TOTAL'), numeric: true),
                                              const DataColumn(label: Center(child: Text('STATUS BARANG'))),
                                              const DataColumn(label: Center(child: Text('STATUS BAYAR'))),
                                              const DataColumn(label: Center(child: Text('STATUS ERP'))),
                                              const DataColumn(label: Center(child: Text('AKSI'))),
                                            ],
                                            rows: paginatedTransactions.map((tr) {
                                              // Calculate total weight in kg across items
                                              final totalKg = tr.items.fold(0.0, (sum, item) => sum + item.weightKg);

                                              final isSelected = _selectedInvoiceNos.contains(tr.invoiceNo.toString());

                                              final trClean = tr.invoiceNo.toString().replaceAll('#', '').trim();
                                              final bool isThisLa = tr.isLampiran ||
                                                  trClean.toUpperCase().startsWith('LA') ||
                                                  laToChildrenMap.containsKey(trClean);
                                              final String linkedLaNo = tr.lampiranInvoiceNo.isNotEmpty
                                                  ? tr.lampiranInvoiceNo.replaceAll('#', '').trim()
                                                  : (childToLaMap[trClean] ?? '');

                                              // Allow cross-customer selection for Vehicle Loading (Skim Muatan) & Skim ERP
                                              // Block child invoices already bundled into an LA and moved (DIPINDAH) invoices
                                              final bool isMoved = tr.status == 'DIPINDAH' ||
                                                  tr.note.startsWith('DIPINDAH') ||
                                                  tr.movedToInvoice.isNotEmpty ||
                                                  tr.movedItems.isNotEmpty ||
                                                  (!isThisLa && tr.grandTotal <= 0);
                                              final bool canSelect = linkedLaNo.isEmpty && !isMoved;
                                              final bool isBelumErp = tr.erpSyncDate == null && !isMoved;

                                              final String selectTooltip = isMoved
                                                  ? 'Invoice berstatus DIPINDAH tidak dapat dipilih'
                                                  : (isThisLa
                                                  ? (isBelumErp
                                                      ? 'Centang Invoice Lampiran (Belum ERP) untuk Skim ERP'
                                                      : (tr.erpSyncDate != null
                                                          ? "Invoice Lampiran sudah ERP (${DateFormat('dd-MM-yyyy').format(tr.erpSyncDate!)})"
                                                          : "Invoice Lampiran (${tr.status})"))
                                                  : (linkedLaNo.isNotEmpty
                                                      ? 'Invoice sudah digabung ke #$linkedLaNo'
                                                      : (isBelumErp
                                                          ? 'Centang untuk Skim ERP / Skim Muatan / LA (Belum ERP)'
                                                          : (tr.erpSyncDate != null
                                                              ? "Invoice sudah ERP (${DateFormat('dd-MM-yyyy').format(tr.erpSyncDate!)})"
                                                              : "Invoice status: ${tr.status}"))));

                                              return DataRow(
                                                selected: isSelected,
                                                cells: [
                                                  if (isDeveloper)
                                                    DataCell(
                                                      Center(
                                                        child: Tooltip(
                                                          message: selectTooltip,
                                                          child: Checkbox(
                                                            value: isSelected,
                                                            activeColor: Colors.cyanAccent,
                                                            checkColor: Colors.black,
                                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                                            onChanged: canSelect
                                                                ? (val) {
                                                                    setState(() {
                                                                      if (val == true) {
                                                                        _selectedInvoiceNos.add(tr.invoiceNo.toString());
                                                                      } else {
                                                                        _selectedInvoiceNos.remove(tr.invoiceNo.toString());
                                                                      }
                                                                    });
                                                                  }
                                                                : null,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  DataCell(
                                                    Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        Text(
                                                          '#${tr.invoiceNo}',
                                                          style: TextStyle(
                                                            color: tr.isLocked ? Colors.amberAccent : const Color(0xFF38BDF8),
                                                            fontWeight: FontWeight.bold,
                                                            fontSize: 13,
                                                            decoration: TextDecoration.underline,
                                                          ),
                                                        ),
                                                        if (isThisLa) ...[
                                                          const SizedBox(width: 4),
                                                          Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                            decoration: BoxDecoration(
                                                              color: Colors.purpleAccent.withOpacity(0.2),
                                                              borderRadius: BorderRadius.circular(4),
                                                              border: Border.all(color: Colors.purpleAccent, width: 0.6),
                                                            ),
                                                            child: const Text('LA', style: TextStyle(color: Colors.purpleAccent, fontSize: 9, fontWeight: FontWeight.bold)),
                                                          ),
                                                        ],
                                                        if (linkedLaNo.isNotEmpty) ...[
                                                          const SizedBox(width: 4),
                                                          Tooltip(
                                                            message: 'Tergabung dalam Invoice Lampiran #$linkedLaNo',
                                                            child: Container(
                                                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                              decoration: BoxDecoration(
                                                                color: Colors.cyanAccent.withOpacity(0.15),
                                                                borderRadius: BorderRadius.circular(4),
                                                                border: Border.all(color: Colors.cyanAccent.withOpacity(0.8), width: 0.6),
                                                              ),
                                                              child: Text(
                                                                '[#$linkedLaNo]',
                                                                style: const TextStyle(color: Colors.cyanAccent, fontSize: 9, fontWeight: FontWeight.bold),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                        if (tr.isLocked) ...[
                                                          const SizedBox(width: 4),
                                                          Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                            decoration: BoxDecoration(
                                                              color: Colors.amber.withOpacity(0.2),
                                                              borderRadius: BorderRadius.circular(4),
                                                              border: Border.all(color: Colors.amberAccent, width: 0.6),
                                                            ),
                                                            child: const Text('LOCK 🔒', style: TextStyle(color: Colors.amberAccent, fontSize: 9, fontWeight: FontWeight.bold)),
                                                          ),
                                                        ],
                                                        if (tr.hasReturn || tr.returnAmount > 0) ...[
                                                          const SizedBox(width: 4),
                                                          Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                                            decoration: BoxDecoration(
                                                              color: Colors.amber.withOpacity(0.2),
                                                              borderRadius: BorderRadius.circular(4),
                                                              border: Border.all(color: Colors.amberAccent, width: 0.6),
                                                            ),
                                                            child: const Text('RETUR', style: TextStyle(color: Colors.amberAccent, fontSize: 9, fontWeight: FontWeight.bold)),
                                                          ),
                                                        ],
                                                        const SizedBox(width: 4),
                                                        Icon(Icons.open_in_new_rounded, size: 12, color: tr.isLocked ? Colors.amberAccent : const Color(0xFF38BDF8)),
                                                      ],
                                                    ),
                                                    onTap: () => _showDetailDialog(tr),
                                                  ),
                                                  DataCell(
                                                    Column(
                                                      mainAxisAlignment: MainAxisAlignment.center,
                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                      children: [
                                                        Row(
                                                          mainAxisSize: MainAxisSize.min,
                                                          children: [
                                                            const Icon(Icons.calendar_today_rounded, size: 11, color: Color(0xFF94A3B8)),
                                                            const SizedBox(width: 4),
                                                            Text(
                                                              DateFormat('dd-MM-yyyy').format(tr.date),
                                                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                                            ),
                                                          ],
                                                        ),
                                                        if (tr.deliveryDate != null)
                                                          Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              const Icon(Icons.local_shipping_rounded, size: 10, color: Color(0xFF38BDF8)),
                                                              const SizedBox(width: 4),
                                                              Text(
                                                                'Kirim: ${DateFormat('dd-MM-yyyy').format(tr.deliveryDate!)}',
                                                                style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10),
                                                              ),
                                                            ],
                                                          ),
                                                      ],
                                                    ),
                                                    onTap: () => _showDetailDialog(tr),
                                                  ),
                                                  DataCell(
                                                    Builder(
                                                      builder: (context) {
                                                        final customerInfo = _resolveCustomerDisplay(tr, masterCustomers);
                                                        final firstLine = customerInfo['firstLine'] ?? '-';
                                                        final secondLine = customerInfo['secondLine'] ?? '';

                                                        return Column(
                                                          mainAxisAlignment: MainAxisAlignment.center,
                                                          crossAxisAlignment: CrossAxisAlignment.start,
                                                          children: [
                                                            Text(
                                                              firstLine,
                                                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                                              overflow: TextOverflow.ellipsis,
                                                            ),
                                                            if (secondLine.isNotEmpty)
                                                              Text(
                                                                secondLine,
                                                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                                                overflow: TextOverflow.ellipsis,
                                                              ),
                                                          ],
                                                        );
                                                      },
                                                    ),
                                                    onTap: () => _showDetailDialog(tr),
                                                  ),
                                                  DataCell(
                                                    Text(
                                                      tr.city.isNotEmpty ? tr.city.toUpperCase() : '-',
                                                      style: const TextStyle(color: Colors.white, fontSize: 12),
                                                    ),
                                                    onTap: () => _showDetailDialog(tr),
                                                  ),
                                                  DataCell(
                                                    Text(
                                                      '${totalKg.toStringAsFixed(2)} Kg',
                                                      style: const TextStyle(color: Colors.white, fontSize: 12),
                                                    ),
                                                    onTap: () => _showDetailDialog(tr),
                                                  ),
                                                  DataCell(
                                                    Column(
                                                      mainAxisAlignment: MainAxisAlignment.center,
                                                      crossAxisAlignment: CrossAxisAlignment.end,
                                                      children: [
                                                        Text(
                                                          _rupiahFormatter.format(tr.netGrandTotal),
                                                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                                        ),
                                                        if (tr.returnAmount > 0)
                                                          Text(
                                                            'Retur: -${_rupiahFormatter.format(tr.returnAmount)}',
                                                            style: const TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.bold),
                                                          ),
                                                      ],
                                                    ),
                                                    onTap: () => _showDetailDialog(tr),
                                                  ),
                                                  DataCell(
                                                    Center(
                                                      child: Builder(
                                                        builder: (context) {
                                                          int deliveredCount = 0;
                                                          final List<String> childSourceIds = isThisLa
                                                              ? (laToChildrenMap[trClean] ?? _firebaseService.getResolvedSourceInvoices(tr))
                                                              : const [];
                                                          if (isThisLa && childSourceIds.isNotEmpty) {
                                                            for (var cId in childSourceIds) {
                                                              final match = trProvider.transactions.firstWhere(
                                                                (t) => t.invoiceNo.toString().replaceAll('#', '').trim() == cId,
                                                                orElse: () => model_tr.Transaction(
                                                                  invoiceNo: '',
                                                                  customerId: '',
                                                                  customerName: '',
                                                                  aliasName: '',
                                                                  date: DateTime.now(),
                                                                  deliveryDate: null,
                                                                  city: '',
                                                                  province: '',
                                                                  country: '',
                                                                  items: [],
                                                                  grandTotal: 0,
                                                                  note: '',
                                                                  status: '',
                                                                  statusTransfer: '',
                                                                  transferDate: null,
                                                                  createdBy: '',
                                                                  createdAt: DateTime.now(),
                                                                ),
                                                              );
                                                              if (match.invoiceNo.isNotEmpty && match.status == 'DIKIRIM') {
                                                                deliveredCount++;
                                                              }
                                                            }
                                                          }

                                                          final bool isPartial = (isThisLa && tr.status != 'DIKIRIM' && deliveredCount > 0) || tr.status == 'PARSIAL';
                                                          final String displayStatus = isThisLa
                                                              ? (tr.status == 'DIKIRIM'
                                                                  ? 'DIKIRIM'
                                                                  : (childSourceIds.isNotEmpty ? 'PENDING ($deliveredCount/${childSourceIds.length})' : tr.status))
                                                              : tr.status;

                                                          final Color statusColor = tr.status == 'DIKIRIM'
                                                              ? Colors.greenAccent
                                                              : (isPartial
                                                                  ? Colors.amberAccent
                                                                  : (tr.status == 'DIPINDAH' ? Colors.purpleAccent : Colors.orangeAccent));

                                                          return Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                            decoration: BoxDecoration(
                                                              color: statusColor.withOpacity(0.15),
                                                              borderRadius: BorderRadius.circular(12),
                                                              border: Border.all(
                                                                color: statusColor,
                                                                width: 0.5,
                                                              ),
                                                            ),
                                                            child: Text(
                                                              displayStatus,
                                                              style: TextStyle(
                                                                color: statusColor,
                                                                fontSize: 10,
                                                                fontWeight: FontWeight.bold,
                                                              ),
                                                            ),
                                                          );
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                                  DataCell(
                                                    Center(
                                                      child: Builder(
                                                        builder: (context) {
                                                          final recProv = Provider.of<ReceivableProvider>(context);
                                                          final invClean = tr.invoiceNo.toString().replaceAll('#', '').trim();
                                                          Receivable? matchedRec;
                                                          try {
                                                            matchedRec = recProv.receivables.firstWhere((r) => r.noInvoice == invClean);
                                                          } catch (_) {
                                                            matchedRec = null;
                                                          }

                                                          final bool isMoved = tr.status == 'DIPINDAH' || tr.note.startsWith('DIPINDAH');
                                                          final bool isLunas = tr.statusTransfer == 'PAID' || (matchedRec != null && matchedRec.isLunas);
                                                          final bool isCicil = !isLunas && matchedRec != null && matchedRec.isPartiallyPaid;

                                                          String badgeLabel = tr.statusTransfer;
                                                          Color badgeColor = Colors.redAccent;

                                                          if (isMoved) {
                                                            badgeLabel = 'DIPINDAH';
                                                            badgeColor = Colors.purpleAccent;
                                                          } else if (isLunas) {
                                                            badgeLabel = 'PAID';
                                                            badgeColor = Colors.tealAccent;
                                                          } else if (isCicil) {
                                                            final pct = ((matchedRec.effectivePaidAmount / (matchedRec.effectiveNominal > 0 ? matchedRec.effectiveNominal : 1)) * 100).toStringAsFixed(0);
                                                            badgeLabel = 'DICICIL ($pct%)';
                                                            badgeColor = Colors.orangeAccent;
                                                          } else {
                                                            badgeLabel = 'UNPAID';
                                                            badgeColor = Colors.redAccent;
                                                          }

                                                          return Tooltip(
                                                            message: isCicil && matchedRec != null
                                                                ? 'Terbayar: ${matchedRec.effectivePaidAmount.toStringAsFixed(0)} • Sisa: ${matchedRec.remainingAmount.toStringAsFixed(0)} (Klik untuk update)'
                                                                : 'Klik untuk update pembayaran',
                                                            child: InkWell(
                                                              onTap: () => _showUpdateStatusDialog(tr),
                                                              borderRadius: BorderRadius.circular(12),
                                                              child: Container(
                                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                                decoration: BoxDecoration(
                                                                  color: badgeColor.withOpacity(0.15),
                                                                  borderRadius: BorderRadius.circular(12),
                                                                  border: Border.all(color: badgeColor, width: 0.8),
                                                                ),
                                                                child: Row(
                                                                  mainAxisSize: MainAxisSize.min,
                                                                  children: [
                                                                    Icon(
                                                                      isLunas
                                                                          ? Icons.check_circle_rounded
                                                                          : (isCicil ? Icons.timelapse_rounded : Icons.pending_rounded),
                                                                      color: badgeColor,
                                                                      size: 11,
                                                                    ),
                                                                    const SizedBox(width: 4),
                                                                    Text(
                                                                      badgeLabel,
                                                                      style: TextStyle(
                                                                        color: badgeColor,
                                                                        fontSize: 10,
                                                                        fontWeight: FontWeight.bold,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                            ),
                                                          );
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                                  DataCell(
                                                    Center(
                                                      child: Tooltip(
                                                        message: tr.status == 'DIPINDAH'
                                                            ? 'Invoice ini dipindah ke transaksi lain'
                                                            : (linkedLaNo.isNotEmpty && tr.erpSyncDate != null
                                                                ? 'Tersinkronisasi via Lampiran #$linkedLaNo'
                                                                : 'Klik untuk ubah status ERP'),
                                                        child: InkWell(
                                                          onTap: () => _showUpdateErpStatusDialog(tr),
                                                          borderRadius: BorderRadius.circular(12),
                                                          child: Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                            decoration: BoxDecoration(
                                                              color: tr.status == 'DIPINDAH'
                                                                  ? Colors.purpleAccent.withOpacity(0.15)
                                                                  : (tr.erpSyncDate != null
                                                                      ? Colors.amberAccent.withOpacity(0.15)
                                                                      : Colors.white10),
                                                              borderRadius: BorderRadius.circular(12),
                                                              border: Border.all(
                                                                color: tr.status == 'DIPINDAH'
                                                                    ? Colors.purpleAccent
                                                                    : (tr.erpSyncDate != null ? Colors.amberAccent : Colors.white24),
                                                                width: 0.5,
                                                              ),
                                                            ),
                                                            child: Text(
                                                              tr.status == 'DIPINDAH'
                                                                  ? 'DIPINDAH'
                                                                  : (tr.erpSyncDate != null
                                                                      ? "${DateFormat('dd-MM-yyyy').format(tr.erpSyncDate!)}${linkedLaNo.isNotEmpty ? ' (LA)' : ''}"
                                                                      : 'BELUM ERP'),
                                                              style: TextStyle(
                                                                color: tr.status == 'DIPINDAH'
                                                                    ? Colors.purpleAccent
                                                                    : (tr.erpSyncDate != null ? Colors.amberAccent : Colors.white54),
                                                                fontSize: 10,
                                                                fontWeight: FontWeight.bold,
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  DataCell(
                                                    Center(
                                                      child: PopupMenuButton<String>(
                                                        icon: const Icon(Icons.more_vert_rounded, color: Colors.white70, size: 18),
                                                        color: const Color(0xFF1E293B),
                                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                                        onSelected: (action) {
                                                          if (action == 'detail') {
                                                            _showDetailDialog(tr);
                                                          } else if (action == 'toggle_lock') {
                                                            _toggleTransactionLock(tr);
                                                          } else if (action == 'return_product') {
                                                            _showReturnProductDialog(tr);
                                                          } else if (action == 'cancel_return') {
                                                            _confirmCancelReturn(tr);
                                                          } else if (action == 'move_items') {
                                                            _showMoveInvoiceItemsDialog(tr);
                                                          } else if (action == 'merge_la') {
                                                            _showCreateLampiranDialog([tr]);
                                                          } else if (action == 'manage_la_sources') {
                                                            _showManageLaSourcesDialog(tr);
                                                          } else if (action == 'update_status') {
                                                            _showUnifiedUpdateStatusDialog(tr);
                                                          } else if (action == 'edit') {
                                                            _showEditTransactionDialog(tr);
                                                          } else if (action == 'print') {
                                                            _showPrintDialog(tr);
                                                          } else if (action == 'delete') {
                                                            _deleteTransaction(tr.invoiceNo);
                                                          }
                                                        },
                                                        itemBuilder: (ctx) => [
                                                          const PopupMenuItem(
                                                            value: 'detail',
                                                            child: Row(
                                                              children: [
                                                                Icon(Icons.visibility_outlined, color: Colors.cyanAccent, size: 18),
                                                                SizedBox(width: 10),
                                                                Text('Lihat Rincian Item', style: TextStyle(color: Colors.white, fontSize: 13)),
                                                              ],
                                                            ),
                                                          ),
                                                          if (!isKacab) ...[
                                                            PopupMenuItem(
                                                              value: 'toggle_lock',
                                                              child: Row(
                                                                children: [
                                                                  Icon(
                                                                    tr.isLocked ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
                                                                    color: tr.isLocked ? Colors.greenAccent : Colors.amberAccent,
                                                                    size: 18,
                                                                  ),
                                                                  const SizedBox(width: 10),
                                                                  Text(
                                                                    tr.isLocked ? 'Buka Kunci (Unlock)' : 'Kunci Invoice (Lock)',
                                                                    style: TextStyle(
                                                                      color: tr.isLocked ? Colors.greenAccent : Colors.amberAccent,
                                                                      fontSize: 13,
                                                                      fontWeight: FontWeight.bold,
                                                                    ),
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                          ],
                                                          if (tr.status == 'DIKIRIM' && isDeveloper) ...[
                                                            const PopupMenuItem(
                                                              value: 'return_product',
                                                              child: Row(
                                                                children: [
                                                                  Icon(Icons.assignment_return_rounded, color: Colors.amberAccent, size: 18),
                                                                  SizedBox(width: 10),
                                                                  Text('Retur Produk (DIKIRIM)', style: TextStyle(color: Colors.amberAccent, fontSize: 13, fontWeight: FontWeight.bold)),
                                                                ],
                                                              ),
                                                            ),
                                                          ],
                                                          if ((tr.hasReturn || tr.returnAmount > 0) && isDeveloper) ...[
                                                            const PopupMenuItem(
                                                              value: 'cancel_return',
                                                              child: Row(
                                                                children: [
                                                                  Icon(Icons.undo_rounded, color: Colors.redAccent, size: 18),
                                                                  SizedBox(width: 10),
                                                                  Text('Batalkan Retur (Cancel)', style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.bold)),
                                                                ],
                                                              ),
                                                            ),
                                                          ],
                                                          const PopupMenuItem(
                                                            value: 'print',
                                                            child: Row(
                                                              children: [
                                                                Icon(Icons.print_rounded, color: Color(0xFF38BDF8), size: 18),
                                                                SizedBox(width: 10),
                                                                Text('Cetak Invoice PDF', style: TextStyle(color: Colors.white, fontSize: 13)),
                                                              ],
                                                            ),
                                                          ),
                                                          if (!isKacab) ...[
                                                            if (!isThisLa && linkedLaNo.isEmpty) ...[
                                                              const PopupMenuItem(
                                                                value: 'merge_la',
                                                                child: Row(
                                                                  children: [
                                                                    Icon(Icons.description_rounded, color: Colors.cyanAccent, size: 18),
                                                                    SizedBox(width: 10),
                                                                    Text('Gabung ke Lampiran (LA)', style: TextStyle(color: Colors.white, fontSize: 13)),
                                                                  ],
                                                                ),
                                                              ),
                                                            ],
                                                            if (isThisLa) ...[
                                                              const PopupMenuItem(
                                                                value: 'manage_la_sources',
                                                                child: Row(
                                                                  children: [
                                                                    Icon(Icons.playlist_add_rounded, color: Colors.purpleAccent, size: 18),
                                                                    SizedBox(width: 10),
                                                                    Text('Kelola / Tambah Invoice Asal', style: TextStyle(color: Colors.white, fontSize: 13)),
                                                                  ],
                                                                ),
                                                              ),
                                                            ],
                                                            const PopupMenuItem(
                                                              value: 'move_items',
                                                              child: Row(
                                                                children: [
                                                                  Icon(Icons.swap_horiz_rounded, color: Colors.cyanAccent, size: 18),
                                                                  SizedBox(width: 10),
                                                                  Text('Pindah / Gabung Item Invoice', style: TextStyle(color: Colors.white, fontSize: 13)),
                                                                ],
                                                              ),
                                                            ),
                                                            const PopupMenuItem(
                                                              value: 'update_status',
                                                              child: Row(
                                                                children: [
                                                                  Icon(Icons.published_with_changes_rounded, color: Colors.amberAccent, size: 18),
                                                                  SizedBox(width: 10),
                                                                  Text('Update Status', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                                                ],
                                                              ),
                                                            ),
                                                            const PopupMenuItem(
                                                              value: 'edit',
                                                              child: Row(
                                                                children: [
                                                                  Icon(Icons.edit_outlined, color: Colors.orangeAccent, size: 18),
                                                                  SizedBox(width: 10),
                                                                  Text('Edit Transaksi', style: TextStyle(color: Colors.white, fontSize: 13)),
                                                                ],
                                                              ),
                                                            ),
                                                            const PopupMenuDivider(height: 8),
                                                            const PopupMenuItem(
                                                              value: 'delete',
                                                              child: Row(
                                                                children: [
                                                                  Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                                                                  SizedBox(width: 10),
                                                                  Text('Hapus Transaksi', style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.bold)),
                                                                ],
                                                              ),
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              );
                                            }).toList(),
                                          ),
                                        ),
                                      ),
                                    ),

                                     // Bottom Pagination Control Bar
                                     Container(
                                       decoration: BoxDecoration(
                                         color: const Color(0xFF0F172A),
                                         borderRadius: const BorderRadius.only(
                                           bottomLeft: Radius.circular(12),
                                           bottomRight: Radius.circular(12),
                                         ),
                                         border: Border(top: BorderSide(color: Colors.white.withOpacity(0.05))),
                                       ),
                                       child: LayoutBuilder(
                                         builder: (context, constraints) {
                                           return SingleChildScrollView(
                                             scrollDirection: Axis.horizontal,
                                             padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                                             child: ConstrainedBox(
                                               constraints: BoxConstraints(
                                                 minWidth: (constraints.maxWidth - 40).clamp(0, 99999),
                                               ),
                                               child: Row(
                                                 mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                 children: [
                                                     Text(
                                                       totalItems == 0
                                                           ? '0 transaksi'
                                                           : 'Menampilkan ${startIndex + 1}-$endIndex dari ${NumberFormat.decimalPattern('id_ID').format(totalItems)} transaksi',
                                                       style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.w500),
                                                     ),
                                                     Row(
                                                       children: [
                                                         const Text('Tampilkan:', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                                                         const SizedBox(width: 8),
                                                         DropdownButton<int>(
                                                           value: _rowsPerPage,
                                                           dropdownColor: const Color(0xFF1E293B),
                                                           style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                                           underline: const SizedBox(),
                                                           items: const [10, 25, 50, 100].map((count) {
                                                             return DropdownMenuItem<int>(
                                                               value: count,
                                                               child: Text('$count / hal'),
                                                             );
                                                           }).toList(),
                                                           onChanged: (val) {
                                                             if (val != null) {
                                                               setState(() {
                                                                 _rowsPerPage = val;
                                                                 _currentPage = 1;
                                                               });
                                                             }
                                                           },
                                                         ),
                                                         const SizedBox(width: 16),
                                                         IconButton(
                                                           icon: const Icon(Icons.first_page_rounded, size: 20),
                                                           color: _currentPage > 1 ? const Color(0xFF38BDF8) : const Color(0xFF475569),
                                                           onPressed: _currentPage > 1 ? () => setState(() => _currentPage = 1) : null,
                                                           tooltip: 'Halaman Pertama',
                                                         ),
                                                         IconButton(
                                                           icon: const Icon(Icons.chevron_left_rounded, size: 20),
                                                           color: _currentPage > 1 ? const Color(0xFF38BDF8) : const Color(0xFF475569),
                                                           onPressed: _currentPage > 1 ? () => setState(() => _currentPage--) : null,
                                                           tooltip: 'Halaman Sebelumnya',
                                                         ),
                                                         Container(
                                                           padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                                           decoration: BoxDecoration(
                                                             color: const Color(0xFF1E293B),
                                                             borderRadius: BorderRadius.circular(8),
                                                             border: Border.all(color: Colors.white.withOpacity(0.1)),
                                                           ),
                                                           child: Text(
                                                             'Hal $_currentPage dari $totalPages',
                                                             style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                                           ),
                                                         ),
                                                         IconButton(
                                                           icon: const Icon(Icons.chevron_right_rounded, size: 20),
                                                           color: _currentPage < totalPages ? const Color(0xFF38BDF8) : const Color(0xFF475569),
                                                           onPressed: _currentPage < totalPages ? () => setState(() => _currentPage++) : null,
                                                           tooltip: 'Halaman Selanjutnya',
                                                         ),
                                                         IconButton(
                                                           icon: const Icon(Icons.last_page_rounded, size: 20),
                                                           color: _currentPage < totalPages ? const Color(0xFF38BDF8) : const Color(0xFF475569),
                                                           onPressed: _currentPage < totalPages ? () => setState(() => _currentPage = totalPages) : null,
                                                           tooltip: 'Halaman Terakhir',
                                                         ),
                                                       ],
                                                     ),
                                                 ],
                                               ),
                                             ),
                                           );
                                         },
                                       ),
                                     ),
                                  ],
                                ),
    );

    final summaryPanelWidget = _buildShippedProductsPanel(
      shippedProductsList,
      totalShippedQty,
      totalShippedKg,
      totalShippedRp,
      deliveredTransactionsInScope.length,
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Padding(
        padding: EdgeInsets.all(isMobile ? 6.0 : 20.0),
        child: Column(
          children: [
            // Search Input, Filters & Action Buttons Header Area
            LayoutBuilder(
              builder: (context, constraints) {
                if (isMobile) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: 36, child: searchField),
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            filterChipsRow,
                            Container(
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              height: 20,
                              width: 1,
                              color: Colors.white24,
                            ),
                            actionButtonsRow,
                          ],
                        ),
                      ),
                    ],
                  );
                }

                // Desktop Layout: 1 baris sejajar semua (Search + Filters + Action Buttons)
                final hasReset = (_monthFilter != "SEMUA" || _statusFilter != "SEMUA" || _productFilter != "SEMUA");
                final controlsWidth = (hasReset ? 1040.0 : 930.0);

                if (constraints.maxWidth >= controlsWidth + 200) {
                  return Row(
                    children: [
                      Expanded(
                        child: searchField,
                      ),
                      const SizedBox(width: 8),
                      filterChipsRow,
                      const SizedBox(width: 8),
                      actionButtonsRow,
                    ],
                  );
                } else {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 220,
                          child: searchField,
                        ),
                        const SizedBox(width: 8),
                        filterChipsRow,
                        const SizedBox(width: 8),
                        actionButtonsRow,
                      ],
                    ),
                  );
                }
              },
            ),
            SizedBox(height: isMobile ? 6 : 12),
            if (isMobile)
              _buildMobileSegmentedTab(filteredTransactions.length),
            Expanded(
              child: isMobile
                  ? (_mobileActiveTab == 0 ? mainTableWidget : summaryPanelWidget)
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 6, child: mainTableWidget),
                        if (_showRightSummaryPanel) ...[
                          const SizedBox(width: 16),
                          Expanded(flex: 4, child: summaryPanelWidget),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileSegmentedTab(int transactionCount) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => setState(() => _mobileActiveTab = 0),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 5),
                decoration: BoxDecoration(
                  color: _mobileActiveTab == 0 ? const Color(0xFF0284C7) : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.receipt_long_rounded, size: 14, color: _mobileActiveTab == 0 ? Colors.white : const Color(0xFF94A3B8)),
                    const SizedBox(width: 5),
                    Text(
                      'Daftar Transaksi ($transactionCount)',
                      style: TextStyle(
                        color: _mobileActiveTab == 0 ? Colors.white : const Color(0xFF94A3B8),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: InkWell(
              onTap: () => setState(() => _mobileActiveTab = 1),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 5),
                decoration: BoxDecoration(
                  color: _mobileActiveTab == 1 ? const Color(0xFF0284C7) : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.inventory_2_rounded, size: 14, color: _mobileActiveTab == 1 ? Colors.white : const Color(0xFF94A3B8)),
                    const SizedBox(width: 5),
                    Text(
                      'Rincian & Target',
                      style: TextStyle(
                        color: _mobileActiveTab == 1 ? Colors.white : const Color(0xFF94A3B8),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Widget Panel Ringkasan Barang Keluar (DIKIRIM)
  Widget _buildShippedProductsPanel(
    List<Map<String, dynamic>> shippedProductsList,
    double totalShippedQty,
    double totalShippedKg,
    double totalShippedRp,
    int deliveredCount,
  ) {
    final isMobile = MediaQuery.of(context).size.width < 950;
    final filteredProducts = shippedProductsList.where((p) {
      if (_summaryProductSearch.isEmpty) return true;
      final q = _summaryProductSearch.toLowerCase().trim();
      final pName = (p['productName'] ?? '').toString().toLowerCase();
      final pId = (p['productId'] ?? '').toString().toLowerCase();
      return pName.contains(q) || pId.contains(q);
    }).toList();

    String panelTitle = _monthFilter == "SEMUA" ? 'Rincian Barang' : 'Rincian Barang ($_monthFilter)';
    if (_statusFilter != "SEMUA") {
      panelTitle += ' - $_statusFilter';
    }

    String panelSubtitle = 'Ringkasan Item Transaksi Tersaring';
    if (_productFilter != "SEMUA") {
      panelSubtitle = 'Produk: $_productFilter';
      if (_statusFilter != "SEMUA") {
        panelSubtitle += ' | Status: $_statusFilter';
      }
    } else if (_statusFilter != "SEMUA") {
      panelSubtitle = 'Ringkasan Item Status: $_statusFilter';
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Title & Close Button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.inventory_2_rounded, color: Color(0xFF38BDF8), size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            panelTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      panelSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 18),
                tooltip: 'Sembunyikan Panel',
                onPressed: () {
                  setState(() {
                    if (isMobile) {
                      _mobileActiveTab = 0;
                    }
                    _showRightSummaryPanel = false;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Metric Cards Row
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.greenAccent.withOpacity(0.2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('TOTAL BARANG', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 2),
                      Text(
                        '${NumberFormat.decimalPattern('id_ID').format(totalShippedQty.toInt())} Pcs',
                        style: const TextStyle(color: Colors.greenAccent, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${totalShippedKg.toStringAsFixed(2)} Kg',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('TOTAL NOMINAL', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 2),
                      Text(
                        _rupiahFormatter.format(totalShippedRp),
                        style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '$deliveredCount Invoice',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Target Bulanan & Pencapaian Card
          Builder(
            builder: (context) {
              final activeMonth = _monthFilter == "SEMUA"
                  ? DateFormat('MM-yyyy').format(DateTime.now())
                  : _monthFilter;

              return StreamBuilder<double>(
                stream: _firebaseService.streamMonthlyTarget(activeMonth),
                builder: (context, snapshot) {
                  final targetAmount = snapshot.data ?? 310947810.0;
                  final pct = targetAmount > 0 ? (totalShippedRp / targetAmount) * 100 : 0.0;
                  final diff = totalShippedRp - targetAmount;
                  final pctColor = pct >= 100
                      ? Colors.greenAccent
                      : (pct >= 50 ? const Color(0xFF38BDF8) : const Color(0xFFA78BFA));

                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.flag_rounded, color: Color(0xFFF59E0B), size: 14),
                                const SizedBox(width: 5),
                                Text(
                                  'TARGET BULAN ($activeMonth)',
                                  style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 10, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                            InkWell(
                              onTap: () => _showEditTargetDialog(activeMonth, targetAmount),
                              borderRadius: BorderRadius.circular(4),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B).withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.4)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.edit_rounded, color: Color(0xFFF59E0B), size: 10),
                                    SizedBox(width: 3),
                                    Text('Edit', style: TextStyle(color: Color(0xFFF59E0B), fontSize: 9.5, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _rupiahFormatter.format(targetAmount),
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                            Text(
                              '${pct.toStringAsFixed(1)}%',
                              style: TextStyle(color: pctColor, fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: (pct / 100).clamp(0.0, 1.0),
                            minHeight: 4,
                            backgroundColor: const Color(0xFF1E293B),
                            valueColor: AlwaysStoppedAnimation<Color>(pctColor),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          diff >= 0
                              ? 'Surplus ${_rupiahFormatter.format(diff)}'
                              : 'Sisa ${_rupiahFormatter.format(diff.abs())}',
                          style: TextStyle(
                            color: diff >= 0 ? Colors.greenAccent : const Color(0xFF94A3B8),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
          const SizedBox(height: 8),

          // Shortcut Lihat Grafik Pengiriman Tahunan
          InkWell(
            onTap: () {
              int yr = 2026;
              if (_monthFilter != "SEMUA") {
                final parts = _monthFilter.split('-');
                if (parts.length == 2) yr = int.tryParse(parts[1]) ?? yr;
              }
              YearlyShipmentChartDialog.show(context, initialYear: yr);
            },
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF4F46E5), Color(0xFF0284C7)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF4F46E5).withOpacity(0.25),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.insights_rounded, color: Colors.white, size: 14),
                  SizedBox(width: 6),
                  Text(
                    'Lihat Grafik Pengiriman Tahunan',
                    style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Search Field for summary
          TextField(
            style: const TextStyle(color: Colors.white, fontSize: 12),
            decoration: InputDecoration(
              hintText: 'Cari produk dalam rincian...',
              hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
              prefixIcon: const Icon(Icons.search, color: Color(0xFF64748B), size: 16),
              isDense: true,
              filled: true,
              fillColor: const Color(0xFF0F172A),
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
            ),
            onChanged: (val) {
              setState(() {
                _summaryProductSearch = val;
              });
            },
          ),
          const SizedBox(height: 10),

          // Product List Breakdown
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(8),
              ),
              child: filteredProducts.isEmpty
                  ? const Center(
                      child: Text(
                        'Tidak ada barang ditemukan pada filter ini.',
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(8),
                      itemCount: filteredProducts.length,
                      separatorBuilder: (ctx, idx) => const Divider(color: Color(0xFF1E293B), height: 1),
                      itemBuilder: (ctx, idx) {
                        final p = filteredProducts[idx];
                        final name = (p['productName'] ?? p['productId']).toString();
                        final qty = (p['totalQty'] as double).toInt();
                        final kg = (p['totalKg'] as double).toStringAsFixed(2);
                        final rp = _rupiahFormatter.format(p['totalRp']);
                        final invCount = p['invoiceCount'];

                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 12,
                                backgroundColor: const Color(0xFF38BDF8).withOpacity(0.15),
                                child: Text('${idx + 1}', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.bold)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      '$invCount nota | $kg Kg',
                                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                                    ),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${NumberFormat.decimalPattern('id_ID').format(qty)} pcs',
                                    style: const TextStyle(color: Colors.greenAccent, fontSize: 12, fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    rp,
                                    style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  // Visual helper builders
  Widget _buildDetailRow(
    String label,
    String value, {
    bool isBadge = false,
    double labelWidth = 85,
    bool compactInline = false,
  }) {
    Color badgeColor = Colors.white;
    if (value == 'PAID' || value == 'DIKIRIM') {
      badgeColor = Colors.greenAccent;
    } else if (value == 'PARSIAL') {
      badgeColor = Colors.amberAccent;
    } else if (value == 'PENDING' || value.startsWith('DICICIL')) {
      badgeColor = Colors.orangeAccent;
    } else if (value == 'DIPINDAH') {
      badgeColor = Colors.purpleAccent;
    } else {
      badgeColor = Colors.redAccent;
    }

    final Widget valueWidget = isBadge
        ? UnconstrainedBox(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: badgeColor.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: badgeColor, width: 0.5),
              ),
              child: Text(
                value,
                style: TextStyle(color: badgeColor, fontSize: 9, fontWeight: FontWeight.bold),
              ),
            ),
          )
        : Text(value, style: const TextStyle(color: Colors.white, fontSize: 12));

    if (compactInline) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(color: Color(0xFF64748B), fontSize: 11, fontWeight: FontWeight.bold)),
          const SizedBox(width: 6),
          valueWidget,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: labelWidth, child: Text(label, style: const TextStyle(color: Color(0xFF64748B), fontSize: 11, fontWeight: FontWeight.bold))),
        const SizedBox(width: 4),
        Expanded(child: valueWidget),
      ],
    );
  }

  Widget _buildDualAmountCell(
    String primaryText, {
    double? prePpnAmount,
    bool showPrePpn = false,
    bool isBold = false,
  }) {
    if (!showPrePpn || prePpnAmount == null) {
      return _buildTableCell(primaryText, align: TextAlign.right, isBold: isBold);
    }
    final preStr = 'Sblm: Rp ${NumberFormat('#,##0.##', 'id_ID').format(prePpnAmount)}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            primaryText,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              preStr,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Colors.amberAccent,
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableCell(String text, {bool isHeader = false, TextAlign align = TextAlign.left, bool isBold = false, Color? textColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Text(
        text,
        textAlign: align,
        style: TextStyle(
          color: textColor ?? (isHeader ? const Color(0xFF94A3B8) : Colors.white),
          fontSize: isHeader ? 11 : 12,
          fontWeight: isHeader 
              ? FontWeight.bold 
              : (isBold ? FontWeight.bold : FontWeight.normal),
        ),
      ),
    );
  }

  InputDecoration _buildInputDecoration({required String hint, IconData? icon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
      filled: true,
      fillColor: const Color(0xFF0F172A),
      prefixIcon: icon != null ? Icon(icon, color: const Color(0xFF38BDF8), size: 18) : null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10.0),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10.0),
        borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 1.0),
      ),
    );
  }

  // ==========================================
  // WHATSAPP SHARE ERP LIST DIALOG
  // ==========================================
  void _showShareWhatsappErpModal(BuildContext context, List<model_tr.Transaction> trList) {
    _firebaseService.seedDefaultWaContactsIfEmpty();

    // Use Provider transactions if trList is empty, ensuring invoice list is never 0 total
    final trProvider = Provider.of<TransactionProvider>(context, listen: false);
    final allTrs = trProvider.transactions.isNotEmpty ? trProvider.transactions : trList;
    
    // Sort descending for checklist display (terbaru ke terlama: #645, #644 ... #1)
    final sortedTrs = List<model_tr.Transaction>.from(allTrs);
    sortedTrs.sort((a, b) {
      final aNum = int.tryParse(a.invoiceNo.replaceAll(RegExp(r'[^0-9]'), ''));
      final bNum = int.tryParse(b.invoiceNo.replaceAll(RegExp(r'[^0-9]'), ''));
      if (aNum != null && bNum != null && aNum != bNum) {
        return bNum.compareTo(aNum); // Descending: nomor besar/baru ke kecil/lama
      }
      final invCmp = b.invoiceNo.compareTo(a.invoiceNo);
      if (invCmp != 0) return invCmp;
      return b.createdAt.compareTo(a.createdAt);
    });
    final initialTrs = sortedTrs;

    WaContact? selectedContact;
    final phoneCtrl = TextEditingController();
    String selectedGreeting = 'siang';
    DateTime selectedDate = DateTime.now();
    
    // Default selection: empty by default so it doesn't automatically dump all invoices
    final Set<String> selectedInvoiceNos = <String>{};
    final customMessageCtrl = TextEditingController();
    String searchInvoiceQuery = '';
    bool userEditedMessage = false;

    String cleanPhone(String raw) {
      String digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.startsWith('0')) {
        digits = '62${digits.substring(1)}';
      }
      return digits;
    }

    String formatIndoDate(DateTime dt) {
      final months = [
        'Januari', 'Februari', 'Maret', 'April', 'Mei',
        'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'
      ];
      return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
    }

    String getStoreName(model_tr.Transaction tr) {
      if (tr.aliasName.trim().isNotEmpty) return tr.aliasName.trim();
      if (tr.customerName.trim().isNotEmpty) return tr.customerName.trim();
      return 'TOKO';
    }

    int getWeekOfMonth(DateTime dt) {
      final firstDayOfMonth = DateTime(dt.year, dt.month, 1);
      final firstDayOffset = firstDayOfMonth.weekday % 7; // Sunday = 0
      return ((dt.day - 1 + firstDayOffset) ~/ 7) + 1;
    }

    String getMonthName(int month) {
      final months = [
        'Januari', 'Februari', 'Maret', 'April', 'Mei',
        'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'
      ];
      return months[month - 1];
    }

    String formatNominal(double amount) {
      return NumberFormat('#,###', 'id').format(amount.round()).replaceAll(',', '.');
    }

    // Build sapaan header line from contact template or greeting
    String buildSapaanHeader(String greeting, WaContact? contact) {
      if (contact != null && contact.template.trim().isNotEmpty) {
        String rawTemplate = contact.template.trim();
        if (rawTemplate.toLowerCase().contains('untuk list erp')) {
          rawTemplate = rawTemplate.split(RegExp(r'untuk list erp', caseSensitive: false))[0].trim();
        }
        return rawTemplate.isEmpty ? '${greeting.trim()} ${contact.name.trim()}' : rawTemplate;
      } else if (contact != null && contact.name.trim().isNotEmpty) {
        final greet = (contact.templateFormat == 'kacab' && (greeting.trim().isEmpty || greeting.trim() == 'siang'))
            ? 'Assalammualaikum'
            : (greeting.trim().isNotEmpty ? greeting.trim() : 'siang');
        return '$greet ${contact.name.trim()}';
      } else {
        return greeting.trim().isNotEmpty ? greeting.trim() : 'siang';
      }
    }

    // Format Admin ERP (Bu Silvi) — format lama
    String generateAdminErpText(String greeting, WaContact? contact, DateTime dt, List<model_tr.Transaction> items) {
      final dateStr = formatIndoDate(dt);
      final countStr = '${items.length} invoice';
      final buffer = StringBuffer();

      buffer.writeln(buildSapaanHeader(greeting, contact));
      buffer.writeln('untuk list erp hari ini $dateStr ada : $countStr');

      for (int i = 0; i < items.length; i++) {
        final tr = items[i];
        final invClean = tr.invoiceNo.toString().replaceAll('#', '');
        final storeName = getStoreName(tr);
        buffer.writeln('${i + 1}. $storeName ($invClean)');
      }

      buffer.write('Terimakasih');
      return buffer.toString();
    }

    // Format Kacab (Pak Joko) — format baru dengan nominal
    String generateKacabText(String greeting, WaContact contact, DateTime dt, List<model_tr.Transaction> items, double grandTotalErp) {
      final weekNum = getWeekOfMonth(dt);
      final monthName = getMonthName(dt.month);
      final dateStr = formatIndoDate(dt);
      final buffer = StringBuffer();

      // 1. Sapaan
      buffer.writeln(buildSapaanHeader(greeting, contact));

      // 2. Intro line
      buffer.writeln('izin mengirimkan List PO ERP Kacab Minggu ke $weekNum Bulan $monthName ${dt.year}');
      buffer.writeln();

      // 3. Header tanggal
      buffer.writeln('List masuk ERP $dateStr (minggu ke $weekNum)');

      // 4. Daftar invoice dengan nominal
      double totalNow = 0;
      for (int i = 0; i < items.length; i++) {
        final tr = items[i];
        final invClean = tr.invoiceNo.toString().replaceAll('#', '');
        final storeName = getStoreName(tr);
        final nominal = tr.grandTotal;
        totalNow += nominal;
        buffer.writeln('${i + 1}. $storeName ($invClean) = ${formatNominal(nominal)}');
      }

      // 5. Separator
      buffer.writeln('=====================');

      // 6. Total ERP (NOW)
      buffer.writeln('Total ERP (NOW) : ${formatNominal(totalNow)}');

      // 7. GRANDTOTAL ERP (selaras dengan menu Stok Opname & ERP)
      buffer.write('GRANDTOTAL ERP : ${formatNominal(grandTotalErp)}');

      return buffer.toString();
    }

    String generateText(String greeting, WaContact? contact, DateTime dt, List<model_tr.Transaction> items, double grandTotalErp) {
      // Route to Kacab format if contact has templateFormat == 'kacab'
      if (contact != null && contact.templateFormat == 'kacab') {
        return generateKacabText(greeting, contact, dt, items, grandTotalErp);
      }
      return generateAdminErpText(greeting, contact, dt, items);
    }

    bool includePdfInvoices = true;
    bool isSendingWa = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StreamBuilder<List<WaContact>>(
          stream: _firebaseService.streamWaContacts(),
          builder: (context, snapshot) {
            final contacts = snapshot.data ?? [];

            return StatefulBuilder(
              builder: (context, setDialogState) {
                // Auto select first contact if none selected
                if (selectedContact == null && contacts.isNotEmpty) {
                  selectedContact = contacts.first;
                  phoneCtrl.text = selectedContact!.phone;
                  if (selectedContact!.templateFormat == 'kacab') {
                    selectedGreeting = 'Assalammualaikum';
                  }
                }

                // Filtered list based strictly on search bar (No Invoice / Nama Customer)
                final searchLower = searchInvoiceQuery.toLowerCase().trim();
                final displayedInvoices = initialTrs.where((t) {
                  if (searchLower.isEmpty) return true;
                  final storeName = getStoreName(t).toLowerCase();
                  final aliasName = t.aliasName.toLowerCase();
                  final invNo = t.invoiceNo.toString().toLowerCase();
                  return storeName.contains(searchLower) || aliasName.contains(searchLower) || invNo.contains(searchLower);
                }).toList();

                // Filter selected transactions and sort ascending (terlama ke terbaru) for WA text
                final activeTrs = initialTrs.where((t) => selectedInvoiceNos.contains(t.invoiceNo.toString())).toList();
                activeTrs.sort((a, b) {
                  final aNum = int.tryParse(a.invoiceNo.replaceAll(RegExp(r'[^0-9]'), ''));
                  final bNum = int.tryParse(b.invoiceNo.replaceAll(RegExp(r'[^0-9]'), ''));
                  if (aNum != null && bNum != null && aNum != bNum) {
                    return aNum.compareTo(bNum); // Ascending: terlama ke terbaru (#558, #574, #640)
                  }
                  final invCmp = a.invoiceNo.compareTo(b.invoiceNo);
                  if (invCmp != 0) return invCmp;
                  return a.createdAt.compareTo(b.createdAt);
                });

                final selectedMonthYear = DateFormat('MM-yyyy').format(selectedDate);

                // Total semua invoice yang SUDAH masuk ERP pada periode bulan ini (statis mengikuti laporan di menu Stok Opname & ERP)
                final grandTotalErp = initialTrs.where((t) {
                  if (t.erpSyncDate == null) return false;
                  return DateFormat('MM-yyyy').format(t.erpSyncDate!) == selectedMonthYear;
                }).fold(0.0, (sum, t) => sum + t.grandTotal);

                // Re-generate text preview unless user edited manually
                if (!userEditedMessage) {
                  final generatedMsg = generateText(selectedGreeting, selectedContact, selectedDate, activeTrs, grandTotalErp);
                  customMessageCtrl.text = generatedMsg;
                }

                return AlertDialog(
                  backgroundColor: const Color(0xFF1E293B),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  title: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.mark_chat_read_rounded, color: Color(0xFF25D366), size: 24),
                          SizedBox(width: 10),
                          Text('Kirim WA List ERP', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)),
                        onPressed: () => Navigator.pop(dialogCtx),
                      ),
                    ],
                  ),
                  content: SizedBox(
                    width: 580,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 1. SELECT CONTACT & MANAGE CONTACTS
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Pilih Kontak WhatsApp *', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                              TextButton.icon(
                                onPressed: () async {
                                  await _showManageWaContactsDialog(context);
                                  setDialogState(() {});
                                },
                                icon: const Icon(Icons.person_add_rounded, color: Color(0xFF38BDF8), size: 14),
                                label: const Text('Kelola Daftar Kontak', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<WaContact>(
                                isExpanded: true,
                                value: contacts.contains(selectedContact) ? selectedContact : (contacts.isNotEmpty ? contacts.first : null),
                                dropdownColor: const Color(0xFF0F172A),
                                style: const TextStyle(color: Colors.white, fontSize: 13),
                                hint: const Text('Pilih dari daftar kontak...', style: TextStyle(color: Color(0xFF64748B))),
                                items: contacts.map((c) {
                                  return DropdownMenuItem<WaContact>(
                                    value: c,
                                    child: Text(
                                      '${c.name} (${c.phone})${c.role.isNotEmpty ? ' - ${c.role}' : ''}${c.template.isNotEmpty ? ' [Template]' : ''}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    setDialogState(() {
                                      selectedContact = val;
                                      phoneCtrl.text = val.phone;
                                      if (val.templateFormat == 'kacab') {
                                        selectedGreeting = 'Assalammualaikum';
                                      } else if (selectedGreeting == 'Assalammualaikum' || selectedGreeting == 'assalammualaikum') {
                                        selectedGreeting = 'siang';
                                      }
                                      userEditedMessage = false; // Reset to auto populate template
                                    });
                                  }
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),

                          // 2. PHONE NUMBER INPUT & SALAM
                          Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Nomor WhatsApp (Tujuan)', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                    const SizedBox(height: 6),
                                    TextFormField(
                                      controller: phoneCtrl,
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        hintText: '08123456789',
                                        hintStyle: const TextStyle(color: Color(0xFF64748B)),
                                        filled: true,
                                        fillColor: const Color(0xFF0F172A),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                      ),
                                      onChanged: (v) => setDialogState(() {}),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                flex: 2,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Salam Sapaan', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                    const SizedBox(height: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0F172A),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: DropdownButtonHideUnderline(
                                        child: DropdownButton<String>(
                                          isExpanded: true,
                                          value: selectedGreeting,
                                          dropdownColor: const Color(0xFF0F172A),
                                          style: const TextStyle(color: Colors.white, fontSize: 13),
                                          items: const [
                                            DropdownMenuItem(value: 'Assalammualaikum', child: Text('Assalammualaikum')),
                                            DropdownMenuItem(value: 'assalammualaikum', child: Text('assalammualaikum')),
                                            DropdownMenuItem(value: 'siang', child: Text('siang')),
                                            DropdownMenuItem(value: 'pagi', child: Text('pagi')),
                                            DropdownMenuItem(value: 'sore', child: Text('sore')),
                                            DropdownMenuItem(value: 'malam', child: Text('malam')),
                                            DropdownMenuItem(value: 'halo', child: Text('halo')),
                                            DropdownMenuItem(value: 'selamat siang', child: Text('selamat siang')),
                                          ],
                                          onChanged: (val) {
                                            if (val != null) {
                                              setDialogState(() {
                                                selectedGreeting = val;
                                                userEditedMessage = false;
                                              });
                                            }
                                          },
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // 3. INVOICE COUNT HEADER (WITHOUT DATE FILTER)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Daftar Invoice Terpilih (${activeTrs.length} dari ${initialTrs.length} Total):',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              Row(
                                children: [
                                  if (displayedInvoices.isNotEmpty)
                                    TextButton(
                                      onPressed: () {
                                        setDialogState(() {
                                          for (var t in displayedInvoices) {
                                            selectedInvoiceNos.add(t.invoiceNo.toString());
                                          }
                                          userEditedMessage = false;
                                        });
                                      },
                                      child: const Text('Pilih Hasil Cari', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold)),
                                    ),
                                  if (selectedInvoiceNos.isNotEmpty)
                                    TextButton(
                                      onPressed: () {
                                        setDialogState(() {
                                          selectedInvoiceNos.clear();
                                          userEditedMessage = false;
                                        });
                                      },
                                      child: const Text('Kosongkan', style: TextStyle(color: Colors.redAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          // SEARCH INPUT FOR INVOICE LIST (STRICTLY SEARCH BY NO INVOICE / NAMA CUSTOMER)
                          TextField(
                            style: const TextStyle(color: Colors.white, fontSize: 12),
                            decoration: InputDecoration(
                              hintText: 'Cari Nama Customer (NINE FF, PARIS FF) / No Invoice...',
                              hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                              prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 16),
                              filled: true,
                              fillColor: const Color(0xFF0F172A),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                            ),
                            onChanged: (val) {
                              setDialogState(() {
                                searchInvoiceQuery = val;
                              });
                            },
                          ),
                          const SizedBox(height: 6),

                          // Checklist of invoices
                          Container(
                            constraints: const BoxConstraints(maxHeight: 220),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: displayedInvoices.isEmpty
                                ? const Padding(
                                    padding: EdgeInsets.all(12.0),
                                    child: Center(
                                      child: Text('Invoice tidak ditemukan.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                                    ),
                                  )
                                : ListView.builder(
                                    shrinkWrap: true,
                                    itemCount: displayedInvoices.length,
                                    itemBuilder: (context, idx) {
                                      final tr = displayedInvoices[idx];
                                      final invStr = tr.invoiceNo.toString();
                                      final invClean = invStr.replaceAll('#', '');
                                      final isChecked = selectedInvoiceNos.contains(invStr);
                                      final storeName = getStoreName(tr);

                                      return CheckboxListTile(
                                        dense: true,
                                        activeColor: const Color(0xFF25D366),
                                        title: Text(
                                          '$storeName ($invClean)',
                                          style: const TextStyle(color: Colors.white, fontSize: 12),
                                        ),
                                        subtitle: Text(
                                          'Rp ${formatNominal(tr.grandTotal)}'
                                          ' · ${tr.erpSyncDate != null ? "ERP: ${DateFormat('dd-MM-yyyy').format(tr.erpSyncDate!)}" : "BELUM ERP"}',
                                          style: TextStyle(
                                            color: tr.erpSyncDate != null
                                                ? Colors.amberAccent.withOpacity(0.7)
                                                : const Color(0xFF64748B),
                                            fontSize: 11,
                                          ),
                                        ),
                                        value: isChecked,
                                        onChanged: (val) {
                                          setDialogState(() {
                                            if (val == true) {
                                              selectedInvoiceNos.add(invStr);
                                            } else {
                                              selectedInvoiceNos.remove(invStr);
                                            }
                                            userEditedMessage = false;
                                          });
                                        },
                                      );
                                    },
                                  ),
                          ),
                          const SizedBox(height: 14),

                          // 4. PREVIEW MESSAGE TEXT AREA
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Pratinjau Teks Pesan WhatsApp:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                              IconButton(
                                icon: const Icon(Icons.copy_rounded, color: Color(0xFF38BDF8), size: 16),
                                tooltip: 'Salin Teks Pesan',
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: customMessageCtrl.text));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Teks pesan WhatsApp berhasil disalin!'), backgroundColor: Colors.teal),
                                  );
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: customMessageCtrl,
                            maxLines: 7,
                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 13, fontFamily: 'monospace'),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: const Color(0xFF0F172A),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                            ),
                            onChanged: (val) {
                              userEditedMessage = true;
                            },
                          ),
                          const SizedBox(height: 12),
                          InkWell(
                            onTap: isSendingWa
                                ? null
                                : () {
                                    setDialogState(() {
                                      includePdfInvoices = !includePdfInvoices;
                                    });
                                  },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: includePdfInvoices
                                    ? const Color(0xFF0F172A)
                                    : const Color(0xFF0F172A).withOpacity(0.5),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: includePdfInvoices
                                      ? const Color(0xFF25D366).withOpacity(0.6)
                                      : const Color(0xFF334155),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Checkbox(
                                    value: includePdfInvoices,
                                    activeColor: const Color(0xFF25D366),
                                    checkColor: Colors.black,
                                    onChanged: isSendingWa
                                        ? null
                                        : (val) {
                                            setDialogState(() {
                                              includePdfInvoices = val ?? true;
                                            });
                                          },
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Text(
                                              'Sertakan File PDF Invoice Otomatis (L-W.A.V.I.S)',
                                              style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.bold),
                                            ),
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF25D366).withOpacity(0.18),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                '${activeTrs.length} PDF',
                                                style: const TextStyle(color: Color(0xFF4ADE80), fontSize: 10, fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        const Text(
                                          'Gateway WA akan langsung mengirim teks + file PDF tiap invoice tanpa perlu download manual.',
                                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: isSendingWa ? null : () => Navigator.pop(dialogCtx),
                      child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF25D366),
                        disabledBackgroundColor: const Color(0xFF25D366).withOpacity(0.5),
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: isSendingWa
                          ? null
                          : () async {
                              final rawPhone = phoneCtrl.text.trim();
                              final formattedPhone = cleanPhone(rawPhone);

                              if (formattedPhone.isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Isi nomor WhatsApp tujuan terlebih dahulu!'), backgroundColor: Colors.redAccent),
                                );
                                return;
                              }

                              final textToSend = customMessageCtrl.text;

                              if (includePdfInvoices) {
                                setDialogState(() => isSendingWa = true);
                                try {
                                  final gwSnap = await FirebaseFirestore.instance.collection('wa_bot_session').doc('gateway').get();
                                  final gwStatus = (gwSnap.data()?['status'] ?? '').toString().toUpperCase();
                                  if (gwStatus != 'CONNECTED') {
                                    if (dialogCtx.mounted) {
                                      setDialogState(() => isSendingWa = false);
                                    }
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('WA Gateway sedang tidak CONNECTED. Nyalakan Gateway terlebih dahulu atau hapus centang PDF untuk kirim teks saja.'),
                                          backgroundColor: Colors.orangeAccent,
                                        ),
                                      );
                                    }
                                    return;
                                  }

                                  final invoiceNos = activeTrs.map((e) => e.invoiceNo.toString()).toList();
                                  await FirebaseFirestore.instance.collection('wa_bot_session').doc('gateway_command').set({
                                    'command': 'SEND_ERP_WA_LIST',
                                    'phone': formattedPhone,
                                    'text': textToSend,
                                    'invoiceNos': invoiceNos,
                                    'includePdf': true,
                                    'executed': false,
                                    'createdAt': FieldValue.serverTimestamp(),
                                  });

                                  if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('✅ Perintah kirim teks + ${invoiceNos.length} PDF Invoice dikirim ke L-W.A.V.I.S!'),
                                        backgroundColor: const Color(0xFF16A34A),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (dialogCtx.mounted) {
                                    setDialogState(() => isSendingWa = false);
                                  }
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Gagal mengirim perintah ke Gateway: $e'), backgroundColor: Colors.redAccent),
                                    );
                                  }
                                }
                              } else {
                                final waAppUrl = 'whatsapp://send?phone=$formattedPhone&text=${Uri.encodeComponent(textToSend)}';
                                try {
                                  final appUri = Uri.parse(waAppUrl);
                                  await launchUrl(appUri, webOnlyWindowName: '_self');
                                  if (mounted) Navigator.pop(dialogCtx);
                                } catch (e) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Gagal membuka Aplikasi WhatsApp Desktop: $e'), backgroundColor: Colors.redAccent),
                                  );
                                }
                              }
                            },
                      icon: isSendingWa
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.send_rounded, color: Colors.white, size: 18),
                      label: Text(
                        isSendingWa
                            ? 'Mengirim ke Gateway...'
                            : (includePdfInvoices ? 'Kirim Teks + PDF (L-W.A.V.I.S)' : 'Kirim via WhatsApp'),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  // ==========================================
  // MANAGE WA CONTACTS CRUD DIALOG
  // ==========================================
  Future<void> _showManageWaContactsDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final roleCtrl = TextEditingController();
    final templateCtrl = TextEditingController();
    String selectedFormat = 'admin_erp';
    String? editingContactId;
    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (ctx) {
        return StreamBuilder<List<WaContact>>(
          stream: _firebaseService.streamWaContacts(),
          builder: (context, snapshot) {
            final contacts = snapshot.data ?? [];

            return StatefulBuilder(
              builder: (context, setDialogState) {
                return AlertDialog(
                  backgroundColor: const Color(0xFF1E293B),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  title: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.contacts_rounded, color: Color(0xFF38BDF8), size: 20),
                          SizedBox(width: 10),
                          Text('Kelola Daftar Kontak WA', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  content: SizedBox(
                    width: 520,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Form Input Kontak
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFF334155)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  editingContactId != null ? 'Edit Kontak' : 'Tambah Kontak Baru',
                                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: nameCtrl,
                                        style: const TextStyle(color: Colors.white, fontSize: 13),
                                        decoration: InputDecoration(
                                          labelText: 'Nama Kontak (e.g. Bu Silvi)',
                                          labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                          filled: true,
                                          fillColor: const Color(0xFF1E293B),
                                          isDense: true,
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextField(
                                        controller: phoneCtrl,
                                        style: const TextStyle(color: Colors.white, fontSize: 13),
                                        decoration: InputDecoration(
                                          labelText: 'Nomor WA (e.g. 08123456789)',
                                          labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                          filled: true,
                                          fillColor: const Color(0xFF1E293B),
                                          isDense: true,
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: roleCtrl,
                                        style: const TextStyle(color: Colors.white, fontSize: 13),
                                        decoration: InputDecoration(
                                          labelText: 'Peran / Jabatan (Opsional)',
                                          labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                          filled: true,
                                          fillColor: const Color(0xFF1E293B),
                                          isDense: true,
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextField(
                                        controller: templateCtrl,
                                        style: const TextStyle(color: Colors.white, fontSize: 13),
                                        decoration: InputDecoration(
                                          labelText: 'Template Sapaan (e.g. siang Bu Silvi)',
                                          labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                          filled: true,
                                          fillColor: const Color(0xFF1E293B),
                                          isDense: true,
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                // Format Template Dropdown
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1E293B),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.article_outlined, color: Color(0xFF94A3B8), size: 16),
                                      const SizedBox(width: 8),
                                      const Text('Format Pesan:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: DropdownButtonHideUnderline(
                                          child: DropdownButton<String>(
                                            value: selectedFormat,
                                            dropdownColor: const Color(0xFF1E293B),
                                            isDense: true,
                                            style: const TextStyle(color: Colors.white, fontSize: 12),
                                            items: const [
                                              DropdownMenuItem(value: 'admin_erp', child: Text('📋 Admin ERP (Default)', style: TextStyle(fontSize: 12))),
                                              DropdownMenuItem(value: 'kacab', child: Text('📊 Kacab (dengan Nominal)', style: TextStyle(fontSize: 12))),
                                            ],
                                            onChanged: (val) {
                                              if (val != null) {
                                                setDialogState(() => selectedFormat = val);
                                              }
                                            },
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF38BDF8),
                                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                                    ),
                                    onPressed: isSaving
                                        ? null
                                        : () async {
                                            final name = nameCtrl.text.trim();
                                            final phone = phoneCtrl.text.trim();
                                            final role = roleCtrl.text.trim();
                                            final tmpl = templateCtrl.text.trim();
                                            if (name.isEmpty || phone.isEmpty) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('Nama dan Nomor WA tidak boleh kosong!'), backgroundColor: Colors.redAccent),
                                              );
                                              return;
                                            }

                                            setDialogState(() => isSaving = true);

                                            try {
                                              final contact = WaContact(
                                                id: editingContactId ?? '',
                                                name: name,
                                                phone: phone,
                                                role: role,
                                                template: tmpl,
                                                templateFormat: selectedFormat,
                                              );
                                              await _firebaseService.saveWaContact(contact);

                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(
                                                  content: Text(editingContactId != null ? '✅ Kontak "$name" berhasil diperbarui!' : '✅ Kontak "$name" berhasil disimpan!'),
                                                  backgroundColor: Colors.teal,
                                                  duration: const Duration(seconds: 2),
                                                ),
                                              );

                                              setDialogState(() {
                                                nameCtrl.clear();
                                                phoneCtrl.clear();
                                                roleCtrl.clear();
                                                templateCtrl.clear();
                                                editingContactId = null;
                                                isSaving = false;
                                              });
                                            } catch (e) {
                                              setDialogState(() => isSaving = false);
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(content: Text('Gagal menyimpan kontak: $e'), backgroundColor: Colors.redAccent),
                                              );
                                            }
                                          },
                                    icon: isSaving
                                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                                        : Icon(editingContactId != null ? Icons.check_rounded : Icons.add_rounded, color: Colors.black, size: 16),
                                    label: Text(
                                      isSaving
                                          ? 'Menyimpan...'
                                          : (editingContactId != null ? 'Update Kontak' : 'Simpan Kontak'),
                                      style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),

                          // Lista Kontak Tersimpan
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: Text('Daftar Kontak Tersimpan:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                          ),
                          const SizedBox(height: 8),
                          contacts.isEmpty
                              ? const Padding(
                                  padding: EdgeInsets.all(16.0),
                                  child: Text('Belum ada kontak tersimpan.', style: TextStyle(color: Color(0xFF64748B))),
                                )
                              : ListView.builder(
                                  shrinkWrap: true,
                                  itemCount: contacts.length,
                                  itemBuilder: (context, index) {
                                    final item = contacts[index];
                                    final formatLabel = item.templateFormat == 'kacab' ? '📊 Kacab' : '📋 Admin';
                                    final subDetails = [
                                      item.phone,
                                      if (item.role.isNotEmpty) item.role,
                                      formatLabel,
                                      if (item.template.isNotEmpty) 'Template: ${item.template}',
                                    ].join(' • ');

                                    return Card(
                                      color: const Color(0xFF0F172A),
                                      margin: const EdgeInsets.only(bottom: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                      child: ListTile(
                                        dense: true,
                                        leading: const CircleAvatar(
                                          backgroundColor: Color(0xFF25D366),
                                          radius: 14,
                                          child: Icon(Icons.person_rounded, color: Colors.white, size: 16),
                                        ),
                                        title: Text(item.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                        subtitle: Text(subDetails, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                                        trailing: PopupMenuButton<String>(
                                          icon: const Icon(Icons.more_vert_rounded, color: Color(0xFF94A3B8), size: 20),
                                          color: const Color(0xFF1E293B),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                          tooltip: 'Aksi Kontak',
                                          onSelected: (value) async {
                                            if (value == 'edit') {
                                              setDialogState(() {
                                                editingContactId = item.id;
                                                nameCtrl.text = item.name;
                                                phoneCtrl.text = item.phone;
                                                roleCtrl.text = item.role;
                                                templateCtrl.text = item.template;
                                                selectedFormat = item.templateFormat;
                                              });
                                            } else if (value == 'delete') {
                                              await _firebaseService.deleteWaContact(item.id);
                                              if (context.mounted) {
                                                ScaffoldMessenger.of(context).showSnackBar(
                                                  SnackBar(content: Text('Kontak "${item.name}" berhasil dihapus.'), backgroundColor: Colors.orange),
                                                );
                                              }
                                            }
                                          },
                                          itemBuilder: (ctx) => const [
                                            PopupMenuItem(
                                              value: 'edit',
                                              child: Row(
                                                children: [
                                                  Icon(Icons.edit_outlined, color: Color(0xFF38BDF8), size: 16),
                                                  SizedBox(width: 8),
                                                  Text('Edit Kontak', style: TextStyle(color: Colors.white, fontSize: 12.5)),
                                                ],
                                              ),
                                            ),
                                            PopupMenuItem(
                                              value: 'delete',
                                              child: Row(
                                                children: [
                                                  Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 16),
                                                  SizedBox(width: 8),
                                                  Text('Hapus Kontak', style: TextStyle(color: Colors.redAccent, fontSize: 12.5)),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _showReceiptImageDialog(BuildContext context, String imageUrl) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 600, maxHeight: 700),
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.receipt_long_rounded, color: Color(0xFF38BDF8), size: 20),
                      SizedBox(width: 8),
                      Text(
                        'Foto Bukti Transfer (Arsip Jateng)',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: InteractiveViewer(
                    panEnabled: true,
                    minScale: 0.8,
                    maxScale: 4.0,
                    child: Image.network(
                      imageUrl,
                      fit: BoxFit.contain,
                      loadingBuilder: (c, child, progress) {
                        if (progress == null) return child;
                        return const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)));
                      },
                      errorBuilder: (c, err, st) {
                        return const Center(
                          child: Text('Gagal memuat gambar bukti transfer.', style: TextStyle(color: Colors.redAccent, fontSize: 12)),
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFF38BDF8)),
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.check_rounded, size: 16),
                  label: const Text('Tutup'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
