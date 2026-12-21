import 'package:cloud_firestore/cloud_firestore.dart';

class TransactionItem {
  final String productId;
  final String productName;
  final double price;
  final double qty; // in pieces
  final double deliveredQty; // in pieces (physical qty shipped so far)
  final double discountPercent; // e.g. 17.5 for 17.5%
  final double subtotal;
  final double sizeGrams;
  final double weightKg; // Calculated as qty * sizeGrams / 1000
  final bool isBonus; // true if this item is a free bonus (price = 0)

  TransactionItem({
    required this.productId,
    required this.productName,
    required this.price,
    required this.qty,
    double? deliveredQty,
    required this.discountPercent,
    required this.subtotal,
    required this.sizeGrams,
    this.isBonus = false,
  })  : deliveredQty = (deliveredQty ?? 0.0).clamp(0.0, qty),
        weightKg = (qty * sizeGrams) / 1000.0;

  double get remainingQty => (qty - deliveredQty).clamp(0.0, qty);
  bool get isDeliveredDone => remainingQty <= 0.001;
  double get deliveredSubtotal => qty > 0 ? (subtotal * (deliveredQty / qty)) : 0.0;

  /// Returns the product name cleaned of any redundant '(BONUS)' text
  String get cleanProductName {
    return productName.replaceAll(RegExp(r'\s*\(BONUS\)', caseSensitive: false), '').trim();
  }

  /// Returns the formatted display name with a single '(BONUS)' if this item is a bonus
  String get displayNameWithBonus {
    final clean = cleanProductName;
    return isBonus ? '$clean (BONUS)' : clean;
  }

  TransactionItem copyWith({
    String? productId,
    String? productName,
    double? price,
    double? qty,
    double? deliveredQty,
    double? discountPercent,
    double? subtotal,
    double? sizeGrams,
    bool? isBonus,
  }) {
    return TransactionItem(
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      price: price ?? this.price,
      qty: qty ?? this.qty,
      deliveredQty: deliveredQty ?? this.deliveredQty,
      discountPercent: discountPercent ?? this.discountPercent,
      subtotal: subtotal ?? this.subtotal,
      sizeGrams: sizeGrams ?? this.sizeGrams,
      isBonus: isBonus ?? this.isBonus,
    );
  }

  factory TransactionItem.fromMap(Map<String, dynamic> map, {String? parentStatus}) {
    final double qtyVal = (map['qty'] ?? 0.0).toDouble();
    final bool hasDeliveredField = map.containsKey('deliveredQty') && map['deliveredQty'] != null;
    final double deliveredVal = hasDeliveredField
        ? (map['deliveredQty'] as num).toDouble()
        : ((parentStatus == 'DIKIRIM') ? qtyVal : 0.0);

    return TransactionItem(
      productId: map['productId'] ?? '',
      productName: map['productName'] ?? '',
      price: (map['price'] ?? 0.0).toDouble(),
      qty: qtyVal,
      deliveredQty: deliveredVal,
      discountPercent: (map['discountPercent'] ?? 0.0).toDouble(),
      subtotal: (map['subtotal'] ?? 0.0).toDouble(),
      sizeGrams: (map['sizeGrams'] ?? 0.0).toDouble(),
      isBonus: map['isBonus'] ?? false,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'productId': productId,
      'productName': productName,
      'price': price,
      'qty': qty,
      'deliveredQty': deliveredQty,
      'discountPercent': discountPercent,
      'subtotal': subtotal,
      'sizeGrams': sizeGrams,
      'weightKg': weightKg,
      'isBonus': isBonus,
    };
  }
}

class DeliveryBatchItem {
  final String productId;
  final String productName;
  final double qty;
  final double subtotal;
  final bool isBonus;

  DeliveryBatchItem({
    required this.productId,
    required this.productName,
    required this.qty,
    required this.subtotal,
    this.isBonus = false,
  });

  factory DeliveryBatchItem.fromMap(Map<String, dynamic> map) {
    return DeliveryBatchItem(
      productId: map['productId'] ?? '',
      productName: map['productName'] ?? '',
      qty: (map['qty'] ?? 0.0).toDouble(),
      subtotal: (map['subtotal'] ?? 0.0).toDouble(),
      isBonus: map['isBonus'] ?? false,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'productId': productId,
      'productName': productName,
      'qty': qty,
      'subtotal': subtotal,
      'isBonus': isBonus,
    };
  }
}

