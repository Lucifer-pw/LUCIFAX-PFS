import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import '../providers/product_provider.dart';
import '../providers/stock_provider.dart';
import '../models/product.dart';
import '../models/stock_entry.dart';
import '../services/file_drop_helper.dart';
import '../services/incoming_goods_scanner_service.dart';

class StockInputView extends StatefulWidget {
  const StockInputView({super.key});

  @override
  State<StockInputView> createState() => _StockInputViewState();
}

class _StockInputViewState extends State<StockInputView> with SingleTickerProviderStateMixin {
  final currencyFormatter = NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
  final dateFormatter = DateFormat('dd-MM-yyyy');

  static int _weekOfDate(DateTime date) => (((date.day - 1) ~/ 7) + 1).clamp(1, 5);

  Product? _selectedProduct;
  DateTime _selectedDate = DateTime.now();
  late int _selectedWeek = _weekOfDate(_selectedDate);
  final TextEditingController _stockInputController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _qtyFocusNode = FocusNode();
  String _searchQuery = '';
  TabController? _tabController;
  String _historyFilterMonthYear = DateFormat('MM-yyyy').format(DateTime.now());
  int? _historyFilterWeek; // null = Semua Minggu (M1-M5), 1..5 = filter by specific week
  bool _isSavingStock = false;
  bool _hasAutoSelectedHistoryMonth = false;
  bool _isDraggingFile = false;
  bool _isScanningDocument = false;
  FileDropListener? _fileDropListener;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _fileDropListener = FileDropListener(
      allowPdf: true,
      onFileDropped: (bytes, fileName) {
        if (mounted) {
          _processScannedDocumentBytes(bytes, fileName);
        }
      },
      onDragStateChanged: (isDragging) {
        if (mounted && _isDraggingFile != isDragging) {
          setState(() => _isDraggingFile = isDragging);
        }
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Provider.of<StockProvider>(context, listen: false).fetchStockEntries();
    });
  }

  @override
  void dispose() {
    _fileDropListener?.dispose();
    _tabController?.dispose();
    _stockInputController.dispose();
    _searchController.dispose();
    _qtyFocusNode.dispose();
    super.dispose();
  }

  Product? _findProduct(List<Product> products, String productId, String productName) {
    try {
      return products.firstWhere(
        (p) => p.id == productId || p.name.trim().toLowerCase() == productName.trim().toLowerCase(),
      );
    } catch (_) {
      return null;
    }
  }

  String _formatNumber(double val) {
    if (val == val.roundToDouble()) {
      return NumberFormat('#,###').format(val.toInt());
    }
    return NumberFormat('#,###.#').format(val);
  }

  double _calculateEntryCarton(StockEntry entry, List<Product> products) {
    final prod = _findProduct(products, entry.productId, entry.productName);
    if (prod != null && prod.isiKarton > 0) {
      return entry.qty / prod.isiKarton;
    }
    return 0.0;
  }

  void _selectProduct(Product prod) {
    setState(() {
      _selectedProduct = prod;
    });
    _qtyFocusNode.requestFocus();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Produk "${prod.name}" dipilih! Silakan masukkan jumlah stok.'),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xFF0284C7),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _saveStockInput() async {
    if (_isSavingStock) return;

    if (_selectedProduct == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih Nama Barang terlebih dahulu!'), backgroundColor: Colors.orange),
      );
      return;
    }

    final qty = double.tryParse(_stockInputController.text.trim()) ?? 0.0;
    if (qty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Masukkan jumlah stok barang yang valid!'), backgroundColor: Colors.orange),
      );
      return;
    }

    setState(() {
      _isSavingStock = true;
    });

    try {
      final monthYear = DateFormat('MM-yyyy').format(_selectedDate);
      final stockBefore = _selectedProduct!.stock;
      final stockAfter = stockBefore + qty;

      final entry = StockEntry(
        id: '',
        productId: _selectedProduct!.id,
        productName: _selectedProduct!.name,
        price: _selectedProduct!.price,
        date: _selectedDate,
        monthYear: monthYear,
        weekNumber: _selectedWeek,
        qty: qty,
        stockBefore: stockBefore,
        stockAfter: stockAfter,
      );

      final stockProvider = Provider.of<StockProvider>(context, listen: false);
      final productProvider = Provider.of<ProductProvider>(context, listen: false);

      final success = await stockProvider.saveStockEntry(entry);
      if (success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Stok ${_selectedProduct!.name} (Minggu $_selectedWeek) +${qty.toInt()} Pack berhasil disimpan!'),
            backgroundColor: Colors.teal,
            behavior: SnackBarBehavior.floating,
          ),
        );
        _stockInputController.clear();
        await productProvider.fetchProducts();
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSavingStock = false;
        });
      }
    }
  }

  Future<void> _printPdf() async {
    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final products = productProvider.products;

    final pdf = pw.Document();
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'LAPORAN DAFTAR STOK BARANG',
                style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
              ),
              pw.Text('Tanggal Cetak: ${dateFormatter.format(DateTime.now())}'),
              pw.SizedBox(height: 2),
              pw.Text(
                'L-W.A.V.I.S (Lucifax-Whatsapp Assistant Vision Interactive System)',
                style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold, color: PdfColors.blueGrey600),
              ),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(
                headers: ['NO', 'NAMA BARANG', 'HARGA', 'STOK TERKINI'],
                data: List.generate(products.length, (idx) {
                  final p = products[idx];
                  return [
                    '${idx + 1}',
                    p.name,
                    'Rp ${NumberFormat('#,###').format(p.price)}',
                    '${p.stock.toInt()}',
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
      name: 'laporan_stok_barang.pdf',
    );
  }

  @override
  Widget build(BuildContext context) {
    final productProvider = Provider.of<ProductProvider>(context);
    final stockProvider = Provider.of<StockProvider>(context);
    final products = productProvider.products;

    final filteredProducts = products.where((p) {
      return p.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          p.id.toLowerCase().contains(_searchQuery.toLowerCase());
    }).toList();

    final isMobile = MediaQuery.of(context).size.width < 768;

    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.all(isMobile ? 12.0 : 24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Bar (Desktop Only - Mobile header is inside SingleChildScrollView)
              if (!isMobile) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Text(
                          'Input Stok Mingguan',
                          style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Klik barang di daftar sebelah kanan atau scan foto/PDF Odoo untuk mengisi stok masuk',
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F2937),
                            foregroundColor: const Color(0xFF2DD4BF),
                            side: const BorderSide(color: Color(0xFF2DD4BF)),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _isScanningDocument ? null : _pickIncomingDocument,
                          icon: _isScanningDocument
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2DD4BF)),
                                )
                              : const Icon(Icons.document_scanner_rounded, size: 18),
                          label: Text(
                            _isScanningDocument ? 'Memindai...' : 'Scan Foto / PDF Odoo',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1E293B),
                            foregroundColor: const Color(0xFF38BDF8),
                            side: const BorderSide(color: Color(0xFF38BDF8)),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _printPdf,
                          icon: const Icon(Icons.print_rounded, size: 18),
                          label: const Text('Cetak Laporan PDF', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],

          // Main Responsive Grid
          Expanded(
            child: isMobile
                ? SingleChildScrollView(
                    child: Column(
                      children: [
                        // Mobile Header Bar (Inside ScrollView so it scrolls away gracefully)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Input Stok Mingguan',
                              style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Pilih produk & isi stok masuk mingguan',
                              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF0F2937),
                                      foregroundColor: const Color(0xFF2DD4BF),
                                      side: const BorderSide(color: Color(0xFF2DD4BF)),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    onPressed: _isScanningDocument ? null : _pickIncomingDocument,
                                    icon: _isScanningDocument
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2DD4BF)),
                                          )
                                        : const Icon(Icons.document_scanner_rounded, size: 16),
                                    label: Text(
                                      _isScanningDocument ? 'Memindai...' : 'Scan Foto/PDF',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF1E293B),
                                      foregroundColor: const Color(0xFF38BDF8),
                                      side: const BorderSide(color: Color(0xFF38BDF8)),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    onPressed: _printPdf,
                                    icon: const Icon(Icons.print_rounded, size: 16),
                                    label: const Text('Cetak PDF', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        // Form Card (Top on mobile)
                        Container(
                          padding: const EdgeInsets.all(16.0),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white.withOpacity(0.05)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: const [
                                  Icon(Icons.add_box_rounded, color: Color(0xFF38BDF8), size: 20),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Form Entry Stok Masuk',
                                      style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),

                              // NAMA BARANG
                              const Text('PILIH PRODUK', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 4),
                              DropdownButtonFormField<Product>(
                                value: _selectedProduct,
                                isExpanded: true,
                                dropdownColor: const Color(0xFF1E293B),
                                style: const TextStyle(color: Colors.white, fontSize: 13),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFF0F172A),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                                ),
                                hint: const Text('-- Pilih Barang --', style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                                items: products.map((prod) {
                                  return DropdownMenuItem<Product>(
                                    value: prod,
                                    child: Text('${prod.name} (Stok: ${prod.stock.toInt()})', style: const TextStyle(color: Colors.white, fontSize: 12)),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) _selectProduct(val);
                                },
                              ),
                              const SizedBox(height: 10),

                              // HARGA SATUAN
                              const Text('HARGA SATUAN', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 4),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _selectedProduct != null
                                      ? currencyFormatter.format(_selectedProduct!.price)
                                      : 'Rp 0',
                                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                              ),
                              const SizedBox(height: 10),

                              // MINGGU & TANGGAL
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('MINGGU KE-', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold)),
                                        const SizedBox(height: 4),
                                        DropdownButtonFormField<int>(
                                          value: _selectedWeek,
                                          dropdownColor: const Color(0xFF1E293B),
                                          style: const TextStyle(color: Colors.white, fontSize: 13),
                                          decoration: InputDecoration(
                                            filled: true,
                                            fillColor: const Color(0xFF0F172A),
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                          ),
                                          items: [1, 2, 3, 4, 5].map((w) {
                                            return DropdownMenuItem<int>(
                                              value: w,
                                              child: Text('Minggu $w', style: const TextStyle(color: Colors.white, fontSize: 13)),
                                            );
                                          }).toList(),
                                          onChanged: (val) {
                                            if (val != null) setState(() => _selectedWeek = val);
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('TANGGAL ENTRY', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold)),
                                        const SizedBox(height: 4),
                                        InkWell(
                                          onTap: () async {
                                            final picked = await showDatePicker(
                                              context: context,
                                              initialDate: _selectedDate,
                                              firstDate: DateTime(2020),
                                              lastDate: DateTime(2030),
                                            );
                                            if (picked != null) {
                                              setState(() => _selectedDate = picked);
                                            }
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF0F172A),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    dateFormatter.format(_selectedDate),
                                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const Icon(Icons.calendar_month_rounded, size: 16, color: Color(0xFF38BDF8)),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // INPUT STOK BARANG
                              const Text('JUMLAH STOK MASUK (PACK)', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 4),
                              TextField(
                                controller: _stockInputController,
                                focusNode: _qtyFocusNode,
                                keyboardType: TextInputType.number,
                                onChanged: (_) => setState(() {}),
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFF0F172A),
                                  hintText: 'Misal: 100',
                                  hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                                ),
                              ),
                              if (_selectedProduct != null) ...[
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F172A),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.35)),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.inventory_2_outlined, color: Color(0xFF38BDF8), size: 14),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          _selectedProduct!.isiKarton > 0
                                              ? () {
                                                  final qty = double.tryParse(_stockInputController.text.trim()) ?? 0.0;
                                                  if (qty > 0) {
                                                    final ktn = qty / _selectedProduct!.isiKarton;
                                                    return 'Isi: ${_selectedProduct!.isiKarton} Pack/Ktn ➔ Input: ${qty.toInt()} Pack = ${_formatNumber(ktn)} Karton';
                                                  }
                                                  return 'Isi per Karton: ${_selectedProduct!.isiKarton} Pack';
                                                }()
                                              : 'Isi per Karton belum diatur di Master Barang',
                                          style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10.5, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 14),

                              // SIMPAN BUTTON
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _isSavingStock ? const Color(0xFF334155) : const Color(0xFF38BDF8),
                                    foregroundColor: _isSavingStock ? Colors.white70 : Colors.black,
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  onPressed: _isSavingStock ? null : _saveStockInput,
                                  icon: _isSavingStock
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
                                        )
                                      : const Icon(Icons.save_rounded, color: Colors.black, size: 18),
                                  label: Text(
                                    _isSavingStock ? 'Memproses...' : 'Simpan Stok Masuk',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: _isSavingStock ? Colors.white : Colors.black,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              _buildScanDropBox(true),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Table & Log Tabs (Below on mobile - expanded scrollable container)
                        SizedBox(
                          height: 880,
                          child: Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: Colors.white.withOpacity(0.05)),
                            ),
                            child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Tab Bar Header
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                decoration: const BoxDecoration(
                                  border: Border(bottom: BorderSide(color: Colors.white10)),
                                ),
                                child: TabBar(
                                  controller: _tabController,
                                  indicatorColor: const Color(0xFF38BDF8),
                                  labelColor: const Color(0xFF38BDF8),
                                  unselectedLabelColor: const Color(0xFF94A3B8),
                                  labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                  unselectedLabelStyle: const TextStyle(fontSize: 12),
                                  tabs: const [
                                    Tab(text: 'Daftar Stok Produk'),
                                    Tab(text: 'Riwayat Entry Stok'),
                                  ],
                                ),
                              ),

                              // Tab Views
                              Expanded(
                                child: TabBarView(
                                  controller: _tabController,
                                  children: [
                                    // Tab 1: Interactive Product List
                                    Column(
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.all(10.0),
                                          child: TextField(
                                            controller: _searchController,
                                            onChanged: (val) => setState(() => _searchQuery = val),
                                            style: const TextStyle(color: Colors.white, fontSize: 13),
                                            decoration: InputDecoration(
                                              filled: true,
                                              fillColor: const Color(0xFF0F172A),
                                              hintText: 'Cari produk...',
                                              hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                                              prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 18),
                                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: productProvider.isLoading
                                              ? const Center(child: CircularProgressIndicator())
                                              : ListView.separated(
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                  itemCount: filteredProducts.length,
                                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                                  itemBuilder: (context, idx) {
                                                    final prod = filteredProducts[idx];
                                                    final isSelected = _selectedProduct?.id == prod.id;
                                                    return InkWell(
                                                      onTap: () => _selectProduct(prod),
                                                      borderRadius: BorderRadius.circular(10),
                                                      child: Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                                        decoration: BoxDecoration(
                                                          color: isSelected ? const Color(0xFF0284C7).withOpacity(0.25) : const Color(0xFF0F172A),
                                                          borderRadius: BorderRadius.circular(10),
                                                          border: Border.all(
                                                            color: isSelected ? const Color(0xFF38BDF8) : Colors.transparent,
                                                            width: isSelected ? 1.5 : 1,
                                                          ),
                                                        ),
                                                        child: Row(
                                                          children: [
                                                            Text(
                                                              '${idx + 1}.',
                                                              style: TextStyle(
                                                                color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                                                fontWeight: FontWeight.bold,
                                                                fontSize: 12,
                                                              ),
                                                            ),
                                                            const SizedBox(width: 8),
                                                            Expanded(
                                                              child: Column(
                                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                                children: [
                                                                  Text(
                                                                    prod.name,
                                                                    style: TextStyle(
                                                                      color: isSelected ? const Color(0xFF38BDF8) : Colors.white,
                                                                      fontWeight: FontWeight.bold,
                                                                      fontSize: 12,
                                                                    ),
                                                                    maxLines: 2,
                                                                    overflow: TextOverflow.ellipsis,
                                                                  ),
                                                                  const SizedBox(height: 2),
                                                                  Text(
                                                                    currencyFormatter.format(prod.price),
                                                                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                            const SizedBox(width: 6),
                                                            Container(
                                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                              decoration: BoxDecoration(
                                                                color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF0284C7).withOpacity(0.2),
                                                                borderRadius: BorderRadius.circular(6),
                                                              ),
                                                              child: Text(
                                                                '${prod.stock.toInt()} Pack',
                                                                style: TextStyle(
                                                                  color: isSelected ? Colors.black : const Color(0xFF38BDF8),
                                                                  fontWeight: FontWeight.bold,
                                                                  fontSize: 11,
                                                                ),
                                                              ),
                                                            ),
                                                            const SizedBox(width: 6),
                                                            SizedBox(
                                                              height: 28,
                                                              child: ElevatedButton(
                                                                style: ElevatedButton.styleFrom(
                                                                  backgroundColor: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF1E293B),
                                                                  foregroundColor: isSelected ? Colors.black : const Color(0xFF38BDF8),
                                                                  elevation: 0,
                                                                  padding: const EdgeInsets.symmetric(horizontal: 10),
                                                                  minimumSize: Size.zero,
                                                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                                  shape: RoundedRectangleBorder(
                                                                    borderRadius: BorderRadius.circular(6),
                                                                    side: BorderSide(color: isSelected ? Colors.transparent : const Color(0xFF38BDF8)),
                                                                  ),
                                                                ),
                                                                onPressed: () => _selectProduct(prod),
                                                                child: Text(
                                                                  isSelected ? 'TERPILIH' : 'PILIH',
                                                                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
                                                                ),
                                                              ),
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

                                    // Tab 2: Stock Entry History Logs
                                    _buildHistoryTab(stockProvider),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Form Card (Left)
                      Expanded(
                        flex: 5,
                        child: Container(
                          padding: const EdgeInsets.all(24.0),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white.withOpacity(0.05)),
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: const [
                                    Icon(Icons.add_box_rounded, color: Color(0xFF38BDF8), size: 22),
                                    SizedBox(width: 10),
                                    Text(
                                      'Form Entry Stok Masuk',
                                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 20),

                                // NAMA BARANG
                                const Text('PILIH PRODUK', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                const SizedBox(height: 6),
                                DropdownButtonFormField<Product>(
                                  value: _selectedProduct,
                                  isExpanded: true,
                                  dropdownColor: const Color(0xFF1E293B),
                                  style: const TextStyle(color: Colors.white),
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor: const Color(0xFF0F172A),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                                  ),
                                  hint: const Text('-- Pilih Barang --', style: TextStyle(color: Color(0xFF64748B))),
                                  items: products.map((prod) {
                                    return DropdownMenuItem<Product>(
                                      value: prod,
                                      child: Text('${prod.name} (Stok: ${prod.stock.toInt()})', style: const TextStyle(color: Colors.white, fontSize: 13)),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    if (val != null) _selectProduct(val);
                                  },
                                ),
                                const SizedBox(height: 16),

                                // HARGA BARANG
                                const Text('HARGA SATUAN', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                const SizedBox(height: 6),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F172A),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    _selectedProduct != null
                                        ? currencyFormatter.format(_selectedProduct!.price)
                                        : 'Rp 0',
                                    style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 15),
                                  ),
                                ),
                                const SizedBox(height: 16),

                                // MINGGU & TANGGAL
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('MINGGU KE-', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                          const SizedBox(height: 6),
                                          DropdownButtonFormField<int>(
                                            value: _selectedWeek,
                                            dropdownColor: const Color(0xFF1E293B),
                                            style: const TextStyle(color: Colors.white),
                                            decoration: InputDecoration(
                                              filled: true,
                                              fillColor: const Color(0xFF0F172A),
                                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                            ),
                                            items: [1, 2, 3, 4, 5].map((w) {
                                              return DropdownMenuItem<int>(
                                                value: w,
                                                child: Text('Minggu $w', style: const TextStyle(color: Colors.white)),
                                              );
                                            }).toList(),
                                            onChanged: (val) {
                                              if (val != null) setState(() => _selectedWeek = val);
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('TANGGAL ENTRY', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                          const SizedBox(height: 6),
                                          InkWell(
                                            onTap: () async {
                                              final picked = await showDatePicker(
                                                context: context,
                                                initialDate: _selectedDate,
                                                firstDate: DateTime(2020),
                                                lastDate: DateTime(2030),
                                              );
                                              if (picked != null) {
                                                setState(() {
                                                  _selectedDate = picked;
                                                  _selectedWeek = _weekOfDate(picked);
                                                });
                                              }
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF0F172A),
                                                borderRadius: BorderRadius.circular(10),
                                              ),
                                              child: Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Text(
                                                    dateFormatter.format(_selectedDate),
                                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                                  ),
                                                  const Icon(Icons.calendar_month_rounded, size: 18, color: Color(0xFF38BDF8)),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),

                                // INPUT STOK BARANG
                                const Text('JUMLAH STOK MASUK (PACK)', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: _stockInputController,
                                  focusNode: _qtyFocusNode,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => setState(() {}),
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor: const Color(0xFF0F172A),
                                    hintText: 'Misal: 100',
                                    hintStyle: const TextStyle(color: Color(0xFF64748B)),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                                  ),
                                ),
                                if (_selectedProduct != null) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0F172A),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.35)),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.inventory_2_outlined, color: Color(0xFF38BDF8), size: 14),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            _selectedProduct!.isiKarton > 0
                                                ? () {
                                                    final qty = double.tryParse(_stockInputController.text.trim()) ?? 0.0;
                                                    if (qty > 0) {
                                                      final ktn = qty / _selectedProduct!.isiKarton;
                                                      return 'Isi: ${_selectedProduct!.isiKarton} Pack/Karton ➔ Input: ${qty.toInt()} Pack = ${_formatNumber(ktn)} Karton';
                                                    }
                                                    return 'Isi per Karton: ${_selectedProduct!.isiKarton} Pack (Ketik jumlah pack untuk hitung karton)';
                                                  }()
                                                : 'Isi per Karton belum diatur di Master Barang',
                                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.w600),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 24),

                                // SIMPAN BUTTON
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _isSavingStock ? const Color(0xFF334155) : const Color(0xFF38BDF8),
                                      foregroundColor: _isSavingStock ? Colors.white70 : Colors.black,
                                      padding: const EdgeInsets.symmetric(vertical: 16),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    onPressed: _isSavingStock ? null : _saveStockInput,
                                    icon: _isSavingStock
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFF38BDF8)),
                                          )
                                        : const Icon(Icons.save_rounded, color: Colors.black),
                                    label: Text(
                                      _isSavingStock ? 'Memproses Simpan Stok...' : 'Simpan Stok Masuk',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                        color: _isSavingStock ? Colors.white : Colors.black,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                _buildScanDropBox(false),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 20),

                      // Table & Log Tabs (Right Side)
                      Expanded(
                        flex: 7,
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white.withOpacity(0.05)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Tab Bar Header
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: const BoxDecoration(
                                  border: Border(bottom: BorderSide(color: Colors.white10)),
                                ),
                                child: TabBar(
                                  controller: _tabController,
                                  indicatorColor: const Color(0xFF38BDF8),
                                  labelColor: const Color(0xFF38BDF8),
                                  unselectedLabelColor: const Color(0xFF94A3B8),
                                  tabs: const [
                                    Tab(text: 'Daftar Stok Produk (Klik untuk Pilih)'),
                                    Tab(text: 'Riwayat Entry Stok'),
                                  ],
                                ),
                              ),

                              // Tab Views
                              Expanded(
                                child: TabBarView(
                                  controller: _tabController,
                                  children: [
                                    // Tab 1: Interactive Product List Cards with InkWell Tap
                                    Column(
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.all(12.0),
                                          child: TextField(
                                            controller: _searchController,
                                            onChanged: (val) => setState(() => _searchQuery = val),
                                            style: const TextStyle(color: Colors.white),
                                            decoration: InputDecoration(
                                              filled: true,
                                              fillColor: const Color(0xFF0F172A),
                                              hintText: 'Cari produk...',
                                              hintStyle: const TextStyle(color: Color(0xFF64748B)),
                                              prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B)),
                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: productProvider.isLoading
                                              ? const Center(child: CircularProgressIndicator())
                                              : ListView.separated(
                                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                                  itemCount: filteredProducts.length,
                                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                                  itemBuilder: (context, idx) {
                                                    final prod = filteredProducts[idx];
                                                    final isSelected = _selectedProduct?.id == prod.id;
                                                    return InkWell(
                                                      onTap: () => _selectProduct(prod),
                                                      borderRadius: BorderRadius.circular(10),
                                                      child: Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                                        decoration: BoxDecoration(
                                                          color: isSelected ? const Color(0xFF0284C7).withOpacity(0.25) : const Color(0xFF0F172A),
                                                          borderRadius: BorderRadius.circular(10),
                                                          border: Border.all(
                                                            color: isSelected ? const Color(0xFF38BDF8) : Colors.transparent,
                                                            width: isSelected ? 1.5 : 1,
                                                          ),
                                                        ),
                                                        child: Row(
                                                          children: [
                                                            Text(
                                                              '${idx + 1}.',
                                                              style: TextStyle(
                                                                color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                                                fontWeight: FontWeight.bold,
                                                                fontSize: 13,
                                                              ),
                                                            ),
                                                            const SizedBox(width: 10),
                                                            Expanded(
                                                              child: Column(
                                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                                children: [
                                                                  Text(
                                                                    prod.name,
                                                                    style: TextStyle(
                                                                      color: isSelected ? const Color(0xFF38BDF8) : Colors.white,
                                                                      fontWeight: FontWeight.bold,
                                                                      fontSize: 13,
                                                                    ),
                                                                  ),
                                                                  const SizedBox(height: 2),
                                                                  Text(
                                                                    currencyFormatter.format(prod.price),
                                                                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                            Column(
                                                              crossAxisAlignment: CrossAxisAlignment.end,
                                                              mainAxisSize: MainAxisSize.min,
                                                              children: [
                                                                Container(
                                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                                  decoration: BoxDecoration(
                                                                    color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF0284C7).withOpacity(0.2),
                                                                    borderRadius: BorderRadius.circular(6),
                                                                  ),
                                                                  child: Text(
                                                                    '${prod.stock.toInt()} Pack',
                                                                    style: TextStyle(
                                                                      color: isSelected ? Colors.black : const Color(0xFF38BDF8),
                                                                      fontWeight: FontWeight.bold,
                                                                      fontSize: 12,
                                                                    ),
                                                                  ),
                                                                ),
                                                                if (prod.isiKarton > 0)
                                                                  Padding(
                                                                    padding: const EdgeInsets.only(top: 2),
                                                                    child: Text(
                                                                      '${_formatNumber(prod.stock / prod.isiKarton)} Ktn (@${prod.isiKarton})',
                                                                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontWeight: FontWeight.w500),
                                                                    ),
                                                                  ),
                                                              ],
                                                            ),
                                                            const SizedBox(width: 10),
                                                            ElevatedButton(
                                                              style: ElevatedButton.styleFrom(
                                                                backgroundColor: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF1E293B),
                                                                foregroundColor: isSelected ? Colors.black : const Color(0xFF38BDF8),
                                                                elevation: 0,
                                                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                                                minimumSize: Size.zero,
                                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                                shape: RoundedRectangleBorder(
                                                                  borderRadius: BorderRadius.circular(6),
                                                                  side: BorderSide(color: isSelected ? Colors.transparent : const Color(0xFF38BDF8)),
                                                                ),
                                                              ),
                                                              onPressed: () => _selectProduct(prod),
                                                              child: Text(
                                                                isSelected ? 'TERPILIH' : 'PILIH',
                                                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                                              ),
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

                                    // Tab 2: Stock Entry History Logs Grouped by Period & Week
                                    _buildHistoryTab(stockProvider),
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
        ],
      ),
        ),
        if (_isDraggingFile)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A).withOpacity(0.88),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFF2DD4BF), width: 2.5),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    Icon(Icons.cloud_upload_rounded, color: Color(0xFF2DD4BF), size: 64),
                    SizedBox(height: 14),
                    Text(
                      'Lepaskan File PDF / Foto Surat Jalan Odoo di Sini',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'W.A.V.I.S akan membaca daftar barang & qty secara otomatis untuk Anda review',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  List<String> _getAvailableHistoryMonths(List<StockEntry> entries) {
    final current = DateFormat('MM-yyyy').format(DateTime.now());
    final Set<String> months = {current};
    for (var e in entries) {
      if (e.monthYear.isNotEmpty) months.add(e.monthYear);
    }
    final list = months.toList();
    list.sort((a, b) {
      final partsA = a.split('-');
      final partsB = b.split('-');
      if (partsA.length == 2 && partsB.length == 2) {
        final keyA = '${partsA[1]}-${partsA[0]}';
        final keyB = '${partsB[1]}-${partsB[0]}';
        return keyB.compareTo(keyA);
      }
      return b.compareTo(a);
    });
    return ['SEMUA PERIODE', ...list];
  }

  String _formatMonthName(String monthYear) {
    if (monthYear == 'SEMUA PERIODE') return 'Semua Periode';
    try {
      final parts = monthYear.split('-');
      if (parts.length == 2) {
        final monthInt = int.tryParse(parts[0]) ?? 1;
        final yearStr = parts[1];
        const monthNames = [
          '', 'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
          'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'
        ];
        if (monthInt >= 1 && monthInt <= 12) {
          return '${monthNames[monthInt]} $yearStr ($monthYear)';
        }
      }
    } catch (_) {}
    return monthYear;
  }

  Future<String?> _showMonthYearPicker(BuildContext context, String currentMonthFilter) async {
    final now = DateTime.now();
    int tempYear = now.year;

    if (currentMonthFilter != 'SEMUA PERIODE' && currentMonthFilter.contains('-')) {
      final parts = currentMonthFilter.split('-');
      if (parts.length == 2) {
        tempYear = int.tryParse(parts[1]) ?? now.year;
      }
    }

    const months = [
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
                      onTap: () => Navigator.pop(ctx, filterValue),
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
                  onPressed: () => Navigator.pop(ctx, 'SEMUA PERIODE'),
                  child: const Text('Semua Periode', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold)),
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

  Widget _buildHistoryTab(StockProvider stockProvider) {
    if (stockProvider.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final allEntries = stockProvider.stockEntries;
    if (allEntries.isEmpty) {
      return const Center(
        child: Text('Belum ada riwayat entri stok.', style: TextStyle(color: Color(0xFF64748B))),
      );
    }

    final productProvider = Provider.of<ProductProvider>(context);
    final products = productProvider.products;

    final availableMonths = _getAvailableHistoryMonths(allEntries);
    if (!_hasAutoSelectedHistoryMonth) {
      _hasAutoSelectedHistoryMonth = true;
      if (!availableMonths.contains(_historyFilterMonthYear)) {
        final currentMonth = DateFormat('MM-yyyy').format(DateTime.now());
        _historyFilterMonthYear = availableMonths.contains(currentMonth)
            ? currentMonth
            : (availableMonths.length > 1 ? availableMonths[1] : 'SEMUA PERIODE');
      }
    }

    final filteredEntries = allEntries.where((e) {
      if (_historyFilterMonthYear == 'SEMUA PERIODE') return true;
      return e.monthYear == _historyFilterMonthYear;
    }).toList();

    double totalMonthQty = 0;
    double totalMonthCartons = 0;
    final Map<int, double> weekTotals = {1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0};
    final Map<int, double> weekCartons = {1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0};
    final Map<int, List<StockEntry>> groupedByWeek = {1: [], 2: [], 3: [], 4: [], 5: []};

    for (var entry in filteredEntries) {
      totalMonthQty += entry.qty;
      final c = _calculateEntryCarton(entry, products);
      totalMonthCartons += c;
      final w = entry.weekNumber;
      if (groupedByWeek.containsKey(w)) {
        groupedByWeek[w]!.add(entry);
        weekTotals[w] = (weekTotals[w] ?? 0.0) + entry.qty;
        weekCartons[w] = (weekCartons[w] ?? 0.0) + c;
      } else {
        groupedByWeek.putIfAbsent(w, () => []).add(entry);
        weekTotals[w] = (weekTotals[w] ?? 0.0) + entry.qty;
        weekCartons[w] = (weekCartons[w] ?? 0.0) + c;
      }
    }

    final allActiveWeeks = [1, 2, 3, 4, 5].where((w) => (groupedByWeek[w] ?? []).isNotEmpty).toList();
    final activeWeeks = _historyFilterWeek != null
        ? ((groupedByWeek[_historyFilterWeek!] ?? []).isNotEmpty ? [_historyFilterWeek!] : <int>[])
        : allActiveWeeks;

    final displayedQty = _historyFilterWeek != null
        ? (weekTotals[_historyFilterWeek!] ?? 0.0)
        : totalMonthQty;

    final displayedCartons = _historyFilterWeek != null
        ? (weekCartons[_historyFilterWeek!] ?? 0.0)
        : totalMonthCartons;

    final displayedEntriesCount = _historyFilterWeek != null
        ? (groupedByWeek[_historyFilterWeek!]?.length ?? 0)
        : filteredEntries.length;

    return Column(
      children: [
        // Top Filter & Summary Card (Compact 2-Row Design)
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Row 1: Total Input Summary (Left) & Compact Month Dropdown (Right)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        const Icon(Icons.inventory_2_outlined, color: Color(0xFF38BDF8), size: 16),
                        const SizedBox(width: 6),
                        Flexible(
                          child: RichText(
                            overflow: TextOverflow.ellipsis,
                            text: TextSpan(
                              style: const TextStyle(fontSize: 12.5, fontFamily: 'Roboto'),
                              children: [
                                const TextSpan(
                                  text: 'Total Input: ',
                                  style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.w500),
                                ),
                                TextSpan(
                                  text: '+${NumberFormat('#,###').format(displayedQty)} Pack',
                                  style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold),
                                ),
                                if (displayedCartons > 0) ...[
                                  const TextSpan(
                                    text: ' (',
                                    style: TextStyle(color: Color(0xFF94A3B8)),
                                  ),
                                  TextSpan(
                                    text: '${_formatNumber(displayedCartons)} Karton',
                                    style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold),
                                  ),
                                  const TextSpan(
                                    text: ')',
                                    style: TextStyle(color: Color(0xFF94A3B8)),
                                  ),
                                ],
                                TextSpan(
                                  text: ' • $displayedEntriesCount Entri',
                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () async {
                      final picked = await _showMonthYearPicker(context, _historyFilterMonthYear);
                      if (picked != null && mounted) {
                        setState(() {
                          _historyFilterMonthYear = picked;
                          _historyFilterWeek = null; // Reset week filter on month change
                        });
                      }
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: _historyFilterMonthYear != 'SEMUA PERIODE'
                              ? const Color(0xFF38BDF8)
                              : const Color(0xFF38BDF8).withOpacity(0.5),
                          width: _historyFilterMonthYear != 'SEMUA PERIODE' ? 1.2 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.calendar_month_rounded, color: Color(0xFF38BDF8), size: 14),
                          const SizedBox(width: 6),
                          Text(
                            _formatMonthName(_historyFilterMonthYear),
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11.5),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF38BDF8), size: 16),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Row 2: Weekly Breakdown Interactive Filter Pills (Semua & M1 .. M5)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // Pill: Semua Minggu (M1-M5)
                    InkWell(
                      onTap: () {
                        setState(() {
                          _historyFilterWeek = null;
                        });
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: _historyFilterWeek == null
                              ? const Color(0xFF0284C7).withOpacity(0.35)
                              : const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _historyFilterWeek == null
                                ? const Color(0xFF38BDF8)
                                : const Color(0xFF334155),
                            width: _historyFilterWeek == null ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_historyFilterWeek == null) ...[
                              const Icon(Icons.check_circle_rounded, color: Color(0xFF38BDF8), size: 12),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              'Semua: +${totalMonthQty.toInt()} Pack${totalMonthCartons > 0 ? ' (${_formatNumber(totalMonthCartons)} Ktn)' : ''}',
                              style: TextStyle(
                                color: _historyFilterWeek == null ? const Color(0xFF38BDF8) : Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Pills: M1 .. M5
                    ...[1, 2, 3, 4, 5].map((w) {
                      final isSelected = _historyFilterWeek == w;
                      final sumW = weekTotals[w] ?? 0.0;
                      final sumCartonW = weekCartons[w] ?? 0.0;
                      final hasData = (groupedByWeek[w] ?? []).isNotEmpty;

                      return InkWell(
                        onTap: () {
                          setState(() {
                            if (_historyFilterWeek == w) {
                              _historyFilterWeek = null; // Toggle back to all weeks
                            } else {
                              _historyFilterWeek = w;
                            }
                          });
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? const Color(0xFF0284C7).withOpacity(0.35)
                                : (hasData ? const Color(0xFF0284C7).withOpacity(0.12) : const Color(0xFF1E293B)),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: isSelected
                                  ? const Color(0xFF38BDF8)
                                  : (hasData ? const Color(0xFF0284C7).withOpacity(0.5) : const Color(0xFF334155)),
                              width: isSelected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isSelected) ...[
                                const Icon(Icons.check_circle_rounded, color: Color(0xFF38BDF8), size: 12),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                'M$w: +${sumW.toInt()} Pack${sumCartonW > 0 ? ' (${_formatNumber(sumCartonW)} Ktn)' : ''}',
                                style: TextStyle(
                                  color: isSelected
                                      ? const Color(0xFF38BDF8)
                                      : (hasData ? Colors.white : const Color(0xFF64748B)),
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          ),
        ),

        // List of Grouped Weekly Entries
        Expanded(
          child: filteredEntries.isEmpty
              ? const Center(
                  child: Text('Tidak ada entri stok pada periode ini.', style: TextStyle(color: Color(0xFF64748B))),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  itemCount: activeWeeks.length,
                  itemBuilder: (context, weekIdx) {
                    final w = activeWeeks[weekIdx];
                    final entriesInWeek = groupedByWeek[w]!;
                    final sumWeek = weekTotals[w] ?? 0.0;
                    final sumWeekCarton = weekCartons[w] ?? 0.0;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Weekly Header Bar (Sleek 30px bar)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: const BoxDecoration(
                              color: Color(0xFF1E293B),
                              borderRadius: BorderRadius.only(
                                topLeft: Radius.circular(9),
                                topRight: Radius.circular(9),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0284C7),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        'M$w',
                                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'MINGGU $w',
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12, letterSpacing: 0.5),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '(${entriesInWeek.length} Entri)',
                                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                                    ),
                                  ],
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.greenAccent.withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'Total M$w: +${sumWeek.toInt()} Pack${sumWeekCarton > 0 ? ' • ${_formatNumber(sumWeekCarton)} Karton' : ''}',
                                    style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 11),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Compact Rows in Week w (Table-Style Single Row ~40px)
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(6),
                            itemCount: entriesInWeek.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 4),
                            itemBuilder: (context, idx) {
                              final entry = entriesInWeek[idx];
                              final entryCarton = _calculateEntryCarton(entry, products);
                              final prod = _findProduct(products, entry.productId, entry.productName);
                              final isiKarton = prod?.isiKarton ?? 0;

                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: const Color(0xFF1E293B)),
                                ),
                                child: Row(
                                  children: [
                                    // Number Badge
                                    Container(
                                      width: 22,
                                      height: 22,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1E293B),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.4)),
                                      ),
                                      child: Text(
                                        '${idx + 1}',
                                        style: const TextStyle(
                                          color: Color(0xFF38BDF8),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 10.5,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),

                                    // Product Name & Date / Stock Pill
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Expanded(
                                            flex: 4,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  entry.productName,
                                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                                Text(
                                                  dateFormatter.format(entry.date),
                                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (entry.stockBefore != null) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF1E293B),
                                                borderRadius: BorderRadius.circular(4),
                                                border: Border.all(color: const Color(0xFF334155)),
                                              ),
                                              child: Text(
                                                '${entry.stockBefore!.toInt()} ➔ ${(entry.stockAfter ?? (entry.stockBefore! + entry.qty)).toInt()}',
                                                style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.w600),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),

                                    // Added Qty (Green Bold) & Karton Details
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '+${entry.qty.toInt()} Pack',
                                          style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 12.5),
                                        ),
                                        if (isiKarton > 0 && entryCarton > 0)
                                          Text(
                                            '${_formatNumber(entryCarton)} Karton (@$isiKarton)',
                                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.w600),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(width: 4),

                                    // Delete Action Button
                                    SizedBox(
                                      width: 28,
                                      height: 28,
                                      child: IconButton(
                                        padding: EdgeInsets.zero,
                                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 16),
                                        splashRadius: 14,
                                        onPressed: () async {
                                          final confirm = await showDialog<bool>(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              backgroundColor: const Color(0xFF1E293B),
                                              title: const Text('Hapus Entri Stok', style: TextStyle(color: Colors.white)),
                                              content: Text(
                                                'Apakah Anda yakin ingin menghapus entri stok "${entry.productName}" (+${entry.qty.toInt()} Pack)?',
                                                style: const TextStyle(color: Color(0xFF94A3B8)),
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.pop(ctx, false),
                                                  child: const Text('Batal', style: TextStyle(color: Color(0xFF64748B))),
                                                ),
                                                ElevatedButton(
                                                  style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                                                  onPressed: () => Navigator.pop(ctx, true),
                                                  child: const Text('Hapus'),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (confirm == true) {
                                            await stockProvider.deleteStockEntry(entry.id);
                                            if (mounted) {
                                              Provider.of<ProductProvider>(context, listen: false).fetchProducts();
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
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildScanDropBox(bool isMobile) {
    return InkWell(
      onTap: _isScanningDocument ? null : _pickIncomingDocument,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(isMobile ? 10 : 12),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A).withOpacity(0.85),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _isScanningDocument
                ? const Color(0xFF2DD4BF)
                : const Color(0xFF38BDF8).withOpacity(0.35),
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF2DD4BF).withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: _isScanningDocument
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Color(0xFF2DD4BF)),
                    )
                  : const Icon(Icons.document_scanner_rounded, color: Color(0xFF2DD4BF), size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _isScanningDocument ? 'Memindai Dokumen Odoo...' : 'Skim Barang Datang (PDF / Foto Odoo)',
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    kIsWeb
                        ? 'Drag & drop file PDF / gambar ke layar ini atau klik untuk pilih file'
                        : 'Klik untuk pilih PDF Odoo, galeri foto, atau kamera',
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded, color: Color(0xFF64748B), size: 14),
          ],
        ),
      ),
    );
  }

  Future<void> _pickIncomingDocument() async {
    if (_isScanningDocument) return;

    if (!kIsWeb) {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: const Color(0xFF1E293B),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (sheetCtx) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Scan Surat Jalan / PDF Barang Datang',
                    style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'PDF digital dibaca instan offline. Foto/gambar dibaca otomatis via MLKit.',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    leading: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFF2DD4BF)),
                    title: const Text('Pilih File PDF / Gambar', style: TextStyle(color: Colors.white)),
                    subtitle: const Text('PDF Odoo Order / Screenshot', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                    onTap: () async {
                      Navigator.pop(sheetCtx);
                      await _pickFromFilePicker();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF38BDF8)),
                    title: const Text('Pilih dari Galeri Foto', style: TextStyle(color: Colors.white)),
                    onTap: () async {
                      Navigator.pop(sheetCtx);
                      await _pickFromImagePicker(ImageSource.gallery);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFFF59E0B)),
                    title: const Text('Foto Langsung dengan Kamera', style: TextStyle(color: Colors.white)),
                    onTap: () async {
                      Navigator.pop(sheetCtx);
                      await _pickFromImagePicker(ImageSource.camera);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
      return;
    }

    await _pickFromFilePicker();
  }

  Future<void> _pickFromFilePicker() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      final bytes = picked.bytes;
      if (bytes == null || bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Gagal membaca isi file yang dipilih.'), backgroundColor: Colors.red),
          );
        }
        return;
      }
      await _processScannedDocumentBytes(bytes, picked.name);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal membuka pemilih file: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _pickFromImagePicker(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final xFile = await picker.pickImage(source: source, imageQuality: 95);
      if (xFile == null) return;
      final bytes = await xFile.readAsBytes();
      await _processScannedDocumentBytes(bytes, xFile.name);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengambil foto: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _processScannedDocumentBytes(Uint8List bytes, String fileName) async {
    if (_isScanningDocument) return;

    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    if (productProvider.products.isEmpty) {
      await productProvider.fetchProducts();
    }
    final products = List<Product>.from(productProvider.products);
    if (products.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Daftar produk belum tersedia untuk dicocokkan.'), backgroundColor: Colors.orange),
        );
      }
      return;
    }

    setState(() => _isScanningDocument = true);

    try {
      final scanResult = await IncomingGoodsScannerService.scanFile(
        bytes: bytes,
        fileName: fileName,
        products: products,
      );

      if (!mounted) return;
      setState(() => _isScanningDocument = false);

      if (scanResult.rawText.trim().isEmpty && scanResult.items.isEmpty) {
        final msg = (scanResult.failureMessage != null && scanResult.failureMessage!.trim().isNotEmpty)
            ? scanResult.failureMessage!
            : 'Teks tidak terbaca dari dokumen. Pastikan file PDF/foto jelas atau WA Gateway OCR aktif untuk scan foto di Web.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 6),
          ),
        );
        return;
      }

      await _showIncomingGoodsPreviewDialog(scanResult, products);
    } catch (e) {
      if (mounted) {
        setState(() => _isScanningDocument = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saat memindai dokumen: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _showIncomingGoodsPreviewDialog(
    IncomingGoodsScanResult scanResult,
    List<Product> products,
  ) async {
    final sortedProducts = List<Product>.from(products)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    DateTime previewDate = _selectedDate;
    int previewWeek = _selectedWeek;
    bool isSubmittingBatch = false;

    final rows = scanResult.items.map((item) {
      final qtyStr = item.qtyPack == item.qtyPack.truncateToDouble()
          ? item.qtyPack.toInt().toString()
          : item.qtyPack.toString();
      return _EditableScannedStockRow(
        extractedLabel: item.extractedName,
        rawLine: item.rawLine,
        confidenceScore: item.confidenceScore,
        selectedProduct: item.matchedProduct,
        qtyController: TextEditingController(text: qtyStr),
      );
    }).toList();

    if (rows.isEmpty) {
      rows.add(
        _EditableScannedStockRow(
          extractedLabel: 'Baris Manual (Hasil OCR belum terstruktur)',
          rawLine: '',
          confidenceScore: 0,
          selectedProduct: null,
          qtyController: TextEditingController(text: '0'),
        ),
      );
    }

    String methodBadgeText;
    Color methodBadgeColor;
    switch (scanResult.extractionMethod) {
      case 'PDF_TEXT':
        methodBadgeText = 'PDF Digital (Instan)';
        methodBadgeColor = const Color(0xFF10B981);
        break;
      case 'PDF_OCR':
        methodBadgeText = 'PDF Scan (OCR)';
        methodBadgeColor = const Color(0xFF38BDF8);
        break;
      default:
        methodBadgeText = kIsWeb ? 'Foto/Gambar (OCR Gateway)' : 'Foto/Gambar (OCR MLKit)';
        methodBadgeColor = const Color(0xFFF59E0B);
    }

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogCtx) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              final validCount = rows.where((r) {
                final q = double.tryParse(r.qtyController.text.replaceAll(',', '').trim()) ?? 0;
                return r.selectedProduct != null && q > 0;
              }).length;

              final totalPackPreview = rows.fold<double>(0, (sum, r) {
                final q = double.tryParse(r.qtyController.text.replaceAll(',', '').trim()) ?? 0;
                return sum + (q > 0 ? q : 0);
              });

              final totalKartonPreview = rows.fold<double>(0, (sum, r) {
                final q = double.tryParse(r.qtyController.text.replaceAll(',', '').trim()) ?? 0;
                final isi = r.selectedProduct?.isiKarton ?? 0;
                if (q > 0 && isi > 0) {
                  return sum + (q / isi);
                }
                return sum;
              });

              final totalKartonLabel = (totalKartonPreview - totalKartonPreview.roundToDouble()).abs() < 0.001
                  ? NumberFormat('#,###', 'id_ID').format(totalKartonPreview.round())
                  : totalKartonPreview.toStringAsFixed(1);

              return AlertDialog(
                backgroundColor: const Color(0xFF0F172A),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: const Color(0xFF2DD4BF).withOpacity(0.35)),
                ),
                titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.fact_check_rounded, color: Color(0xFF2DD4BF), size: 22),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Preview Skim Barang Datang',
                            style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: methodBadgeColor.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: methodBadgeColor.withOpacity(0.5)),
                          ),
                          child: Text(
                            methodBadgeText,
                            style: TextStyle(color: methodBadgeColor, fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          'File: ${scanResult.fileName}',
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                        ),
                        if (scanResult.orderNo != null && scanResult.orderNo!.isNotEmpty)
                          Text(
                            '• Ref Odoo: #${scanResult.orderNo}',
                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        if (scanResult.orderDateText != null && scanResult.orderDateText!.isNotEmpty)
                          Text(
                            '• Tgl Dokumen Odoo: ${scanResult.orderDateText} (Hanya Info)',
                            style: const TextStyle(color: Color(0xFF64748B), fontSize: 11.5),
                          ),
                      ],
                    ),
                  ],
                ),
                content: SizedBox(
                  width: 780,
                  height: MediaQuery.of(context).size.height * 0.68,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Default Tanggal & Minggu Input (Default: Tanggal Hari Ini / Form Aktif)
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white.withOpacity(0.08)),
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            InkWell(
                              onTap: isSubmittingBatch
                                  ? null
                                  : () async {
                                      final picked = await showDatePicker(
                                        context: context,
                                        initialDate: previewDate,
                                        firstDate: DateTime(2024),
                                        lastDate: DateTime(2030),
                                      );
                                      if (picked != null) {
                                        setDialogState(() {
                                          previewDate = picked;
                                          previewWeek = _weekOfDate(picked);
                                        });
                                      }
                                    },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.calendar_today_rounded, color: Color(0xFF38BDF8), size: 14),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Tgl Input Stok: ${dateFormatter.format(previewDate)}',
                                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: Colors.white.withOpacity(0.1)),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<int>(
                                  value: previewWeek,
                                  dropdownColor: const Color(0xFF1E293B),
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                  items: [1, 2, 3, 4, 5]
                                      .map((w) => DropdownMenuItem<int>(value: w, child: Text('Minggu $w')))
                                      .toList(),
                                  onChanged: isSubmittingBatch
                                      ? null
                                      : (val) {
                                          if (val != null) setDialogState(() => previewWeek = val);
                                        },
                                ),
                              ),
                            ),
                            Text(
                              'Total Preview: ${NumberFormat('#,###', 'id_ID').format(totalPackPreview.toInt())} Pack • $totalKartonLabel Ktn (${rows.length} baris)',
                              style: const TextStyle(color: Color(0xFF2DD4BF), fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Daftar Item Hasil Scan
                      Expanded(
                        child: ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final row = rows[idx];
                            final qtyVal = double.tryParse(row.qtyController.text.replaceAll(',', '').trim()) ?? 0;
                            final prod = row.selectedProduct;
                            final isiKarton = prod?.isiKarton ?? 0;
                            final kartonText = (isiKarton > 0 && qtyVal > 0)
                                ? '${(qtyVal / isiKarton).toStringAsFixed(qtyVal % isiKarton == 0 ? 0 : 1)} Ktn (@$isiKarton)'
                                : '';
                            final isMatched = prod != null;

                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isMatched
                                      ? const Color(0xFF2DD4BF).withOpacity(0.35)
                                      : const Color(0xFFF59E0B).withOpacity(0.55),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: isMatched
                                              ? const Color(0xFF10B981).withOpacity(0.16)
                                              : const Color(0xFFF59E0B).withOpacity(0.16),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          isMatched ? '#${idx + 1} Cocok' : '#${idx + 1} Pilih Manual',
                                          style: TextStyle(
                                            color: isMatched ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Hasil Scan: ${row.extractedLabel}',
                                          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12, fontWeight: FontWeight.w500),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Hapus baris ini',
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: isSubmittingBatch || rows.length <= 1
                                            ? null
                                            : () {
                                                setDialogState(() {
                                                  final removed = rows.removeAt(idx);
                                                  removed.qtyController.dispose();
                                                });
                                              },
                                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 5,
                                        child: DropdownButtonFormField<String>(
                                          value: prod?.id,
                                          isExpanded: true,
                                          dropdownColor: const Color(0xFF0F172A),
                                          style: const TextStyle(color: Colors.white, fontSize: 12.5),
                                          decoration: InputDecoration(
                                            labelText: 'Produk Database',
                                            labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                            filled: true,
                                            fillColor: const Color(0xFF0F172A),
                                            isDense: true,
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                            border: OutlineInputBorder(
                                              borderRadius: BorderRadius.circular(8),
                                              borderSide: BorderSide.none,
                                            ),
                                          ),
                                          hint: const Text('-- Pilih Produk --', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                                          items: sortedProducts.map((p) {
                                            return DropdownMenuItem<String>(
                                              value: p.id,
                                              child: Text(
                                                p.name,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(color: Colors.white, fontSize: 12.5),
                                              ),
                                            );
                                          }).toList(),
                                          onChanged: isSubmittingBatch
                                              ? null
                                              : (newId) {
                                                  if (newId == null) return;
                                                  final pickedProd = sortedProducts.firstWhere((p) => p.id == newId);
                                                  setDialogState(() => row.selectedProduct = pickedProd);
                                                },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 2,
                                        child: TextFormField(
                                          controller: row.qtyController,
                                          enabled: !isSubmittingBatch,
                                          keyboardType: TextInputType.number,
                                          style: const TextStyle(
                                            color: Color(0xFF2DD4BF),
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                          decoration: InputDecoration(
                                            labelText: 'Qty (Pack)',
                                            labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                            filled: true,
                                            fillColor: const Color(0xFF0F172A),
                                            isDense: true,
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                            border: OutlineInputBorder(
                                              borderRadius: BorderRadius.circular(8),
                                              borderSide: BorderSide.none,
                                            ),
                                          ),
                                          onChanged: (_) => setDialogState(() {}),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (prod != null) ...[
                                    const SizedBox(height: 6),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'Stok sekarang: ${prod.stock.toInt()} Pack → Setelah simpan: ${(prod.stock + (qtyVal > 0 ? qtyVal : 0)).toInt()} Pack',
                                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                        ),
                                        if (kartonText.isNotEmpty)
                                          Text(
                                            kartonText,
                                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.w600),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: isSubmittingBatch
                                ? null
                                : () {
                                    setDialogState(() {
                                      rows.add(
                                        _EditableScannedStockRow(
                                          extractedLabel: 'Baris Tambahan Manual',
                                          rawLine: '',
                                          confidenceScore: 0,
                                          selectedProduct: null,
                                          qtyController: TextEditingController(text: '0'),
                                        ),
                                      );
                                    });
                                  },
                            icon: const Icon(Icons.add_circle_outline_rounded, size: 16, color: Color(0xFF38BDF8)),
                            label: const Text('Tambah Baris Manual', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12)),
                          ),
                        ],
                      ),
                      if (scanResult.rawText.trim().isNotEmpty)
                        Theme(
                          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                          child: ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            dense: true,
                            collapsedIconColor: const Color(0xFF64748B),
                            iconColor: const Color(0xFF38BDF8),
                            title: const Text(
                              'Lihat Teks Mentah Hasil Scan',
                              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                            ),
                            children: [
                              Container(
                                width: double.infinity,
                                constraints: const BoxConstraints(maxHeight: 110),
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF020617),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: SingleChildScrollView(
                                  child: SelectableText(
                                    scanResult.rawText,
                                    style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10.5, fontFamily: 'monospace'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                actions: [
                  TextButton(
                    onPressed: isSubmittingBatch ? null : () => Navigator.pop(dialogCtx),
                    child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2DD4BF),
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: isSubmittingBatch || validCount == 0
                        ? null
                        : () async {
                            setDialogState(() => isSubmittingBatch = true);
                            final stockProvider = Provider.of<StockProvider>(this.context, listen: false);
                            final productProvider = Provider.of<ProductProvider>(this.context, listen: false);
                            final monthYear = DateFormat('MM-yyyy').format(previewDate);

                            int savedCount = 0;
                            double savedPackTotal = 0;
                            final Map<String, double> runningAddedByKodeInduk = {};

                            for (final row in rows) {
                              final prod = row.selectedProduct;
                              final qty = double.tryParse(row.qtyController.text.replaceAll(',', '').trim()) ?? 0;
                              if (prod == null || qty <= 0) continue;

                              final priorAdded = runningAddedByKodeInduk[prod.kodeInduk] ?? 0.0;
                              final stockBefore = prod.stock + priorAdded;
                              final stockAfter = stockBefore + qty;

                              final entry = StockEntry(
                                id: '',
                                productId: prod.id,
                                productName: prod.name,
                                price: prod.price,
                                date: previewDate,
                                monthYear: monthYear,
                                weekNumber: previewWeek,
                                qty: qty,
                                stockBefore: stockBefore,
                                stockAfter: stockAfter,
                              );

                              final ok = await stockProvider.saveStockEntry(entry);
                              if (ok) {
                                runningAddedByKodeInduk[prod.kodeInduk] = priorAdded + qty;
                                savedCount++;
                                savedPackTotal += qty;
                              }
                            }

                            await productProvider.fetchProducts();

                            if (mounted) {
                              setState(() {
                                _selectedDate = previewDate;
                                _selectedWeek = previewWeek;
                              });
                            }

                            if (dialogCtx.mounted) {
                              Navigator.pop(dialogCtx);
                            }

                            if (mounted) {
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Konfirmasi berhasil: $savedCount item (+${savedPackTotal.toInt()} Pack) masuk ke stok Minggu $previewWeek!',
                                  ),
                                  backgroundColor: Colors.teal,
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          },
                    icon: isSubmittingBatch
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                          )
                        : const Icon(Icons.check_circle_rounded, size: 18),
                    label: Text(
                      isSubmittingBatch ? 'Menyimpan...' : 'Konfirmasi & Simpan ($validCount Item)',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      for (final row in rows) {
        row.qtyController.dispose();
      }
    }
  }
}

class _EditableScannedStockRow {
  final String extractedLabel;
  final String rawLine;
  final int confidenceScore;
  Product? selectedProduct;
  final TextEditingController qtyController;

  _EditableScannedStockRow({
    required this.extractedLabel,
    required this.rawLine,
    required this.confidenceScore,
    required this.selectedProduct,
    required this.qtyController,
  });
}
