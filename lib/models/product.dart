import 'package:cloud_firestore/cloud_firestore.dart';

class Product {
  final String id; // unique doc ID
  final String kodeInduk; // parent group code (e.g. BRSM-500)
  final String name; // maps to NAMA_BARANG
  final double price;
  final double pricePoSo; // Harga referensi PT PO / CV SO (PFS PO/SO) untuk ERP pusat
  final double stock;
  final int isiKarton;
  final double sizeGrams;
  final String odooName; // Nama barang persis di Odoo ERP (e.g. [PRODUK LK] BRS ORI 7 PCS 500 g LK)
  final String stockNote; // Catatan kaki / pengingat selisih fisik (tidak mengubah stok & opname)
  final double physicalDiff; // Selisih fisik vs sistem (e.g. -25 atau +25)
  final DateTime? stockNoteUpdatedAt;

  Product({
    required this.id,
    String? kodeInduk,
    required this.name,
    required this.price,
    this.pricePoSo = 0.0,
    required this.stock,
    required this.isiKarton,
    required this.sizeGrams,
    this.odooName = '',
    this.stockNote = '',
    this.physicalDiff = 0.0,
    this.stockNoteUpdatedAt,
  }) : kodeInduk = (kodeInduk != null && kodeInduk.isNotEmpty) ? kodeInduk : id;

  bool get hasStockNote => stockNote.trim().isNotEmpty || physicalDiff != 0.0;
  double get estimatedPhysicalStock => stock + physicalDiff;

  factory Product.fromMap(Map<String, dynamic> map, String docId) {
    final rawKodeInduk = map['kodeInduk']?.toString();
    DateTime? parsedNoteDate;
    final rawNoteDate = map['stockNoteUpdatedAt'];
    if (rawNoteDate is Timestamp) {
      parsedNoteDate = rawNoteDate.toDate();
    } else if (rawNoteDate is String && rawNoteDate.isNotEmpty) {
      parsedNoteDate = DateTime.tryParse(rawNoteDate);
    }

    return Product(
      id: docId,
      kodeInduk: (rawKodeInduk != null && rawKodeInduk.isNotEmpty) ? rawKodeInduk : docId,
      name: map['name'] ?? '',
      price: (map['price'] ?? 0.0).toDouble(),
      pricePoSo: (map['pricePoSo'] ?? map['pricePfsPo'] ?? 0.0).toDouble(),
      stock: (map['stock'] ?? 0.0).toDouble(),
      isiKarton: map['isiKarton'] ?? 0,
      sizeGrams: (map['sizeGrams'] ?? 0.0).toDouble(),
      odooName: map['odooName']?.toString() ?? '',
      stockNote: map['stockNote']?.toString() ?? '',
      physicalDiff: ((map['physicalDiff'] ?? 0.0) as num).toDouble(),
      stockNoteUpdatedAt: parsedNoteDate,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'kodeInduk': kodeInduk,
      'name': name,
      'price': price,
      'pricePoSo': pricePoSo,
      'stock': stock,
      'isiKarton': isiKarton,
      'sizeGrams': sizeGrams,
      'odooName': odooName,
      'stockNote': stockNote,
      'physicalDiff': physicalDiff,
      'stockNoteUpdatedAt': stockNoteUpdatedAt != null ? Timestamp.fromDate(stockNoteUpdatedAt!) : null,
    };
  }

  // Parse size from product name, e.g. "BAKSO AYAM 250 G" -> 250
  static double parseSizeFromName(String name) {
    name = name.toUpperCase();
    final regex = RegExp(r'(\d+)\s*G');
    final match = regex.firstMatch(name);
    if (match != null) {
      return double.tryParse(match.group(1) ?? '0') ?? 0.0;
    }
    return 0.0;
  }

  Product copyWith({
    String? id,
    String? kodeInduk,
    String? name,
    double? price,
    double? pricePoSo,
    double? stock,
    int? isiKarton,
    double? sizeGrams,
    String? odooName,
    String? stockNote,
    double? physicalDiff,
    DateTime? stockNoteUpdatedAt,
    bool clearStockNoteDate = false,
  }) {
    return Product(
      id: id ?? this.id,
      kodeInduk: kodeInduk ?? this.kodeInduk,
      name: name ?? this.name,
      price: price ?? this.price,
      pricePoSo: pricePoSo ?? this.pricePoSo,
      stock: stock ?? this.stock,
      isiKarton: isiKarton ?? this.isiKarton,
      sizeGrams: sizeGrams ?? this.sizeGrams,
      odooName: odooName ?? this.odooName,
      stockNote: stockNote ?? this.stockNote,
      physicalDiff: physicalDiff ?? this.physicalDiff,
      stockNoteUpdatedAt: clearStockNoteDate ? null : (stockNoteUpdatedAt ?? this.stockNoteUpdatedAt),
    );
  }
}