class DeliveryBatch {
  final int batchNumber;
  final DateTime deliveryDate;
  final List<DeliveryBatchItem> items;

  DeliveryBatch({
    required this.batchNumber,
    required this.deliveryDate,
    required this.items,
  });

  double get totalSubtotal => items.fold(0.0, (s, i) => s + (i.isBonus ? 0.0 : i.subtotal));
  double get totalQty => items.fold(0.0, (s, i) => s + i.qty);

  factory DeliveryBatch.fromMap(Map<String, dynamic> map) {
    DateTime dt = DateTime.now();
    final rawDt = map['deliveryDate'];
    if (rawDt is Timestamp) {
      dt = rawDt.toDate();
    } else if (rawDt is String) {
      dt = DateTime.tryParse(rawDt) ?? DateTime.now();
    }
    return DeliveryBatch(
      batchNumber: (map['batchNumber'] ?? 1) as int,
      deliveryDate: dt,
      items: (map['items'] as List<dynamic>?)
              ?.map((e) => DeliveryBatchItem.fromMap(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'batchNumber': batchNumber,
      'deliveryDate': Timestamp.fromDate(deliveryDate),
      'items': items.map((e) => e.toMap()).toList(),
    };
  }
}

class Transaction {
  final String invoiceNo; // auto-incrementing or custom ID (e.g. "625", "SA1", "SA34")
  final String customerId;
  final String customerName;
  final String aliasName;
  final DateTime date;
  final DateTime? deliveryDate;
  final String city;
  final String province;
  final String country;
  final List<TransactionItem> items;
  final double grandTotal;
  final String note;
  final String status; // 'DIKIRIM', 'PENDING'
  final String statusTransfer; // 'PAID', 'UNPAID'
  final DateTime? transferDate;
  final DateTime? erpSyncDate;
  final String createdBy;
  final DateTime createdAt;
  final double returnAmount;
  final bool hasReturn;
  final List<TransactionItem> movedItems; // History of items moved to another invoice
  final String movedToInvoice; // Target invoice number for moved items
  final bool isLocked;
  final List<String> sourceInvoices; // List of source invoice numbers if this is an LA invoice (e.g. ['SA58', 'SA59', ...])
  final String lampiranInvoiceNo; // Target LA invoice number if this invoice is merged into an LA (e.g. 'LA2')
  final bool isLampiran; // true if this invoice is an LA / Lampiran invoice
  final String? transferReceiptUrl;
  final List<DeliveryBatch> deliveryBatches;

  Transaction({
    required this.invoiceNo,
    required this.customerId,
    required this.customerName,
    required this.aliasName,
    required this.date,
    this.deliveryDate,
    required this.city,
    required this.province,
    required this.country,
    required this.items,
    required this.grandTotal,
    required this.note,
    required this.status,
    required this.statusTransfer,
    this.transferDate,
    this.erpSyncDate,
    required this.createdBy,
    required this.createdAt,
    this.returnAmount = 0.0,
    this.hasReturn = false,
    this.movedItems = const [],
    this.movedToInvoice = '',
    this.isLocked = false,
    this.sourceInvoices = const [],
    this.lampiranInvoiceNo = '',
    this.isLampiran = false,
    this.transferReceiptUrl,
    this.deliveryBatches = const [],
  });

  double get netGrandTotal => (grandTotal - returnAmount).clamp(0.0, double.infinity);
  double get deliveredTotal => items.fold(0.0, (sum, it) => sum + (it.isBonus ? 0.0 : it.deliveredSubtotal)).roundToDouble();
  double get remainingTotal => (grandTotal - deliveredTotal).clamp(0.0, double.infinity);
  bool get hasRemainingDelivery => items.any((it) => !it.isDeliveredDone);

  factory Transaction.fromMap(Map<String, dynamic> map, String docId) {
    final status = map['status'] ?? 'PENDING';
    final itemsList = (map['items'] as List<dynamic>?)
            ?.map((item) => TransactionItem.fromMap(item as Map<String, dynamic>, parentStatus: status))
            .toList() ??
        [];

    final calculatedTotal = itemsList.fold(0.0, (sum, item) => sum + (item.isBonus ? 0.0 : item.subtotal)).roundToDouble();
    final finalGrandTotal = calculatedTotal > 0 ? calculatedTotal : ((map['grandTotal'] ?? 0.0) as num).toDouble().roundToDouble();

    final rawDeliveryDate = map['deliveryDate'] != null ? (map['deliveryDate'] as Timestamp).toDate() : null;
    final deliveryDate = (status == 'DIKIRIM' || status == 'PARSIAL') ? rawDeliveryDate : null;

    final String finalInvoiceNo = map['invoiceNo']?.toString().isNotEmpty == true 
        ? map['invoiceNo'].toString() 
        : docId;

    final retAmt = (map['returnAmount'] ?? 0.0).toDouble();
    final hasRet = (map['hasReturn'] ?? false) || retAmt > 0;

    final movedItemsList = (map['movedItems'] as List<dynamic>?)
            ?.map((item) => TransactionItem.fromMap(item as Map<String, dynamic>, parentStatus: status))
            .toList() ??
        [];

    final sourceInvoicesList = (map['sourceInvoices'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];
    final lampiranInvNo = (map['lampiranInvoiceNo'] ?? '').toString();
    final bool isLampiran = (map['isLampiran'] == true) ||
        finalInvoiceNo.toString().toUpperCase().replaceAll('#', '').trim().startsWith('LA');

    final batchesList = (map['deliveryBatches'] as List<dynamic>?)
            ?.map((b) => DeliveryBatch.fromMap(b as Map<String, dynamic>))
            .toList() ??
        [];

    return Transaction(
      invoiceNo: finalInvoiceNo,
      customerId: map['customerId'] ?? '',
      customerName: map['customerName'] ?? '',
      aliasName: map['aliasName'] ?? '',
      date: (map['date'] as Timestamp).toDate(),
      deliveryDate: deliveryDate,
      city: map['city'] ?? '',
      province: map['province'] ?? '',
      country: map['country'] ?? 'INDONESIA',
      items: itemsList,
      grandTotal: finalGrandTotal,
      note: map['note'] ?? '',
      status: status,
      statusTransfer: map['statusTransfer'] ?? 'UNPAID',
      transferDate: (map['transferDate'] as Timestamp?)?.toDate(),
      erpSyncDate: (map['erpSyncDate'] as Timestamp?)?.toDate(),
      createdBy: map['createdBy'] ?? '',
      createdAt: (map['createdAt'] as Timestamp).toDate(),
      returnAmount: retAmt,
      hasReturn: hasRet,
      movedItems: movedItemsList,
      movedToInvoice: map['movedToInvoice'] ?? '',
      isLocked: map['isLocked'] == true,
      sourceInvoices: sourceInvoicesList,
      lampiranInvoiceNo: lampiranInvNo,
      isLampiran: isLampiran,
      transferReceiptUrl: map['transferReceiptUrl'] ?? map['receiptUrl'],
      deliveryBatches: batchesList,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'invoiceNo': invoiceNo,
      'customerId': customerId,
      'customerName': customerName,
      'aliasName': aliasName,
      'date': Timestamp.fromDate(date),
      'deliveryDate': deliveryDate != null ? Timestamp.fromDate(deliveryDate!) : null,
      'city': city,
      'province': province,
      'country': country,
      'items': items.map((item) => item.toMap()).toList(),
      'grandTotal': grandTotal,
      'note': note,
      'status': status,
      'statusTransfer': statusTransfer,
      'transferDate': transferDate != null ? Timestamp.fromDate(transferDate!) : null,
      'erpSyncDate': erpSyncDate != null ? Timestamp.fromDate(erpSyncDate!) : null,
      'createdBy': createdBy,
      'createdAt': Timestamp.fromDate(createdAt),
      'returnAmount': returnAmount,
      'hasReturn': hasReturn,
      'movedItems': movedItems.map((item) => item.toMap()).toList(),
      'movedToInvoice': movedToInvoice,
      'isLocked': isLocked,
      'sourceInvoices': sourceInvoices,
      'lampiranInvoiceNo': lampiranInvoiceNo,
      'isLampiran': isLampiran,
      if (transferReceiptUrl != null && transferReceiptUrl!.isNotEmpty) 'transferReceiptUrl': transferReceiptUrl,
      'deliveryBatches': deliveryBatches.map((b) => b.toMap()).toList(),
    };
  }
}
