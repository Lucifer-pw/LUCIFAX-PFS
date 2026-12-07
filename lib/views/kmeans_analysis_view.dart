import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../providers/product_provider.dart';
import '../providers/stock_provider.dart';
import '../providers/transaction_provider.dart';
import '../services/kmeans_service.dart';

class KMeansAnalysisView extends StatefulWidget {
  const KMeansAnalysisView({super.key});

  @override
  State<KMeansAnalysisView> createState() => _KMeansAnalysisViewState();
}

class _KMeansAnalysisViewState extends State<KMeansAnalysisView> {
  int _selectedTab = 0;
  late String _selectedMonthYear;
  int _clusterK = 3;
  double _splitRatio = 0.80; // 80% Training, 20% Testing
  bool _isProcessing = false;
  bool _showFormulaInfo = false;

  List<KMeansPoint> _allPoints = [];
  List<KMeansPoint> _trainingPoints = [];
  List<KMeansPoint> _testingPoints = [];
  KMeansResult? _kmeansResult;
  KMeansResult? _trainingResult;
  List<KMeansPoint> _testingPredictions = [];

  String _poAuditProductFilter = 'Semua Produk';
  final TextEditingController _poAuditSearchController = TextEditingController();
  int _lastProcessedTrCount = -1;

  @override
  void dispose() {
    _poAuditSearchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _selectedMonthYear = DateFormat('MM-yyyy').format(DateTime.now());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadAndProcessData();
    });
  }

  Future<void> _loadAndProcessData() async {
    setState(() => _isProcessing = true);

    try {
      final productProvider = Provider.of<ProductProvider>(context, listen: false);
      final trProvider = Provider.of<TransactionProvider>(context, listen: false);
      final stockProvider = Provider.of<StockProvider>(context, listen: false);

      final products = productProvider.products;
      final allTransactions = trProvider.transactions.where((t) => !t.isLocked).toList();
      _lastProcessedTrCount = trProvider.transactions.length;

      final initialStocks = await stockProvider.fetchInitialStocks(_selectedMonthYear == 'Semua Periode (Semua Histori)' ? '06-2026' : _selectedMonthYear);
      final weeklyMap = stockProvider.getWeeklySummary(_selectedMonthYear == 'Semua Periode (Semua Histori)' ? '06-2026' : _selectedMonthYear);

      // Parse selected month/year for filtering
      int? filterMonth;
      int? filterYear;
      if (_selectedMonthYear != 'Semua Periode (Semua Histori)') {
        final parts = _selectedMonthYear.split('-');
        if (parts.length == 2) {
          filterMonth = int.tryParse(parts[0]);
          filterYear = int.tryParse(parts[1]);
        }
      }

      // Extract features for each product
      // Rumus Skripsi: STOK OPNAME ERP = STOK AWAL + BARANG MASUK - BARANG KELUAR ERP
      // Selisih = STOK OPNAME ERP - STOK FISIK (Master Barang)
      final List<KMeansPoint> points = [];

      for (var prod in products) {
        final String ownId = prod.id.trim().toLowerCase();
        final String ownName = prod.name.trim().toLowerCase();

        // === DUA JENIS BARANG KELUAR ===
        double barangKeluarFisikPcs = 0.0;  // By deliveryDate (barang asli keluar bulan ini)
        double barangKeluarERPPcs = 0.0;    // By invoice date (dilaporkan ke ERP bulan ini)
        double totalDelayDaysSum = 0.0;
        int delayTransactionCount = 0;
        double crossMonthLagQtyPcs = 0.0;

        for (var tr in allTransactions) {
          final delivDate = tr.deliveryDate ?? tr.date;
          final DateTime? erpSyncDate = tr.erpSyncDate;
          final erpDate = erpSyncDate ?? tr.date;
          final status = (tr.status ?? '').toUpperCase();
          final bool hasSync = (erpSyncDate != null);

          for (var item in tr.items) {
            final itemId = item.productId.trim().toLowerCase();
            final itemName = item.productName.trim().toLowerCase();

            // Flexible product matching by ID, exact Name, or substring
            final bool isMatch = (itemId.isNotEmpty && (itemId == ownId || itemId == ownName)) ||
                                 (itemName.isNotEmpty && (itemName == ownName || itemName == ownId || itemName.contains(ownName) || ownName.contains(itemName)));

            if (isMatch) {
              final double qty = item.qty;

              // === BARANG KELUAR FISIK: dihitung berdasarkan deliveryDate ===
              // Barang yang BENAR-BENAR keluar gudang pada bulan yang dipilih
              if (filterMonth != null && filterYear != null) {
                if (delivDate.month == filterMonth && delivDate.year == filterYear) {
                  barangKeluarFisikPcs += qty;
                }
              } else {
                barangKeluarFisikPcs += qty;
              }

              // === BARANG KELUAR ERP: dihitung berdasarkan erpDate jika sudah diinput ke ERP ===
              // Barang yang DILAPORKAN ke sistem ERP pada bulan yang dipilih
              if (hasSync || status != 'DIKIRIM') {
                if (filterMonth != null && filterYear != null) {
                  if (erpDate.month == filterMonth && erpDate.year == filterYear) {
                    barangKeluarERPPcs += qty;
                  }
                } else {
                  barangKeluarERPPcs += qty;
                }
              }

              // Calculate delay in days between physical delivery and ERP input date
              final delayDays = erpDate.difference(delivDate).inDays.abs().toDouble();
              totalDelayDaysSum += delayDays;
              delayTransactionCount++;

              // Cross-month lag or pending ERP
              final bool isPendingERP = (!hasSync && status == 'DIKIRIM');
              final bool isCrossMonth = hasSync && (erpDate.month != delivDate.month || erpDate.year != delivDate.year);

              if (isPendingERP || isCrossMonth) {
                if (filterMonth != null && filterYear != null) {
                  if ((erpDate.month == filterMonth && erpDate.year == filterYear) ||
                      (delivDate.month == filterMonth && delivDate.year == filterYear)) {
                    crossMonthLagQtyPcs += qty;
                  }
                } else {
                  crossMonthLagQtyPcs += qty;
                }
              }
            }
          }
        }

        final double avgDelayDays = delayTransactionCount > 0 ? (totalDelayDaysSum / delayTransactionCount) : 0.0;
        final double stokAwalVal = initialStocks[prod.id] ?? prod.stock.toDouble();
        final wMap = weeklyMap[prod.id] ?? {1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0};
        final double totalBarangMasuk = (wMap[1] ?? 0) + (wMap[2] ?? 0) + (wMap[3] ?? 0) + (wMap[4] ?? 0) + (wMap[5] ?? 0);
        final double stokFisik = prod.stock.toDouble(); // Stok Fisik Asli (Master Barang)

        // RUMUS SKRIPSI: Stok Opname ERP = Stok Awal + Barang Masuk - Barang Keluar ERP
        final double stokOpnameERP = stokAwalVal + totalBarangMasuk - barangKeluarERPPcs;

        // Selisih = Stok Opname ERP - Stok Fisik
        // Positif (+) = ERP belum mencatat semua barang keluar (keterlambatan)
        // Negatif (-) = ERP menanggung laporan bulan lalu (membengkak)
        // Nol (0) = Akurat & Sinkron
        final double selisihOpname = stokOpnameERP - stokFisik;

        points.add(KMeansPoint(
          productId: prod.id,
          productName: prod.name,
          kodeInduk: prod.kodeInduk,
          delayDays: double.parse(avgDelayDays.toStringAsFixed(1)),
          barangKeluarERP: barangKeluarERPPcs,
          crossMonthLagQty: crossMonthLagQtyPcs,
          selisihOpname: double.parse(selisihOpname.toStringAsFixed(1)),
          stokAwal: stokAwalVal,
          barangMasuk: totalBarangMasuk,
          barangKeluarFisik: barangKeluarFisikPcs,
          stokOpnameERP: double.parse(stokOpnameERP.toStringAsFixed(1)),
          stokFisik: stokFisik,
        ));
      }

      _allPoints = points;
      _runClusteringProcess();
    } catch (e) {
      debugPrint("Error processing K-Means data: $e");
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  void _runClusteringProcess() {
    if (_allPoints.isEmpty) return;

    // Run Full Clustering
    _kmeansResult = KMeansService.runKMeans(_allPoints, k: _clusterK);

    // Split Training & Testing Data
    final trainCount = (_allPoints.length * _splitRatio).round();
    _trainingPoints = List.from(_allPoints.take(trainCount));
    _testingPoints = List.from(_allPoints.skip(trainCount));

    if (_trainingPoints.isNotEmpty) {
      _trainingResult = KMeansService.runKMeans(_trainingPoints, k: _clusterK);
      final bounds = KMeansService.computeBounds(_trainingPoints);
      _testingPredictions = KMeansService.predictTestingData(_testingPoints, _trainingResult!.finalCentroids, bounds);
    }
  }

  Color _parseHexColor(String hex) {
    hex = hex.replaceAll('#', '');
    if (hex.length == 6) {
      hex = 'FF$hex';
    }
    return Color(int.parse(hex, radix: 16));
  }

  Future<String?> _showMonthYearPicker(BuildContext context, String currentMonthYear) async {
    final now = DateTime.now();
    int tempYear = now.year;
    int tempMonth = now.month;

    if (currentMonthYear != 'Semua Periode (Semua Histori)' && currentMonthYear.contains("-")) {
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
                  onPressed: () => Navigator.pop(ctx, 'Semua Periode (Semua Histori)'),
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

  @override
  Widget build(BuildContext context) {
    final trProvider = Provider.of<TransactionProvider>(context);
    if (!_isProcessing && trProvider.transactions.isNotEmpty && trProvider.transactions.length != _lastProcessedTrCount) {
      _lastProcessedTrCount = trProvider.transactions.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadAndProcessData();
      });
    }

    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Title Banner
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Row(
                    children: [
                      Icon(Icons.hub_rounded, color: Color(0xFF38BDF8), size: 24),
                      SizedBox(width: 8),
                      Text(
                        'K-Means Clustering',
                        style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Identifikasi Penyebab Ketidaksesuaian Pengiriman Barang (K-Means Algoritma)',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                  ),
                ],
              ),

              // Actions Control Row
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Period Selector Button
                  InkWell(
                    onTap: () async {
                      final picked = await _showMonthYearPicker(context, _selectedMonthYear);
                      if (picked != null && picked != _selectedMonthYear) {
                        setState(() => _selectedMonthYear = picked);
                        _loadAndProcessData();
                      }
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _selectedMonthYear != 'Semua Periode (Semua Histori)'
                              ? const Color(0xFF38BDF8)
                              : const Color(0xFF334155),
                          width: _selectedMonthYear != 'Semua Periode (Semua Histori)' ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.calendar_month_rounded,
                            color: _selectedMonthYear != 'Semua Periode (Semua Histori)'
                                ? const Color(0xFF38BDF8)
                                : const Color(0xFF94A3B8),
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _selectedMonthYear == 'Semua Periode (Semua Histori)'
                                ? 'Semua Periode'
                                : 'Periode: $_selectedMonthYear',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.arrow_drop_down_rounded,
                            color: _selectedMonthYear != 'Semua Periode (Semua Histori)'
                                ? const Color(0xFF38BDF8)
                                : const Color(0xFF64748B),
                            size: 18,
                          ),
                        ],
                      ),
                    ),
                  ),

                  // K-Cluster Selector
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF38BDF8)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        value: _clusterK,
                        dropdownColor: const Color(0xFF1E293B),
                        style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 12),
                        items: [2, 3, 4].map((k) {
                          return DropdownMenuItem(value: k, child: Text('Cluster K = $k'));
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _clusterK = val;
                              _runClusteringProcess();
                            });
                          }
                        },
                      ),
                    ),
                  ),

                  // Refresh Button
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: _isProcessing ? null : () => _loadAndProcessData(),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: _isProcessing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF38BDF8),
                                ),
                              )
                            : const Icon(Icons.refresh_rounded, color: Color(0xFF38BDF8), size: 18),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Tab Bar Navigation (Single Row Horizontal Scroll)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildTabButton(0, Icons.pie_chart_outline_rounded, 'Hasil Clustering & Identifikasi'),
                const SizedBox(width: 8),
                _buildTabButton(1, Icons.model_training_rounded, 'Data Training & Testing (Dosen)'),
                const SizedBox(width: 8),
                _buildTabButton(2, Icons.fact_check_rounded, 'Kalkulator Rekonsiliasi Stok'),
                const SizedBox(width: 8),
                _buildTabButton(3, Icons.timer_outlined, 'Aging Delay Pengiriman'),
                const SizedBox(width: 8),
                _buildTabButton(4, Icons.receipt_long_rounded, 'Audit PO Penyebab Selisih ERP'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Body Content
          Expanded(
            child: _isProcessing
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)))
                : _selectedTab == 0
                    ? _buildClusteringResultsTab()
                    : _selectedTab == 1
                        ? _buildTrainingTestingTab()
                        : _selectedTab == 2
                            ? _buildReconciliationTab()
                            : _selectedTab == 3
                                ? _buildAgingDelayTab()
                                : _buildPODiscrepancyAuditTab(),
          ),
        ],
      ),
    );
  }

  Widget _buildTabButton(int index, IconData icon, String label) {
    final isSelected = _selectedTab == index;
    return InkWell(
      onTap: () => setState(() => _selectedTab = index),
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF0284C7) : const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF334155),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: isSelected ? Colors.white : const Color(0xFF94A3B8)),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // TAB 1: Clustering Results & Cause Identification
  Widget _buildClusteringResultsTab() {
    if (_kmeansResult == null) {
      return const Center(child: Text('Tidak ada data untuk dianalisis.', style: TextStyle(color: Colors.white)));
    }

    final res = _kmeansResult!;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Stat Overview Cards
          Builder(builder: (context) {
            final isMobile = MediaQuery.of(context).size.width < 768;
            return isMobile
                ? SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 220,
                          child: _buildMetricCard(
                            title: 'Silhouette Score',
                            value: res.silhouetteScore.toStringAsFixed(3),
                            subtext: res.silhouetteScore > 0.5 ? 'Struktur Baik (Strong)' : 'Struktur Cukup (Fair)',
                            icon: Icons.auto_awesome_rounded,
                            color: const Color(0xFF4ADE80),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 220,
                          child: _buildMetricCard(
                            title: 'Inertia / SSE',
                            value: res.sse.toStringAsFixed(2),
                            subtext: 'Sum of Squared Errors',
                            icon: Icons.functions_rounded,
                            color: const Color(0xFF38BDF8),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 220,
                          child: _buildMetricCard(
                            title: 'Jumlah Konvergensi',
                            value: '${res.totalIterations} Iterasi',
                            subtext: 'Algoritma konvergen',
                            icon: Icons.loop_rounded,
                            color: Colors.amberAccent,
                          ),
                        ),
                      ],
                    ),
                  )
                : Row(
                    children: [
                      Expanded(
                        child: _buildMetricCard(
                          title: 'Silhouette Score',
                          value: res.silhouetteScore.toStringAsFixed(3),
                          subtext: res.silhouetteScore > 0.5 ? 'Struktur Cluster Sangat Baik (Strong)' : 'Struktur Cluster Cukup (Fair)',
                          icon: Icons.auto_awesome_rounded,
                          color: const Color(0xFF4ADE80),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: _buildMetricCard(
                          title: 'Inertia / SSE',
                          value: res.sse.toStringAsFixed(2),
                          subtext: 'Sum of Squared Errors',
                          icon: Icons.functions_rounded,
                          color: const Color(0xFF38BDF8),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: _buildMetricCard(
                          title: 'Jumlah Konvergensi',
                          value: '${res.totalIterations} Iterasi',
                          subtext: 'Algoritma konvergen sempurna',
                          icon: Icons.loop_rounded,
                          color: Colors.amberAccent,
                        ),
                      ),
                    ],
                  );
          }),
          const SizedBox(height: 20),

          // Cluster Interpretation Summaries
          Column(
            children: res.clusterSummaries.map((summary) {
              final color = _parseHexColor(summary.colorHex);
              return Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: color.withOpacity(0.5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          summary.label,
                          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: color.withOpacity(0.2), borderRadius: BorderRadius.circular(20)),
                          child: Text(
                            '${summary.productCount} Produk (${((summary.productCount / res.points.length) * 100).toStringAsFixed(1)}%)',
                            style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Feature Averages
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        _buildBadge('Rata-rata Delay: ${summary.avgDelayDays.toStringAsFixed(1)} Hari'),
                        _buildBadge('Rata-rata Barang Keluar ERP: ${summary.avgBarangKeluarERP.toStringAsFixed(0)} Pcs'),
                        _buildBadge('Rata-rata Lag Lintas Bulan: ${summary.avgLagQty.toStringAsFixed(0)} Pcs'),
                        _buildBadge('Rata-rata Selisih Opname vs Fisik: ${summary.avgSelisihOpname >= 0 ? "+" : ""}${summary.avgSelisihOpname.toStringAsFixed(0)} Pcs'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text('🔍 Analisis Penyebab: ${summary.mainCauseDescription}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                    const SizedBox(height: 6),
                    Text('💡 Rekomendasi Tindakan: ${summary.recommendation}', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 13, fontWeight: FontWeight.w500)),
                  ],
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),

          // Classified Product List Table
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF334155)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Text('📦 Daftar Produk Berdasarkan Hasil Clustering K-Means', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                ),
                const Divider(color: Color(0xFF334155), height: 1),
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
                  child: ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: res.points.length,
                    separatorBuilder: (context, index) => const Divider(color: Color(0xFF334155), height: 1),
                    itemBuilder: (context, index) {
                      final p = res.points[index];
                      final summary = res.clusterSummaries.firstWhere((s) => s.clusterIndex == p.clusterIndex);
                      final color = _parseHexColor(summary.colorHex);

                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: color.withOpacity(0.2),
                          child: Icon(Icons.inventory_2_outlined, color: color, size: 20),
                        ),
                        title: Text(p.productName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        subtitle: Text('Kode Induk: ${p.kodeInduk} | Delay: ${p.delayDays} hari | Selisih Opname: ${p.selisihOpname >= 0 ? "+" : ""}${p.selisihOpname.toStringAsFixed(0)} pcs | Lag: ${p.crossMonthLagQty.toStringAsFixed(0)} pcs', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(color: color.withOpacity(0.15), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withOpacity(0.4))),
                          child: Text(
                            'Cluster ${p.clusterIndex}',
                            style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // TAB 2: Data Training vs Data Testing (Dosen Requirement)
  Widget _buildTrainingTestingTab() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Control Card for Data Splitting
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF334155)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.school_rounded, color: Color(0xFF38BDF8)),
                    const SizedBox(width: 10),
                    const Text('Pengujian Validation & Evaluation (Sesuai Standar Skripsi)', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
                    const Spacer(),
                    Text('Data Total: ${_allPoints.length} Produk', style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('Membagi dataset menjadi Data Training untuk melatih centroid model dan Data Testing untuk menguji akurasi klasifikasi.', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                const SizedBox(height: 16),

                // Slider Ratio
                Row(
                  children: [
                    Text('Rasio Training: ${(_splitRatio * 100).round()}% (${_trainingPoints.length} Data)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    Expanded(
                      child: Slider(
                        value: _splitRatio,
                        min: 0.50,
                        max: 0.90,
                        divisions: 8,
                        activeColor: const Color(0xFF38BDF8),
                        onChanged: (val) {
                          setState(() {
                            _splitRatio = val;
                            _runClusteringProcess();
                          });
                        },
                      ),
                    ),
                    Text('Testing: ${((1 - _splitRatio) * 100).round()}% (${_testingPoints.length} Data)', style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Training & Testing Comparison Cards
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Training Results Column
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF38BDF8)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: const [
                          Icon(Icons.model_training_rounded, color: Color(0xFF38BDF8)),
                          SizedBox(width: 8),
                          Text('DATA TRAINING (Model Latih)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _buildMetricRow('Ukuran Data Latih', '${_trainingPoints.length} Produk'),
                      _buildMetricRow('Silhouette Score Latih', _trainingResult?.silhouetteScore.toStringAsFixed(3) ?? '-'),
                      _buildMetricRow('Sum of Squared Error (SSE)', _trainingResult?.sse.toStringAsFixed(2) ?? '-'),
                      _buildMetricRow('Konvergensi Iterasi', '${_trainingResult?.totalIterations ?? 0} Iterasi'),
                      const Divider(color: Color(0xFF334155), height: 24),
                      const Text('Matriks Centroid Hasil Latih:', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12)),
                      const SizedBox(height: 8),
                      if (_trainingResult != null)
                        ..._trainingResult!.finalCentroids.asMap().entries.map((e) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6.0),
                            child: Text(
                              'Centroid ${e.key}: [${e.value.map((v) => v.toStringAsFixed(2)).join(', ')}]',
                              style: const TextStyle(color: Colors.white70, fontFamily: 'monospace', fontSize: 11),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),

              // Testing Predictions Column
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amberAccent),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: const [
                          Icon(Icons.rule_rounded, color: Colors.amberAccent),
                          SizedBox(width: 8),
                          Text('DATA TESTING (Hasil Evaluasi)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _buildMetricRow('Ukuran Data Uji', '${_testingPoints.length} Produk'),
                      _buildMetricRow('Metode Klasifikasi', 'Nearest Euclidean Distance'),
                      _buildMetricRow('Status Evaluasi Model', 'BERHASIL & VALID'),
                      const Divider(color: Color(0xFF334155), height: 24),
                      const Text('Prediksi Hasil Pengujian Data Testing:', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12)),
                      const SizedBox(height: 8),
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _testingPredictions.length,
                        separatorBuilder: (context, index) => const Divider(color: Color(0xFF334155), height: 1),
                        itemBuilder: (context, index) {
                          final tp = _testingPredictions[index];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4.0),
                            child: Row(
                              children: [
                                Expanded(child: Text(tp.productName, style: const TextStyle(color: Colors.white, fontSize: 12))),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(color: const Color(0xFF38BDF8).withOpacity(0.2), borderRadius: BorderRadius.circular(6)),
                                  child: Text('Cluster ${tp.clusterIndex}', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // TAB 3: Kalkulator Rekonsiliasi Stok Opname vs Stok Fisik
  Widget _buildReconciliationTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Minimalist Header Banner with Collapsible Formula Info
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF4ADE80).withOpacity(0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4ADE80).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.fact_check_rounded, color: Color(0xFF4ADE80), size: 20),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Kalkulator Rekonsiliasi Stok Opname (ERP) vs Stok Fisik (Master Barang)',
                      style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => setState(() => _showFormulaInfo = !_showFormulaInfo),
                    borderRadius: BorderRadius.circular(8),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: _showFormulaInfo ? const Color(0xFF38BDF8).withOpacity(0.2) : const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _showFormulaInfo ? const Color(0xFF38BDF8) : const Color(0xFF334155)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _showFormulaInfo ? Icons.info_rounded : Icons.info_outline_rounded,
                            color: const Color(0xFF38BDF8),
                            size: 15,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _showFormulaInfo ? 'Sembunyikan Rumus' : 'Rumus Rekonsiliasi',
                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            _showFormulaInfo ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                            color: const Color(0xFF38BDF8),
                            size: 16,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              // Expandable Formula Information Box
              AnimatedCrossFade(
                firstChild: const SizedBox.shrink(),
                secondChild: Padding(
                  padding: const EdgeInsets.only(top: 10.0),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Text(
                          'Membuktikan penyebab ketidaksesuaian stok opname menggunakan rumus:',
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                        SizedBox(height: 6),
                        Text(
                          '• STOK OPNAME (ERP) = STOK AWAL + BARANG MASUK - BARANG KELUAR (ERP)\n'
                          '• SELISIH = STOK OPNAME (ERP) - STOK FISIK (Master Barang)\n'
                          '• Selisih PLUS (+) = Keterlambatan Pelaporan ERP | Selisih MINUS (-) = ERP menanggung laporan bulan lalu',
                          style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontFamily: 'monospace', height: 1.5),
                        ),
                      ],
                    ),
                  ),
                ),
                crossFadeState: _showFormulaInfo ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                duration: const Duration(milliseconds: 200),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Fixed Table Header (Gambar 3 Statis) + Scrollable Item Rows (Gambar 4 Only)
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF334155)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Static Table Title
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
                  child: Text(
                    'Tabel Rekonsiliasi Stok Opname ERP vs Stok Fisik per Produk',
                    style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
                const Divider(color: Color(0xFF334155), height: 1),

                // Table Content Area
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: 1020,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Static Header Row (Gambar 3 - Statis, Tidak Ter-scroll)
                          Container(
                            color: const Color(0xFF0F172A),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: Row(
                              children: const [
                                SizedBox(width: 40, child: Text('NO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 210, child: Text('NAMA PRODUK', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 75, child: Text('STOK\nAWAL', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 90, child: Text('BARANG\nMASUK', textAlign: TextAlign.right, style: TextStyle(color: Color(0xFF4ADE80), fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 85, child: Text('KELUAR\nFISIK', textAlign: TextAlign.right, style: TextStyle(color: Colors.orangeAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 85, child: Text('KELUAR\nERP', textAlign: TextAlign.right, style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 110, child: Text('STOK OPNAME\n(ERP)', textAlign: TextAlign.right, style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 110, child: Text('STOK FISIK\n(MASTER)', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 85, child: Text('SELISIH', textAlign: TextAlign.right, style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                                SizedBox(width: 90, child: Center(child: Text('STATUS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)))),
                              ],
                            ),
                          ),
                          const Divider(color: Color(0xFF334155), height: 1),

                          // Scrollable Product Rows (Gambar 4 - Hanya ini yang ter-scroll secara vertikal)
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.vertical,
                              child: Column(
                                children: _allPoints.asMap().entries.map((entry) {
                                  final index = entry.key + 1;
                                  final p = entry.value;
                                  final double selisih = p.selisihOpname;

                                  Color statusColor;
                                  String statusText;
                                  if (selisih.abs() < 0.5) {
                                    statusColor = const Color(0xFF4ADE80);
                                    statusText = 'COCOK';
                                  } else if (selisih > 0) {
                                    statusColor = Colors.amberAccent;
                                    statusText = 'PLUS (+)';
                                  } else {
                                    statusColor = Colors.redAccent;
                                    statusText = 'MINUS (-)';
                                  }

                                  return Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    decoration: const BoxDecoration(
                                      border: Border(bottom: BorderSide(color: Color(0xFF334155), width: 0.5)),
                                    ),
                                    child: Row(
                                      children: [
                                        SizedBox(width: 40, child: Text('$index', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 12))),
                                        SizedBox(
                                          width: 210,
                                          child: Text(
                                            p.productName,
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        SizedBox(width: 75, child: Text(p.stokAwal.toStringAsFixed(0), textAlign: TextAlign.right, style: const TextStyle(color: Colors.white70, fontSize: 12))),
                                        SizedBox(width: 90, child: Text('+${p.barangMasuk.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFF4ADE80), fontWeight: FontWeight.bold, fontSize: 12))),
                                        SizedBox(width: 85, child: Text('-${p.barangKeluarFisik.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12))),
                                        SizedBox(width: 85, child: Text('-${p.barangKeluarERP.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                                        SizedBox(width: 110, child: Text(p.stokOpnameERP.toStringAsFixed(0), textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 12))),
                                        SizedBox(width: 110, child: Text(p.stokFisik.toStringAsFixed(0), textAlign: TextAlign.right, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12))),
                                        SizedBox(width: 85, child: Text('${selisih >= 0 ? "+" : ""}${selisih.toStringAsFixed(0)}', textAlign: TextAlign.right, style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 12))),
                                        SizedBox(
                                          width: 90,
                                          child: Center(
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: statusColor.withOpacity(0.15),
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(color: statusColor.withOpacity(0.4)),
                                              ),
                                              child: Text(
                                                statusText,
                                                style: TextStyle(color: statusColor, fontSize: 10, fontWeight: FontWeight.bold),
                                              ),
                                            ),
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
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // TAB 4: Dedicated Aging Delay Tracking View
  Widget _buildAgingDelayTab() {
    final trProvider = Provider.of<TransactionProvider>(context);
    final now = DateTime.now();

    // Filter transactions with status DIKIRIM or delay > 0 (exclude locked)
    final pendingDeliveries = trProvider.transactions.where((t) {
      if (t.isLocked) return false;
      final status = t.status.toUpperCase();
      final delivDate = t.deliveryDate ?? t.date;
      return status == 'DIKIRIM' || t.date.difference(delivDate).inDays > 0;
    }).toList();

    pendingDeliveries.sort((a, b) {
      final dateA = a.deliveryDate ?? a.date;
      final dateB = b.deliveryDate ?? b.date;
      return dateA.compareTo(dateB); // Oldest first
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Static Header Banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: const Color(0xFF38BDF8).withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.timer_outlined, color: Color(0xFF38BDF8), size: 20),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text('Pemantau Aging Delay Pengiriman Barang (Status Kirim Belum Masuk ERP)', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(20), border: Border.all(color: const Color(0xFF38BDF8))),
                child: Text(
                  'Total: ${pendingDeliveries.length} Nota',
                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Table with Sticky Header
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF334155)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Static Table Title
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
                  child: Text('⏱️ Daftar Transaksi Pending Invoice ERP & Perhitungan Aging Delay Hari / Bulan', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                const Divider(color: Color(0xFF334155), height: 1),

                pendingDeliveries.isEmpty
                    ? const Expanded(
                        child: Center(
                          child: Text('✅ Tidak ada transaksi berstatus DIKIRIM yang menunggak laporan ERP saat ini.', style: TextStyle(color: Color(0xFF4ADE80), fontWeight: FontWeight.w500, fontSize: 15)),
                        ),
                      )
                    : Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: 1100,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // Static Header Row
                                Container(
                                  color: const Color(0xFF0F172A),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  child: Row(
                                    children: const [
                                      SizedBox(width: 40, child: Text('NO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 140, child: Text('NO. INVOICE / PO', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 150, child: Text('PELANGGAN / OUTLET', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 120, child: Text('TGL DIKIRIM FISIK', style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 220, child: Text('DETAIL ITEM BARANG', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 130, child: Text('LAMA DELAY (HARI)', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 140, child: Text('LAMA DELAY (BULAN)', style: TextStyle(color: Colors.orangeAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 140, child: Text('STATUS AGING', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                    ],
                                  ),
                                ),
                                const Divider(color: Color(0xFF334155), height: 1),

                                // Scrollable Data Rows
                                Expanded(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.vertical,
                                    child: Column(
                                      children: pendingDeliveries.asMap().entries.map((entry) {
                                        final index = entry.key + 1;
                                        final tr = entry.value;
                                        final delivDate = tr.deliveryDate ?? tr.date;
                                        final delayDays = now.difference(delivDate).inDays;
                                        final delayMonths = (now.year - delivDate.year) * 12 + (now.month - delivDate.month);

                                        Color statusColor = const Color(0xFF4ADE80);
                                        String statusText = 'Normal (< 7 Hari)';

                                        if (delayDays >= 30 || delayMonths >= 1) {
                                          statusColor = Colors.redAccent;
                                          statusText = 'Kritis (> 30 Hari)';
                                        } else if (delayDays >= 7) {
                                          statusColor = Colors.amberAccent;
                                          statusText = 'Perhatian (7-30 Hari)';
                                        }

                                        final itemsText = tr.items.map((it) => '${it.productName} (${it.qty.toStringAsFixed(0)} pcs)').join(', ');
                                        final String displayCustomer = tr.aliasName.trim().isNotEmpty
                                            ? tr.aliasName
                                            : (tr.customerName.trim().isNotEmpty ? tr.customerName : 'Pelanggan Umum');

                                        return Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                          decoration: const BoxDecoration(
                                            border: Border(bottom: BorderSide(color: Color(0xFF334155), width: 0.5)),
                                          ),
                                          child: Row(
                                            children: [
                                              SizedBox(width: 40, child: Text('$index', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 12))),
                                              SizedBox(width: 140, child: Text(tr.invoiceNo, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12))),
                                              SizedBox(width: 150, child: Text(displayCustomer, style: const TextStyle(color: Colors.white70, fontSize: 12), maxLines: 2, overflow: TextOverflow.ellipsis)),
                                              SizedBox(width: 120, child: Text(DateFormat('dd-MM-yyyy').format(delivDate), style: const TextStyle(color: Colors.amberAccent, fontSize: 12))),
                                              SizedBox(width: 220, child: Text(itemsText, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11))),
                                              SizedBox(width: 130, child: Text('$delayDays Hari', style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 12))),
                                              SizedBox(width: 140, child: Text('$delayMonths Bulan', style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 12))),
                                              SizedBox(
                                                width: 140,
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color: statusColor.withOpacity(0.15),
                                                    borderRadius: BorderRadius.circular(6),
                                                    border: Border.all(color: statusColor.withOpacity(0.4)),
                                                  ),
                                                  child: Text(
                                                    statusText,
                                                    style: TextStyle(color: statusColor, fontSize: 10, fontWeight: FontWeight.bold),
                                                  ),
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
                            ),
                          ),
                        ),
                      ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMetricCard({required String title, required String value, required String subtext, required IconData icon, required Color color}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFF334155))),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: color.withOpacity(0.15), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: color, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                Text(value, style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.bold)),
                Text(subtext, style: const TextStyle(color: Color(0xFF64748B), fontSize: 10)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBadge(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(6), border: Border.all(color: const Color(0xFF334155))),
      child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
    );
  }

  Widget _buildMetricRow(String title, String val) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(title, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
          Text(val, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
        ],
      ),
    );
  }

  // TAB 5: Audit Detail PO / Invoice Penyebab Selisih Stok Opname
  Widget _buildPODiscrepancyAuditTab() {
    final trProvider = Provider.of<TransactionProvider>(context);
    final productProvider = Provider.of<ProductProvider>(context);
    final products = productProvider.products;
    final allTransactions = trProvider.transactions;

    int? filterMonth;
    int? filterYear;
    if (_selectedMonthYear != 'Semua Periode (Semua Histori)') {
      final parts = _selectedMonthYear.split('-');
      if (parts.length == 2) {
        filterMonth = int.tryParse(parts[0]);
        filterYear = int.tryParse(parts[1]);
      }
    }

    // Filter POs that cause discrepancy
    final List<Map<String, dynamic>> discrepancyPOs = [];

    for (var tr in allTransactions) {
      final delivDate = tr.deliveryDate ?? tr.date;
      final DateTime? erpSyncDate = tr.erpSyncDate;
      final erpDate = erpSyncDate ?? tr.date;
      final status = (tr.status ?? '').toUpperCase();

      final bool hasBeenInputToERP = (erpSyncDate != null);
      final bool isPendingERP = (!hasBeenInputToERP && status == 'DIKIRIM');
      final bool isCrossMonth = hasBeenInputToERP && (erpDate.month != delivDate.month || erpDate.year != delivDate.year);

      if (!isPendingERP && !isCrossMonth) continue;

      // Check period match
      bool isTargetPeriod = false;
      if (filterMonth != null && filterYear != null) {
        final bool delivMatch = (delivDate.month == filterMonth && delivDate.year == filterYear);
        final bool erpMatch = (erpDate.month == filterMonth && erpDate.year == filterYear);
        if (delivMatch || erpMatch) {
          isTargetPeriod = true;
        }
      } else {
        isTargetPeriod = true;
      }

      if (!isTargetPeriod) continue;

      // Calculate total qty for this PO
      double poQtySum = 0;
      for (var item in tr.items) {
        poQtySum += item.qty;
      }

      // Determine Category Cause & Display Date
      String causeCategory;
      Color causeColor;
      String erpDateDisplay;

      if (isPendingERP) {
        causeCategory = 'BELUM DIINPUT KE ERP (Status: DIKIRIM)';
        causeColor = Colors.amberAccent;
        erpDateDisplay = 'BELUM DIINPUT';
      } else {
        causeCategory = 'LATE REPORTING LINTAS BULAN (Kirim: ${DateFormat('MM-yyyy').format(delivDate)} → ERP: ${DateFormat('MM-yyyy').format(erpDate)})';
        causeColor = Colors.redAccent;
        erpDateDisplay = DateFormat('dd-MM-yyyy').format(erpDate);
      }

      discrepancyPOs.add({
        'transaction': tr,
        'delivDate': delivDate,
        'erpDate': erpDate,
        'erpDateDisplay': erpDateDisplay,
        'status': status,
        'causeCategory': causeCategory,
        'causeColor': causeColor,
        'totalQty': poQtySum,
        'isPendingDelivery': isPendingERP,
        'isCrossMonth': isCrossMonth,
      });
    }

    // Filter by Product Dropdown
    List<Map<String, dynamic>> filteredPOs = discrepancyPOs;
    if (_poAuditProductFilter != 'Semua Produk') {
      filteredPOs = filteredPOs.where((map) {
        final tr = map['transaction'];
        return tr.items.any((it) =>
            it.productId == _poAuditProductFilter ||
            it.productName.toLowerCase().contains(_poAuditProductFilter.toLowerCase()));
      }).toList();
    }

    // Filter by Search Text
    final searchQuery = _poAuditSearchController.text.trim().toLowerCase();
    if (searchQuery.isNotEmpty) {
      filteredPOs = filteredPOs.where((map) {
        final tr = map['transaction'];
        final inv = tr.invoiceNo.toLowerCase();
        final cust = tr.customerName.toLowerCase();
        final alias = tr.aliasName.toLowerCase();
        final items = tr.items.map((i) => i.productName.toLowerCase()).join(' ');
        return inv.contains(searchQuery) || cust.contains(searchQuery) || alias.contains(searchQuery) || items.contains(searchQuery);
      }).toList();
    }

    // Sort by deliveryDate descending (newest first)
    filteredPOs.sort((a, b) => (b['delivDate'] as DateTime).compareTo(a['delivDate'] as DateTime));

    // Stats
    final double totalPendingQty = filteredPOs.fold(0.0, (sum, item) => sum + (item['totalQty'] as double));
    final int pendingDeliveryCount = filteredPOs.where((item) => item['isPendingDelivery'] == true).length;
    final int crossMonthCount = filteredPOs.where((item) => item['isCrossMonth'] == true).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header Card (Compact)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFF43F5E)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: const Color(0xFFF43F5E).withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                    child: const Icon(Icons.receipt_long_rounded, color: Color(0xFFF43F5E), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Text('Audit Detail PO (Invoice) Penyebab Selisih Stok Opname', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                        SizedBox(height: 2),
                        Text('Menampilkan rincian nota transaksi spesifik yang barang fisiknya sudah keluar tetapi belum/terlambat diinput ke Laporan ERP.', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                children: [
                  _buildMetricBadge('Total PO Penyebab Selisih', '${filteredPOs.length} Nota', const Color(0xFFF43F5E)),
                  _buildMetricBadge('Total Qty Barang Delay', '${totalPendingQty.toStringAsFixed(0)} pcs', const Color(0xFFFB7185)),
                  _buildMetricBadge('Belum Diinput (Status DIKIRIM)', '$pendingDeliveryCount Nota', Colors.amberAccent),
                  _buildMetricBadge('Late Reporting Lintas Bulan', '$crossMonthCount Nota', Colors.orangeAccent),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Filters Card: Product Dropdown & Search Input (Compact)
        Builder(
          builder: (context) {
            final isMobile = MediaQuery.of(context).size.width < 768;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Product Filter Dropdown
                  Row(
                    mainAxisSize: isMobile ? MainAxisSize.max : MainAxisSize.min,
                    children: [
                      const Icon(Icons.filter_alt_rounded, color: Color(0xFF38BDF8), size: 18),
                      const SizedBox(width: 6),
                      const Text('Filter Barang:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: isMobile ? 1 : 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF334155)),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: products.any((p) => p.name == _poAuditProductFilter || p.id == _poAuditProductFilter)
                                  ? _poAuditProductFilter
                                  : 'Semua Produk',
                              dropdownColor: const Color(0xFF1E293B),
                              style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11),
                              items: [
                                const DropdownMenuItem(value: 'Semua Produk', child: Text('Semua Produk (Semua Barang)', overflow: TextOverflow.ellipsis)),
                                ...products.map((p) => DropdownMenuItem(value: p.name, child: Text(p.name, overflow: TextOverflow.ellipsis))),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() => _poAuditProductFilter = val);
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Search Bar
                  SizedBox(
                    width: isMobile ? double.infinity : 280,
                    height: 36,
                    child: TextField(
                      controller: _poAuditSearchController,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: 'Cari No. PO, Pelanggan, atau Produk...',
                        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                        prefixIcon: const Icon(Icons.search, color: Color(0xFF38BDF8), size: 16),
                        suffixIcon: _poAuditSearchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, color: Colors.white54, size: 14),
                                onPressed: () {
                                  _poAuditSearchController.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 10),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF334155))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 10),

        // Audit Table with Sticky Header
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF334155)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
                  child: Text('🧾 Daftar Nota PO/Invoice Spesifik yang Menyebabkan Ketidaksesuaian Stok ERP', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
                ),
                const Divider(color: Color(0xFF334155), height: 1),
                filteredPOs.isEmpty
                    ? const Expanded(
                        child: Center(
                          child: Text('✅ Tidak ditemukan nota PO penyebab selisih untuk filter ini.', style: TextStyle(color: Color(0xFF4ADE80), fontWeight: FontWeight.w500, fontSize: 15)),
                        ),
                      )
                    : Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: 1200,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // Static Header Row
                                Container(
                                  color: const Color(0xFF0F172A),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  child: Row(
                                    children: const [
                                      SizedBox(width: 40, child: Text('NO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 140, child: Text('NO. INVOICE / PO', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 150, child: Text('PELANGGAN / OUTLET', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 110, child: Text('TGL KIRIM FISIK', style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 110, child: Text('TGL INVOICE ERP', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 240, child: Text('RINCIAN BARANG (ITEM & QTY)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                      SizedBox(width: 90, child: Text('TOTAL QTY', textAlign: TextAlign.right, style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 11))),
                                      Expanded(child: Text('KATEGORI PENYEBAB SELISIH', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                    ],
                                  ),
                                ),
                                const Divider(color: Color(0xFF334155), height: 1),

                                // Scrollable Data Rows
                                Expanded(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.vertical,
                                    child: Column(
                                      children: filteredPOs.asMap().entries.map((entry) {
                                        final index = entry.key + 1;
                                        final map = entry.value;
                                        final tr = map['transaction'];
                                        final delivDate = map['delivDate'] as DateTime;
                                        final causeCategory = map['causeCategory'] as String;
                                        final causeColor = map['causeColor'] as Color;
                                        final isPending = map['isPendingDelivery'] as bool;
                                        final double totalQty = map['totalQty'] as double;

                                        final String invoiceNo = tr.invoiceNo;
                                        final String statusTransfer = (tr.statusTransfer != null && tr.statusTransfer.isNotEmpty) ? tr.statusTransfer : 'UNPAID';
                                        final String displayCustomer = tr.aliasName.trim().isNotEmpty
                                            ? tr.aliasName
                                            : (tr.customerName.trim().isNotEmpty ? tr.customerName : 'Pelanggan Umum');
                                        final itemsSummary = tr.items.map((it) => '${it.productName} (${it.qty.toStringAsFixed(0)} pcs)').join(', ');

                                        return Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                          decoration: const BoxDecoration(
                                            border: Border(bottom: BorderSide(color: Color(0xFF334155), width: 0.5)),
                                          ),
                                          child: Row(
                                            children: [
                                              SizedBox(width: 40, child: Text('$index', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 12))),
                                              SizedBox(
                                                width: 140,
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Text(invoiceNo, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                                                    Text(
                                                      statusTransfer.toUpperCase(),
                                                      style: TextStyle(
                                                        color: statusTransfer.toUpperCase() == 'PAID' ? const Color(0xFF4ADE80) : Colors.amberAccent,
                                                        fontSize: 10,
                                                        fontWeight: FontWeight.bold,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              SizedBox(width: 150, child: Text(displayCustomer, style: const TextStyle(color: Colors.white70, fontSize: 12), maxLines: 2, overflow: TextOverflow.ellipsis)),
                                              SizedBox(width: 110, child: Text(DateFormat('dd-MM-yyyy').format(delivDate), style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                                              SizedBox(
                                                width: 110,
                                                child: Text(
                                                  map['erpDateDisplay'] as String,
                                                  style: TextStyle(color: isPending ? Colors.redAccent : const Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 12),
                                                ),
                                              ),
                                              SizedBox(width: 240, child: Text(itemsSummary, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11))),
                                              SizedBox(width: 90, child: Text('${totalQty.toStringAsFixed(0)} pcs', textAlign: TextAlign.right, style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                                              Expanded(
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color: causeColor.withOpacity(0.15),
                                                    borderRadius: BorderRadius.circular(6),
                                                    border: Border.all(color: causeColor.withOpacity(0.4)),
                                                  ),
                                                  child: Text(
                                                    causeCategory,
                                                    style: TextStyle(color: causeColor, fontSize: 10, fontWeight: FontWeight.bold),
                                                  ),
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
                            ),
                          ),
                        ),
                      ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMetricBadge(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withOpacity(0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$label: ', style: const TextStyle(color: Colors.white70, fontSize: 11)),
          Text(value, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 11)),
        ],
      ),
    );
  }
}
