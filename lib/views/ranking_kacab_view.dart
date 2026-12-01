import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:excel/excel.dart' as excel_pkg;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../providers/transaction_provider.dart';
import '../providers/customer_provider.dart';
import '../models/customer.dart';
import '../models/transaction.dart' as model_tr;

class RankingKacabView extends StatefulWidget {
  const RankingKacabView({super.key});

  @override
  State<RankingKacabView> createState() => _RankingKacabViewState();
}

class _RankingKacabViewState extends State<RankingKacabView> {
  final _currency = NumberFormat.currency(symbol: 'Rp ', decimalDigits: 0);
  final TextEditingController _searchController = TextEditingController();

  String _erpSourceFilter = 'ERP_ONLY'; // 'ERP_ONLY' or 'ALL_TRANSACTIONS'

  // Selected 3-Month Range Start
  int _startMonth = 5;
  int _startYear = 2026;

  String _searchQuery = '';

  String _month1Name = 'Mei';
  String _month2Name = 'Juni';
  String _month3Name = 'Juli 2026';

  List<Map<String, String>> _periodOptions = [];
  List<Map<String, dynamic>> _singleMonthOptions = [];

  static const List<String> _monthNamesIndo = [
    'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
    'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'
  ];

  String _getMonthName(int month) {
    if (month >= 1 && month <= 12) {
      return _monthNamesIndo[month - 1];
    }
    return '';
  }

  @override
  void initState() {
    super.initState();
    _initPeriod();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  double _parseNum(dynamic v) {
    if (v == null) return 0.0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0.0;
  }

  void _initPeriod() {
    final now = DateTime.now();
    int m = now.month - 2;
    int y = now.year;
    if (m <= 0) {
      m += 12;
      y -= 1;
    }
    _startMonth = m;
    _startYear = y;

    _updateMonthNames();
    _buildPeriodOptions();
    _buildSingleMonthOptions();
  }

  void _buildSingleMonthOptions() {
    final List<Map<String, dynamic>> list = [];
    final now = DateTime.now();
    DateTime cursor = DateTime(now.year, now.month + 6, 1);
    final DateTime limit = DateTime(2024, 1, 1);
    final Set<String> seen = {};

    while (!cursor.isBefore(limit)) {
      final key = '${cursor.month}_${cursor.year}';
      if (!seen.contains(key)) {
        seen.add(key);
        list.add({
          'month': cursor.month,
          'year': cursor.year,
          'key': key,
          'label': '${_getMonthName(cursor.month)} ${cursor.year}',
        });
      }
      cursor = DateTime(cursor.year, cursor.month - 1, 1);
    }
    _singleMonthOptions = list;
  }

  void _updateMonthNames() {
    final m1Date = DateTime(_startYear, _startMonth, 1);
    final m2Date = DateTime(_startYear, _startMonth + 1, 1);
    final m3Date = DateTime(_startYear, _startMonth + 2, 1);

    _month1Name = _getMonthName(m1Date.month);
    _month2Name = _getMonthName(m2Date.month);
    _month3Name = '${_getMonthName(m3Date.month)} ${m3Date.year}';
  }

  void _buildPeriodOptions() {
    final List<Map<String, String>> options = [];
    final now = DateTime.now();

    // From 6 months ahead down to Jan 2024
    DateTime cursor = DateTime(now.year, now.month + 6, 1);
    final DateTime limit = DateTime(2024, 1, 1);
    final Set<String> seen = {};

    while (!cursor.isBefore(limit)) {
      final m1 = cursor;
      final m3 = DateTime(cursor.year, cursor.month + 2, 1);
      final key = '${m1.month}_${m1.year}';

      if (!seen.contains(key)) {
        seen.add(key);
        final m1Label = _getMonthName(m1.month);
        final m3Label = '${_getMonthName(m3.month)} ${m3.year}';
        options.add({
          'value': key,
          'label': '$m1Label - $m3Label',
        });
      }

      cursor = DateTime(cursor.year, cursor.month - 1, 1);
    }

    final selectedKey = '${_startMonth}_$_startYear';
    if (!seen.contains(selectedKey)) {
      final m1 = DateTime(_startYear, _startMonth, 1);
      final m3 = DateTime(_startYear, _startMonth + 2, 1);
      final m1Label = _getMonthName(m1.month);
      final m3Label = '${_getMonthName(m3.month)} ${m3.year}';
      options.insert(0, {
        'value': selectedKey,
        'label': '$m1Label - $m3Label',
      });
    }

    _periodOptions = options;
  }

  Map<String, dynamic> _computeRankingData(
    List<model_tr.Transaction> allTr,
    List<Customer> customers,
  ) {
    _updateMonthNames();

    final m1Date = DateTime(_startYear, _startMonth, 1);
    final m2Date = DateTime(_startYear, _startMonth + 1, 1);
    final m3Date = DateTime(_startYear, _startMonth + 2, 1);

    final m1Key = DateFormat('MM-yyyy').format(m1Date);
    final m2Key = DateFormat('MM-yyyy').format(m2Date);
    final m3Key = DateFormat('MM-yyyy').format(m3Date);

    final Map<String, Map<String, dynamic>> storeMap = {};
    bool isFallback = false;

    if (_erpSourceFilter == 'ERP_ONLY') {
      final erpTr = allTr.where((tr) {
        if (tr.erpSyncDate == null) return false;
        final key = DateFormat('MM-yyyy').format(tr.erpSyncDate!);
        return key == m1Key || key == m2Key || key == m3Key;
      }).toList();

      if (erpTr.isEmpty) {
        isFallback = true;
        _aggregateTransactions(allTr, customers, storeMap, m1Key, m2Key, m3Key, isErpOnly: false);
      } else {
        _aggregateTransactions(erpTr, customers, storeMap, m1Key, m2Key, m3Key, isErpOnly: true);
      }
    } else {
      _aggregateTransactions(allTr, customers, storeMap, m1Key, m2Key, m3Key, isErpOnly: false);
    }

    final List<Map<String, dynamic>> outlets = [];
    double gM1 = 0.0;
    double gM2 = 0.0;
    double gM3 = 0.0;
    double gTotal = 0.0;

    storeMap.forEach((alias, data) {
      final m1 = _parseNum(data['m1']);
      final m2 = _parseNum(data['m2']);
      final m3 = _parseNum(data['m3']);
      final total = m1 + m2 + m3;
      final average = total / 3.0;

      gM1 += m1;
      gM2 += m2;
      gM3 += m3;
      gTotal += total;

      outlets.add({
        'alias': alias,
        'city': (data['city'] ?? '-').toString(),
        'month1': m1,
        'month2': m2,
        'month3': m3,
        'total': total,
        'average': average,
      });
    });

    // Sort descending by 3-month average
    outlets.sort((a, b) => _parseNum(b['average']).compareTo(_parseNum(a['average'])));

    // Assign rank to ALL outlets (no limit)
    for (int i = 0; i < outlets.length; i++) {
      outlets[i]['rank'] = i + 1;
    }

    return {
      'outlets': outlets,
      'gM1': gM1,
      'gM2': gM2,
      'gM3': gM3,
      'gTotal': gTotal,
      'gAverage': gTotal / 3.0,
      'storeCount': outlets.length,
      'top1Name': outlets.isNotEmpty ? outlets.first['alias'].toString() : '-',
      'top1Average': outlets.isNotEmpty ? _parseNum(outlets.first['average']) : 0.0,
      'isFallback': isFallback,
    };
  }

  void _aggregateTransactions(
    List<model_tr.Transaction> transactions,
    List<Customer> customers,
    Map<String, Map<String, dynamic>> storeMap,
    String m1Key,
    String m2Key,
    String m3Key, {
    required bool isErpOnly,
  }) {
    for (final tr in transactions) {
      final DateTime? dateToUse = isErpOnly ? tr.erpSyncDate : (tr.erpSyncDate ?? tr.deliveryDate ?? tr.date);
      if (dateToUse == null) continue;

      final key = DateFormat('MM-yyyy').format(dateToUse);
      if (key != m1Key && key != m2Key && key != m3Key) continue;

      Customer? cust;
      try {
        cust = customers.firstWhere((c) => c.id == tr.customerId);
      } catch (_) {}

      String aliasName = (cust != null && cust.aliasName.trim().isNotEmpty)
          ? cust.aliasName.trim()
          : (tr.aliasName.trim().isNotEmpty ? tr.aliasName.trim() : (tr.customerName.trim().isNotEmpty ? tr.customerName.trim() : 'TOKO TANPA NAMA'));
      if (aliasName.isEmpty) aliasName = 'TOKO TANPA NAMA';

      String city = (cust != null && cust.city.trim().isNotEmpty)
          ? cust.city.trim()
          : (tr.city.trim().isNotEmpty ? tr.city.trim() : '-');

      storeMap.putIfAbsent(aliasName, () => {
        'alias': aliasName,
        'city': city,
        'm1': 0.0,
        'm2': 0.0,
        'm3': 0.0,
      });

      final double amount = tr.grandTotal;

      if (key == m1Key) {
        storeMap[aliasName]!['m1'] = _parseNum(storeMap[aliasName]!['m1']) + amount;
      } else if (key == m2Key) {
        storeMap[aliasName]!['m2'] = _parseNum(storeMap[aliasName]!['m2']) + amount;
      } else if (key == m3Key) {
        storeMap[aliasName]!['m3'] = _parseNum(storeMap[aliasName]!['m3']) + amount;
      }
    }
  }


  Future<void> _showMonthYearPickerDialog({required bool isStart}) async {
    final now = DateTime.now();
    final currentTarget = isStart
        ? DateTime(_startYear, _startMonth, 1)
        : DateTime(_startYear, _startMonth + 2, 1);

    int tempYear = currentTarget.year;

    final result = await showDialog<DateTime>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setPickerState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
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
                    final isSelected = mIndex == currentTarget.month && tempYear == currentTarget.year;
                    final isCurrent = mIndex == now.month && tempYear == now.year;

                    return InkWell(
                      onTap: () {
                        Navigator.pop(ctx, DateTime(tempYear, mIndex, 1));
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
                          _monthNamesIndo[idx],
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

    if (result != null && mounted) {
      if (isStart) {
        setState(() {
          _startMonth = result.month;
          _startYear = result.year;
          _updateMonthNames();
        });
      } else {
        final start = DateTime(result.year, result.month - 2, 1);
        setState(() {
          _startMonth = start.month;
          _startYear = start.year;
          _updateMonthNames();
        });
      }
    }
  }

  void _onStartMonthChanged(String? val) {
    if (val == null) return;
    final parts = val.split('_');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? _startMonth;
      final y = int.tryParse(parts[1]) ?? _startYear;
      setState(() {
        _startMonth = m;
        _startYear = y;
        _updateMonthNames();
      });
    }
  }

  void _onEndMonthChanged(String? val) {
    if (val == null) return;
    final parts = val.split('_');
    if (parts.length == 2) {
      final endM = int.tryParse(parts[0]) ?? (_startMonth + 2);
      final endY = int.tryParse(parts[1]) ?? _startYear;
      final endDate = DateTime(endY, endM, 1);
      final startDate = DateTime(endDate.year, endDate.month - 2, 1);
      setState(() {
        _startMonth = startDate.month;
        _startYear = startDate.year;
        _updateMonthNames();
      });
    }
  }

  void _onPeriodChanged(String? val) {
    if (val == null) return;
    final parts = val.split('_');
    if (parts.length == 2) {
      setState(() {
        _startMonth = int.tryParse(parts[0]) ?? _startMonth;
        _startYear = int.tryParse(parts[1]) ?? _startYear;
      });
    }
  }

  String _formatExcelRupiah(double val) {
    if (val == 0) return 'Rp               -';
    final formatter = NumberFormat.currency(
      locale: 'id_ID',
      symbol: 'Rp  ',
      decimalDigits: 2,
    );
    return formatter.format(val);
  }

  /// Export data ranking ke format file Excel (.xlsx) murni (LAPORAN WEEKLY KACAB)
  Future<void> _exportToExcel(
    List<Map<String, dynamic>> filteredList,
    Map<String, dynamic> computed,
  ) async {
    try {
      const sheetName = 'LAPORAN WEEKLY KACAB';
      var excel = excel_pkg.Excel.createExcel();
      excel_pkg.Sheet sheetObject = excel[sheetName];
      excel.setDefaultSheet(sheetName);

      // Define Border & CellStyles
      final cellBorder = excel_pkg.Border(
        borderStyle: excel_pkg.BorderStyle.Thin,
        borderColorHex: excel_pkg.ExcelColor.fromHexString('#000000'),
      );

      final titleStyle = excel_pkg.CellStyle(
        bold: true,
        fontSize: 12,
        horizontalAlign: excel_pkg.HorizontalAlign.Center,
        verticalAlign: excel_pkg.VerticalAlign.Center,
      );

      final metaStyle = excel_pkg.CellStyle(
        bold: true,
        fontSize: 10,
        horizontalAlign: excel_pkg.HorizontalAlign.Left,
        verticalAlign: excel_pkg.VerticalAlign.Center,
      );

      final headerStyle = excel_pkg.CellStyle(
        bold: true,
        fontSize: 10,
        horizontalAlign: excel_pkg.HorizontalAlign.Center,
        verticalAlign: excel_pkg.VerticalAlign.Center,
        topBorder: cellBorder,
        bottomBorder: cellBorder,
        leftBorder: cellBorder,
        rightBorder: cellBorder,
      );

      final centerDataStyle = excel_pkg.CellStyle(
        horizontalAlign: excel_pkg.HorizontalAlign.Center,
        verticalAlign: excel_pkg.VerticalAlign.Center,
        topBorder: cellBorder,
        bottomBorder: cellBorder,
        leftBorder: cellBorder,
        rightBorder: cellBorder,
      );

      final leftDataStyle = excel_pkg.CellStyle(
        horizontalAlign: excel_pkg.HorizontalAlign.Left,
        verticalAlign: excel_pkg.VerticalAlign.Center,
        topBorder: cellBorder,
        bottomBorder: cellBorder,
        leftBorder: cellBorder,
        rightBorder: cellBorder,
      );

      final rightDataStyle = excel_pkg.CellStyle(
        horizontalAlign: excel_pkg.HorizontalAlign.Right,
        verticalAlign: excel_pkg.VerticalAlign.Center,
        topBorder: cellBorder,
        bottomBorder: cellBorder,
        leftBorder: cellBorder,
        rightBorder: cellBorder,
      );

      final rightBoldDataStyle = excel_pkg.CellStyle(
        bold: true,
        horizontalAlign: excel_pkg.HorizontalAlign.Right,
        verticalAlign: excel_pkg.VerticalAlign.Center,
        topBorder: cellBorder,
        bottomBorder: cellBorder,
        leftBorder: cellBorder,
        rightBorder: cellBorder,
      );

      final footerTitleStyle = excel_pkg.CellStyle(
        bold: true,
        fontSize: 10,
        horizontalAlign: excel_pkg.HorizontalAlign.Center,
        verticalAlign: excel_pkg.VerticalAlign.Center,
        topBorder: cellBorder,
        bottomBorder: cellBorder,
        leftBorder: cellBorder,
        rightBorder: cellBorder,
      );

      final footerValueStyle = excel_pkg.CellStyle(
        bold: true,
        fontSize: 10,
        horizontalAlign: excel_pkg.HorizontalAlign.Right,
        verticalAlign: excel_pkg.VerticalAlign.Center,
        topBorder: cellBorder,
        bottomBorder: cellBorder,
        leftBorder: cellBorder,
        rightBorder: cellBorder,
      );

      // ----------------------------------------------------
      // ROW 0: TITLE (LAPORAN WEEKLY KACAB)
      // ----------------------------------------------------
      var cellTitle = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0));
      cellTitle.value = excel_pkg.TextCellValue('LAPORAN WEEKLY KACAB');
      cellTitle.cellStyle = titleStyle;
      sheetObject.merge(
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 0),
      );

      // ----------------------------------------------------
      // ROW 1 & 2: METADATA
      // ----------------------------------------------------
      var cellCabang = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1));
      cellCabang.value = excel_pkg.TextCellValue('Cabang : JAWA TENGAH');
      cellCabang.cellStyle = metaStyle;

      final m1Date = DateTime(_startYear, _startMonth, 1);
      final m2Date = DateTime(_startYear, _startMonth + 1, 1);
      final m3Date = DateTime(_startYear, _startMonth + 2, 1);
      final m1MonthStr = _getMonthName(m1Date.month).toUpperCase();
      final m2MonthStr = _getMonthName(m2Date.month).toUpperCase();
      final m3MonthStr = _getMonthName(m3Date.month).toUpperCase();

      final periodeText = 'Periode : $m1MonthStr ${m1Date.year} - $m3MonthStr ${m3Date.year}';

      var cellPeriode = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 2));
      cellPeriode.value = excel_pkg.TextCellValue(periodeText);
      cellPeriode.cellStyle = metaStyle;

      // ----------------------------------------------------
      // ROW 4 & 5: TABLE HEADERS
      // ----------------------------------------------------
      // 1. Merge Header cells FIRST so excel package does not clear styles!
      sheetObject.merge(
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 4),
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 5),
      );
      sheetObject.merge(
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 4),
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 5),
      );
      sheetObject.merge(
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 4),
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 4),
      );
      sheetObject.merge(
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: 4),
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: 5),
      );
      sheetObject.merge(
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 4),
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 5),
      );

      // 2. Apply headerStyle to ALL 14 cells in the header grid (cols 0..6, rows 4..5)
      for (int r = 4; r <= 5; r++) {
        for (int c = 0; c <= 6; c++) {
          sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r)).cellStyle = headerStyle;
        }
      }

      // 3. Set header text ONLY on the top-left cell of each merged group
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 4)).value = excel_pkg.TextCellValue('NO');
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 4)).value = excel_pkg.TextCellValue('OUTLET');
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 4)).value = excel_pkg.TextCellValue('BULAN');
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 5)).value = excel_pkg.TextCellValue(m1MonthStr);
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 5)).value = excel_pkg.TextCellValue(m2MonthStr);
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 5)).value = excel_pkg.TextCellValue(m3MonthStr);
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: 4)).value = excel_pkg.TextCellValue('TOTAL');
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 4)).value = excel_pkg.TextCellValue('Rata rata Penjualan 3 Bulan');

      // ----------------------------------------------------
      // DATA ROWS (Starting at Row 6)
      // ----------------------------------------------------
      int currentRow = 6;
      for (int i = 0; i < filteredList.length; i++) {
        final item = filteredList[i];
        final rank = (item['rank'] as num).toInt();
        final alias = item['alias'].toString().toUpperCase();
        final m1Val = _parseNum(item['month1']);
        final m2Val = _parseNum(item['month2']);
        final m3Val = _parseNum(item['month3']);
        final totalVal = _parseNum(item['total']);
        final avgVal = _parseNum(item['average']);

        // Col 0: NO
        var cellNo = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: currentRow));
        cellNo.value = excel_pkg.IntCellValue(rank);
        cellNo.cellStyle = centerDataStyle;

        // Col 1: OUTLET
        var cellAlias = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: currentRow));
        cellAlias.value = excel_pkg.TextCellValue(alias);
        cellAlias.cellStyle = leftDataStyle;

        // Col 2: Month 1
        var cellM1 = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: currentRow));
        cellM1.value = excel_pkg.TextCellValue(_formatExcelRupiah(m1Val));
        cellM1.cellStyle = rightDataStyle;

        // Col 3: Month 2
        var cellM2 = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: currentRow));
        cellM2.value = excel_pkg.TextCellValue(_formatExcelRupiah(m2Val));
        cellM2.cellStyle = rightDataStyle;

        // Col 4: Month 3
        var cellM3 = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: currentRow));
        cellM3.value = excel_pkg.TextCellValue(_formatExcelRupiah(m3Val));
        cellM3.cellStyle = rightDataStyle;

        // Col 5: TOTAL
        var cellTot = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: currentRow));
        cellTot.value = excel_pkg.TextCellValue(_formatExcelRupiah(totalVal));
        cellTot.cellStyle = rightDataStyle;

        // Col 6: Rata rata Penjualan 3 Bulan (Bold)
        var cellAvg = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: currentRow));
        cellAvg.value = excel_pkg.TextCellValue(_formatExcelRupiah(avgVal));
        cellAvg.cellStyle = rightBoldDataStyle;

        currentRow++;
      }

      // ----------------------------------------------------
      // SUMMARY FOOTER ROW
      // ----------------------------------------------------
      final gM1 = _parseNum(computed['gM1']);
      final gM2 = _parseNum(computed['gM2']);
      final gM3 = _parseNum(computed['gM3']);
      final gTotal = _parseNum(computed['gTotal']);
      final gAverage = _parseNum(computed['gAverage']);

      // 1. Merge Footer Title cells FIRST
      sheetObject.merge(
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: currentRow),
        excel_pkg.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: currentRow),
      );

      // 2. Set Footer Styles for both merged cells (col 0 & col 1)
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: currentRow)).cellStyle = footerTitleStyle;
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: currentRow)).cellStyle = footerTitleStyle;

      // 3. Set Footer Title text ONLY on col 0
      sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: currentRow)).value = excel_pkg.TextCellValue('TOTAL GRANDTOTAL (SEMUA)');

      void setFooterVal(int col, double val) {
        var cell = sheetObject.cell(excel_pkg.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: currentRow));
        cell.value = excel_pkg.TextCellValue(_formatExcelRupiah(val));
        cell.cellStyle = footerValueStyle;
      }

      setFooterVal(2, gM1);
      setFooterVal(3, gM2);
      setFooterVal(4, gM3);
      setFooterVal(5, gTotal);
      setFooterVal(6, gAverage);

      // Set Column Widths for clean layout
      sheetObject.setColumnWidth(0, 8.0);
      sheetObject.setColumnWidth(1, 32.0);
      sheetObject.setColumnWidth(2, 22.0);
      sheetObject.setColumnWidth(3, 22.0);
      sheetObject.setColumnWidth(4, 22.0);
      sheetObject.setColumnWidth(5, 24.0);
      sheetObject.setColumnWidth(6, 28.0);

      // Encode excel bytes WITHOUT calling save() so only ONE file is downloaded!
      List<int>? fileBytes = excel.encode();
      if (fileBytes != null) {
        final bytes = Uint8List.fromList(fileBytes);
        final fileName = 'Laporan_Weekly_Kacab_${m1MonthStr}_${m3MonthStr}_${m3Date.year}.xlsx';

        await Printing.sharePdf(bytes: bytes, filename: fileName);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal export Excel (.xlsx): $e')),
        );
      }
    }
  }

  /// Helper membangun sel tabel PDF dengan perataan dan styling rapi
  pw.Widget _buildPdfCell(
    String text, {
    bool isHeader = false,
    bool isBold = false,
    pw.TextAlign align = pw.TextAlign.left,
    PdfColor? textColor,
    double fontSize = 7.5,
    double vPad = 2.6,
  }) {
    return pw.Padding(
      padding: pw.EdgeInsets.symmetric(horizontal: 4, vertical: vPad),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          color: isHeader ? PdfColors.white : (textColor ?? PdfColors.black),
          fontWeight: (isHeader || isBold) ? pw.FontWeight.bold : pw.FontWeight.normal,
          fontSize: fontSize,
        ),
      ),
    );
  }

  /// Membangun dokumen PDF Laporan Weekly Kacab (Format A4 Landscape pas 1 halaman)
  Future<pw.Document> _buildPdfDocument(
    List<Map<String, dynamic>> filteredList,
    Map<String, dynamic> computed,
  ) async {
    final doc = pw.Document();

    final int rowCount = filteredList.length;
    // Dynamic padding & font size agar muat pas 1 lembar halaman tanpa tumpah ke halaman 2
    final double vPadding = rowCount > 22 ? 1.8 : (rowCount > 16 ? 2.3 : 3.0);
    final double dataFontSize = rowCount > 22 ? 6.8 : (rowCount > 16 ? 7.2 : 7.8);
    final double headerFontSize = rowCount > 22 ? 7.2 : 7.8;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        build: (pw.Context context) {
          return [
            // 1. Header Title & Informasi Kantor
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'LAPORAN WEEKLY KACAB',
                      style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: PdfColors.blue900),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'Cabang: JAWA TENGAH | Periode: $_month1Name - $_month3Name',
                      style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('LUCIFAX PFS JATENG', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.blueGrey900)),
                    pw.SizedBox(height: 2),
                    pw.Text('Tanggal Cetak: ${DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now())}', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Divider(thickness: 0.8, color: PdfColors.grey300),
            pw.SizedBox(height: 4),

            // 2. Ringkasan KPI Stats Cards
            pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromInt(0xFFF8FAFC),
                      border: pw.Border.all(color: PdfColors.grey300, width: 0.8),
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('TOTAL RATA-RATA 3 BULAN', style: pw.TextStyle(fontSize: 7.0, fontWeight: pw.FontWeight.bold, color: PdfColors.grey600)),
                        pw.SizedBox(height: 1.5),
                        pw.Text(_currency.format(_parseNum(computed['gAverage'])), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.green800)),
                      ],
                    ),
                  ),
                ),
                pw.SizedBox(width: 10),
                pw.Expanded(
                  child: pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromInt(0xFFF8FAFC),
                      border: pw.Border.all(color: PdfColors.grey300, width: 0.8),
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('TOKO PERINGKAT #1', style: pw.TextStyle(fontSize: 7.0, fontWeight: pw.FontWeight.bold, color: PdfColors.grey600)),
                        pw.SizedBox(height: 1.5),
                        pw.Text(computed['top1Name'].toString(), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.amber800)),
                      ],
                    ),
                  ),
                ),
                pw.SizedBox(width: 10),
                pw.Expanded(
                  child: pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromInt(0xFFF8FAFC),
                      border: pw.Border.all(color: PdfColors.grey300, width: 0.8),
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('TOTAL OUTLET', style: pw.TextStyle(fontSize: 7.0, fontWeight: pw.FontWeight.bold, color: PdfColors.grey600)),
                        pw.SizedBox(height: 1.5),
                        pw.Text('${computed['storeCount']} Toko', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.blue800)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 6),

            // 3. Tabel Data Ranking Kacab
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
              columnWidths: const {
                0: pw.FixedColumnWidth(24),  // NO
                1: pw.FlexColumnWidth(3.2),  // OUTLET
                2: pw.FlexColumnWidth(1.8),  // BULAN 1
                3: pw.FlexColumnWidth(1.8),  // BULAN 2
                4: pw.FlexColumnWidth(1.8),  // BULAN 3
                5: pw.FlexColumnWidth(2.0),  // TOTAL
                6: pw.FlexColumnWidth(2.0),  // RATA-RATA 3 BULAN
              },
              defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
              children: [
                // Header Row
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
                  children: [
                    _buildPdfCell('NO', isHeader: true, align: pw.TextAlign.center, fontSize: headerFontSize, vPad: vPadding),
                    _buildPdfCell('OUTLET', isHeader: true, align: pw.TextAlign.left, fontSize: headerFontSize, vPad: vPadding),
                    _buildPdfCell(_month1Name.toUpperCase(), isHeader: true, align: pw.TextAlign.right, fontSize: headerFontSize, vPad: vPadding),
                    _buildPdfCell(_month2Name.toUpperCase(), isHeader: true, align: pw.TextAlign.right, fontSize: headerFontSize, vPad: vPadding),
                    _buildPdfCell(_month3Name.toUpperCase(), isHeader: true, align: pw.TextAlign.right, fontSize: headerFontSize, vPad: vPadding),
                    _buildPdfCell('TOTAL', isHeader: true, align: pw.TextAlign.right, fontSize: headerFontSize, vPad: vPadding),
                    _buildPdfCell('RATA-RATA 3 BULAN', isHeader: true, align: pw.TextAlign.right, fontSize: headerFontSize, vPad: vPadding),
                  ],
                ),
                // Data Rows
                ...filteredList.map((item) {
                  final rank = item['rank'] as int? ?? 0;
                  final isTop3 = rank <= 3;
                  final isEven = rank % 2 == 0;
                  return pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: isEven ? PdfColor.fromInt(0xFFF8FAFC) : PdfColors.white,
                    ),
                    children: [
                      _buildPdfCell('$rank', align: pw.TextAlign.center, isBold: isTop3, fontSize: dataFontSize, vPad: vPadding),
                      _buildPdfCell(item['alias'].toString(), align: pw.TextAlign.left, isBold: isTop3, fontSize: dataFontSize, vPad: vPadding),
                      _buildPdfCell(_currency.format(_parseNum(item['month1'])), align: pw.TextAlign.right, fontSize: dataFontSize, vPad: vPadding),
                      _buildPdfCell(_currency.format(_parseNum(item['month2'])), align: pw.TextAlign.right, fontSize: dataFontSize, vPad: vPadding),
                      _buildPdfCell(_currency.format(_parseNum(item['month3'])), align: pw.TextAlign.right, fontSize: dataFontSize, vPad: vPadding),
                      _buildPdfCell(_currency.format(_parseNum(item['total'])), align: pw.TextAlign.right, isBold: true, textColor: PdfColors.blue900, fontSize: dataFontSize, vPad: vPadding),
                      _buildPdfCell(_currency.format(_parseNum(item['average'])), align: pw.TextAlign.right, isBold: true, textColor: PdfColors.green900, fontSize: dataFontSize, vPad: vPadding),
                    ],
                  );
                }),
                // Footer Total Row
                pw.TableRow(
                  decoration: const pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFE2E8F0),
                  ),
                  children: [
                    _buildPdfCell('TOTAL', align: pw.TextAlign.center, isBold: true, fontSize: dataFontSize, vPad: vPadding + 0.5),
                    _buildPdfCell('TOTAL GRANDTOTAL (SEMUA)', align: pw.TextAlign.left, isBold: true, fontSize: dataFontSize, vPad: vPadding + 0.5),
                    _buildPdfCell(_currency.format(_parseNum(computed['gM1'])), align: pw.TextAlign.right, isBold: true, fontSize: dataFontSize, vPad: vPadding + 0.5),
                    _buildPdfCell(_currency.format(_parseNum(computed['gM2'])), align: pw.TextAlign.right, isBold: true, fontSize: dataFontSize, vPad: vPadding + 0.5),
                    _buildPdfCell(_currency.format(_parseNum(computed['gM3'])), align: pw.TextAlign.right, isBold: true, fontSize: dataFontSize, vPad: vPadding + 0.5),
                    _buildPdfCell(_currency.format(_parseNum(computed['gTotal'])), align: pw.TextAlign.right, isBold: true, textColor: PdfColors.blue900, fontSize: dataFontSize, vPad: vPadding + 0.5),
                    _buildPdfCell(_currency.format(_parseNum(computed['gAverage'])), align: pw.TextAlign.right, isBold: true, textColor: PdfColors.green900, fontSize: dataFontSize, vPad: vPadding + 0.5),
                  ],
                ),
              ],
            ),
          ];
        },
      ),
    );

    return doc;
  }

  /// Download langsung berkas PDF Laporan Weekly Kacab
  Future<void> _downloadPdf(
    List<Map<String, dynamic>> filteredList,
    Map<String, dynamic> computed,
  ) async {
    try {
      final doc = await _buildPdfDocument(filteredList, computed);
      final fileName = 'Laporan_Weekly_Kacab_${_month1Name}_$_month3Name.pdf'.replaceAll(' ', '_');
      final bytes = await doc.save();

      await Printing.sharePdf(bytes: bytes, filename: fileName);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🎉 Berhasil download $fileName!'),
            backgroundColor: Colors.teal,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal download PDF: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  /// Cetak / Pratinjau Laporan PDF Ranking Kacab
  Future<void> _printPdf(
    List<Map<String, dynamic>> filteredList,
    Map<String, dynamic> computed,
  ) async {
    try {
      final doc = await _buildPdfDocument(filteredList, computed);
      final fileName = 'Laporan_Weekly_Kacab_${_month1Name}_$_month3Name.pdf'.replaceAll(' ', '_');
      await Printing.layoutPdf(
        onLayout: (format) async => doc.save(),
        name: fileName,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mencetak PDF: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }
  @override
  Widget build(BuildContext context) {
    // Listen to providers so view updates automatically when data arrives
    final trProvider = Provider.of<TransactionProvider>(context);
    final custProvider = Provider.of<CustomerProvider>(context);

    final computed = _computeRankingData(
      trProvider.transactions.where((t) => !t.isLocked).toList(),
      custProvider.customers,
    );
    final List<Map<String, dynamic>> rankingData = computed['outlets'] as List<Map<String, dynamic>>;
    final bool isFallbackToAll = computed['isFallback'] as bool;

    final filtered = rankingData.where((item) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final alias = item['alias'].toString().toLowerCase();
      final city = item['city'].toString().toLowerCase();
      return alias.contains(q) || city.contains(q);
    }).toList();
    final selectedKey = '${_startMonth}_$_startYear';
    final hasKey = _periodOptions.any((opt) => opt['value'] == selectedKey);
    final dropdownValue = hasKey ? selectedKey : (_periodOptions.isNotEmpty ? _periodOptions.first['value'] : null);

    final m3Date = DateTime(_startYear, _startMonth + 2, 1);
    final startMonthKey = '${_startMonth}_$_startYear';
    final endMonthKey = '${m3Date.month}_${m3Date.year}';

    final hasStartKey = _singleMonthOptions.any((o) => o['key'] == startMonthKey);
    final hasEndKey = _singleMonthOptions.any((o) => o['key'] == endMonthKey);
    final safeStartValue = hasStartKey ? startMonthKey : (_singleMonthOptions.isNotEmpty ? _singleMonthOptions.first['key'] as String? : null);
    final safeEndValue = hasEndKey ? endMonthKey : (_singleMonthOptions.isNotEmpty ? _singleMonthOptions.first['key'] as String? : null);

    final isMobile = MediaQuery.of(context).size.width < 768;

    return Container(
      color: const Color(0xFF0F172A),
      padding: EdgeInsets.all(isMobile ? 12.0 : 24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Row
          isMobile
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0284C7).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.table_chart_rounded, color: Color(0xFF38BDF8), size: 20),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'LAPORAN WEEKLY KACAB',
                            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.refresh_rounded, color: Color(0xFF38BDF8), size: 20),
                          onPressed: () => setState(() {}),
                          tooltip: 'Refresh Data',
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Cabang: JAWA TENGAH | Periode: $_month1Name - $_month3Name',
                      style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF0284C7)),
                            ),
                            child: DropdownButton<String>(
                              value: _erpSourceFilter,
                              underline: const SizedBox(),
                              dropdownColor: const Color(0xFF1E293B),
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                              items: const [
                                DropdownMenuItem(value: 'ERP_ONLY', child: Text('Filter: Data Sudah ERP')),
                                DropdownMenuItem(value: 'ALL_TRANSACTIONS', child: Text('Filter: Semua Transaksi')),
                              ],
                              onChanged: (val) {
                                if (val != null) setState(() => _erpSourceFilter = val);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Range Awal (Dialog Kalender Bulan)
                          InkWell(
                            onTap: () => _showMonthYearPickerDialog(isStart: true),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFF0284C7)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('Dari: ', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold)),
                                  Text('$_month1Name $_startYear', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                                  const SizedBox(width: 4),
                                  const Icon(Icons.calendar_month_rounded, color: Color(0xFF38BDF8), size: 14),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          // Range Akhir / Batas (Dialog Kalender Bulan)
                          InkWell(
                            onTap: () => _showMonthYearPickerDialog(isStart: false),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFF0284C7)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('Sampai: ', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold)),
                                  Text('$_month3Name', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                                  const SizedBox(width: 4),
                                  const Icon(Icons.calendar_month_rounded, color: Color(0xFF38BDF8), size: 14),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          PopupMenuButton<String>(
                            tooltip: 'Menu Opsi Titik 3',
                            offset: const Offset(0, 40),
                            color: const Color(0xFF1E293B),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: const BorderSide(color: Color(0xFF0284C7), width: 1.2),
                            ),
                            icon: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFF0284C7)),
                              ),
                              child: const Icon(Icons.more_vert_rounded, color: Color(0xFF38BDF8), size: 18),
                            ),
                            onSelected: (val) {
                              if (val == 'download_pdf' && filtered.isNotEmpty) {
                                _downloadPdf(filtered, computed);
                              } else if (val == 'print_pdf' && filtered.isNotEmpty) {
                                _printPdf(filtered, computed);
                              } else if (val == 'excel' && filtered.isNotEmpty) {
                                _exportToExcel(filtered, computed);
                              }
                            },
                            itemBuilder: (context) => [
                              const PopupMenuItem(
                                value: 'download_pdf',
                                child: Row(
                                  children: [
                                    Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFEF4444), size: 18),
                                    SizedBox(width: 10),
                                    Text('Download PDF (.pdf)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                              const PopupMenuDivider(height: 1),
                              const PopupMenuItem(
                                value: 'print_pdf',
                                child: Row(
                                  children: [
                                    Icon(Icons.print_rounded, color: Color(0xFF38BDF8), size: 18),
                                    SizedBox(width: 10),
                                    Text('Cetak / Pratinjau PDF', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                              const PopupMenuDivider(height: 1),
                              const PopupMenuItem(
                                value: 'excel',
                                child: Row(
                                  children: [
                                    Icon(Icons.table_view_rounded, color: Color(0xFF10B981), size: 18),
                                    SizedBox(width: 10),
                                    Text('Export Excel (.xlsx)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0284C7).withOpacity(0.2),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.table_chart_rounded, color: Color(0xFF38BDF8), size: 24),
                            ),
                            const SizedBox(width: 12),
                            const Text(
                              'LAPORAN WEEKLY KACAB',
                              style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Cabang: JAWA TENGAH | Periode: $_month1Name - $_month3Name',
                          style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),

                    Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF0284C7)),
                          ),
                          child: DropdownButton<String>(
                            value: _erpSourceFilter,
                            underline: const SizedBox(),
                            dropdownColor: const Color(0xFF1E293B),
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                            items: const [
                              DropdownMenuItem(value: 'ERP_ONLY', child: Text('Filter: Data Sudah ERP')),
                              DropdownMenuItem(value: 'ALL_TRANSACTIONS', child: Text('Filter: Semua Transaksi')),
                            ],
                            onChanged: (val) {
                              if (val != null) setState(() => _erpSourceFilter = val);
                            },
                          ),
                        ),
                        // Range Awal (Dialog Kalender Bulan)
                        InkWell(
                          onTap: () => _showMonthYearPickerDialog(isStart: true),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF0284C7)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('Dari: ', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold)),
                                Text('$_month1Name $_startYear', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                const SizedBox(width: 6),
                                const Icon(Icons.calendar_month_rounded, color: Color(0xFF38BDF8), size: 16),
                              ],
                            ),
                          ),
                        ),
                        // Range Akhir / Batas (Dialog Kalender Bulan)
                        InkWell(
                          onTap: () => _showMonthYearPickerDialog(isStart: false),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF0284C7)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('Sampai: ', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold)),
                                Text('$_month3Name', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                const SizedBox(width: 6),
                                const Icon(Icons.calendar_month_rounded, color: Color(0xFF38BDF8), size: 16),
                              ],
                            ),
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Menu Opsi Titik 3',
                          offset: const Offset(0, 40),
                          color: const Color(0xFF1E293B),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: const BorderSide(color: Color(0xFF0284C7), width: 1.2),
                          ),
                          icon: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF0284C7)),
                            ),
                            child: const Icon(Icons.more_vert_rounded, color: Color(0xFF38BDF8), size: 18),
                          ),
                          onSelected: (val) {
                            if (val == 'download_pdf' && filtered.isNotEmpty) {
                              _downloadPdf(filtered, computed);
                            } else if (val == 'print_pdf' && filtered.isNotEmpty) {
                              _printPdf(filtered, computed);
                            } else if (val == 'excel' && filtered.isNotEmpty) {
                              _exportToExcel(filtered, computed);
                            }
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'download_pdf',
                              child: Row(
                                children: [
                                  Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFEF4444), size: 18),
                                  SizedBox(width: 10),
                                  Text('Download PDF (.pdf)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ),
                            const PopupMenuDivider(height: 1),
                            const PopupMenuItem(
                              value: 'print_pdf',
                              child: Row(
                                children: [
                                  Icon(Icons.print_rounded, color: Color(0xFF38BDF8), size: 18),
                                  SizedBox(width: 10),
                                  Text('Cetak / Pratinjau PDF', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ),
                            const PopupMenuDivider(height: 1),
                            const PopupMenuItem(
                              value: 'excel',
                              child: Row(
                                children: [
                                  Icon(Icons.table_view_rounded, color: Color(0xFF10B981), size: 18),
                                  SizedBox(width: 10),
                                  Text('Export Excel (.xlsx)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.refresh_rounded, color: Color(0xFF38BDF8)),
                          onPressed: () => setState(() {}),
                          tooltip: 'Refresh Data',
                        ),
                      ],
                    ),
                  ],
                ),
          const SizedBox(height: 12),

          // Fallback Alert Banner
          if (isFallbackToAll) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.withOpacity(0.4)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: Colors.amber, size: 20),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Info: Transaksi belum di-set Status "SUDAH ERP" untuk periode ini. Menampilkan data berdasarkan semua transaksi.',
                      style: TextStyle(color: Colors.amberAccent, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // KPI Cards Row
          isMobile
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 220,
                        child: _buildKpiCard(
                          title: 'TOTAL RATA-RATA 3 BULAN',
                          value: _currency.format(_parseNum(computed['gAverage'])),
                          subtitle: 'Omset: ${_currency.format(_parseNum(computed['gTotal']))}',
                          icon: Icons.analytics_rounded,
                          color: Colors.greenAccent,
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 200,
                        child: _buildKpiCard(
                          title: 'TOKO PERINGKAT #1 🥇',
                          value: computed['top1Name'].toString(),
                          subtitle: 'Rata/Bln: ${_currency.format(_parseNum(computed['top1Average']))}',
                          icon: Icons.emoji_events_rounded,
                          color: Colors.amberAccent,
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 180,
                        child: _buildKpiCard(
                          title: 'TOTAL TOKO / OUTLET',
                          value: '${computed['storeCount']} Toko',
                          subtitle: 'Semua Toko Masuk Peringkat',
                          icon: Icons.store_rounded,
                          color: const Color(0xFF38BDF8),
                        ),
                      ),
                    ],
                  ),
                )
              : Row(
                  children: [
                    Expanded(
                      child: _buildKpiCard(
                        title: 'TOTAL RATA-RATA 3 BULAN',
                        value: _currency.format(_parseNum(computed['gAverage'])),
                        subtitle: 'Total Omset: ${_currency.format(_parseNum(computed['gTotal']))}',
                        icon: Icons.analytics_rounded,
                        color: Colors.greenAccent,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _buildKpiCard(
                        title: 'TOKO PERINGKAT #1 🥇',
                        value: computed['top1Name'].toString(),
                        subtitle: 'Rata-rata/Bln: ${_currency.format(_parseNum(computed['top1Average']))}',
                        icon: Icons.emoji_events_rounded,
                        color: Colors.amberAccent,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _buildKpiCard(
                        title: 'TOTAL TOKO / OUTLET',
                        value: '${computed['storeCount']} Toko',
                        subtitle: 'Semua Toko Masuk Peringkat',
                        icon: Icons.store_rounded,
                        color: const Color(0xFF38BDF8),
                      ),
                    ),
                  ],
                ),
          const SizedBox(height: 14),

          // Search Input Bar
          SizedBox(
            height: 40,
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Cari Nama Outlet / Toko / Kota...',
                hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 18),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF1E293B),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
          ),
          const SizedBox(height: 12),

          // Ranking Data Table Area
          Expanded(
            child: trProvider.isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'Belum ada data transaksi untuk periode 3 bulan ini.',
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
                        ),
                      )
                    : Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            return SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: SizedBox(
                                width: 1080,
                                child: Column(
                                  children: [
                                    // 1. STATIC TABLE HEADER (FIXED AT TOP)
                                    Container(
                                      height: 48,
                                      padding: const EdgeInsets.symmetric(horizontal: 16),
                                      decoration: const BoxDecoration(
                                        color: Color(0xFF0F172A),
                                        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                                      ),
                                      child: Row(
                                        children: [
                                          const SizedBox(width: 70, child: Text('NO', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12))),
                                          const SizedBox(width: 250, child: Text('OUTLET', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12))),
                                          SizedBox(width: 140, child: Text(_month1Name.toUpperCase(), style: const TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12))),
                                          SizedBox(width: 140, child: Text(_month2Name.toUpperCase(), style: const TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12))),
                                          SizedBox(width: 140, child: Text(_month3Name.toUpperCase(), style: const TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12))),
                                          const SizedBox(width: 150, child: Text('TOTAL', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 12))),
                                          const SizedBox(width: 190, child: Text('Rata rata Penjualan 3 Bulan', style: TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                                        ],
                                      ),
                                    ),
                                    const Divider(height: 1, color: Colors.white10),

                                    // 2. SCROLLABLE MIDDLE LIST (RANKING CUSTOMER PO ONLY)
                                    Expanded(
                                      child: ListView.separated(
                                        itemCount: filtered.length,
                                        separatorBuilder: (context, index) => const Divider(height: 1, color: Colors.white10),
                                        itemBuilder: (context, idx) {
                                          final item = filtered[idx];
                                          final int rank = (item['rank'] as num).toInt();

                                          Color badgeColor = Colors.white;
                                          String rankLabel = '$rank';
                                          if (rank == 1) {
                                            badgeColor = Colors.amber;
                                            rankLabel = '🥇 1';
                                          } else if (rank == 2) {
                                            badgeColor = Colors.grey.shade300;
                                            rankLabel = '🥈 2';
                                          } else if (rank == 3) {
                                            badgeColor = Colors.amber.shade800;
                                            rankLabel = '🥉 3';
                                          }

                                          final rankWidget = Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: rank <= 3 ? badgeColor.withOpacity(0.2) : Colors.white10,
                                              borderRadius: BorderRadius.circular(8),
                                              border: rank <= 3 ? Border.all(color: badgeColor, width: 0.8) : null,
                                            ),
                                            child: Text(
                                              rankLabel,
                                              style: TextStyle(color: badgeColor, fontWeight: FontWeight.bold, fontSize: 11),
                                            ),
                                          );

                                          return Container(
                                            height: 48,
                                            padding: const EdgeInsets.symmetric(horizontal: 16),
                                            color: rank == 1 ? Colors.amber.withOpacity(0.05) : (idx % 2 == 0 ? Colors.transparent : Colors.white.withOpacity(0.02)),
                                            child: Row(
                                              children: [
                                                SizedBox(width: 70, child: Align(alignment: Alignment.centerLeft, child: rankWidget)),
                                                SizedBox(
                                                  width: 250,
                                                  child: Text(
                                                    item['alias'].toString(),
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontWeight: FontWeight.bold,
                                                      fontSize: 13,
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                SizedBox(width: 140, child: Text(_currency.format(_parseNum(item['month1'])), style: const TextStyle(color: Colors.white70, fontSize: 12))),
                                                SizedBox(width: 140, child: Text(_currency.format(_parseNum(item['month2'])), style: const TextStyle(color: Colors.white70, fontSize: 12))),
                                                SizedBox(width: 140, child: Text(_currency.format(_parseNum(item['month3'])), style: const TextStyle(color: Colors.white70, fontSize: 12))),
                                                SizedBox(width: 150, child: Text(_currency.format(_parseNum(item['total'])), style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13))),
                                                SizedBox(width: 190, child: Text(_currency.format(_parseNum(item['average'])), style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 13))),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    ),

                                    const Divider(height: 1, color: Color(0xFF0284C7)),

                                    // 3. STATIC GRANDTOTAL FOOTER (FIXED AT BOTTOM)
                                    Container(
                                      height: 52,
                                      padding: const EdgeInsets.symmetric(horizontal: 16),
                                      decoration: const BoxDecoration(
                                        color: Color(0xFF0F172A),
                                        borderRadius: BorderRadius.vertical(bottom: Radius.circular(12)),
                                      ),
                                      child: Row(
                                        children: [
                                          const SizedBox(width: 70, child: Text('TOTAL', style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                                          const SizedBox(width: 250, child: Text('TOTAL GRANDTOTAL (SEMUA)', style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 13))),
                                          SizedBox(width: 140, child: Text(_currency.format(_parseNum(computed['gM1'])), style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                                          SizedBox(width: 140, child: Text(_currency.format(_parseNum(computed['gM2'])), style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                                          SizedBox(width: 140, child: Text(_currency.format(_parseNum(computed['gM3'])), style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                                          SizedBox(width: 150, child: Text(_currency.format(_parseNum(computed['gTotal'])), style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13))),
                                          SizedBox(width: 190, child: Text(_currency.format(_parseNum(computed['gAverage'])), style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 13))),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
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

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(color: Color(0xFF64748B), fontSize: 10),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}