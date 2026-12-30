import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import '../models/ai_knowledge_rule.dart';
import '../models/customer_product_history.dart';
import '../models/incoming_po_chat.dart';
import '../models/wa_gateway_session.dart';
import '../models/wa_auto_po_settings.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/product.dart';
import '../models/customer.dart';
import '../models/staff.dart';
import '../models/attendance_record.dart';
import '../models/transaction.dart' as model_tr;
import '../models/transaction_return.dart';
import '../models/operational_invoice.dart';
import '../models/operational_category.dart';
import '../models/operational_payment_method.dart';
import '../models/stock_mutation.dart';
import '../models/wa_contact.dart';
import '../models/bo_wa_contact.dart';
import '../models/invoice_print_log.dart';
import '../models/remote_print_command.dart';
import '../models/receivable.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';

class FirebaseService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseStorage _storage = FirebaseStorage.instance;

  // ==========================================
  // INVOICE PRINT & DATE SELECTION AUDIT LOGS
  // ==========================================

  Future<void> logInvoicePrint({
    required dynamic invoiceNo,
    required String customerName,
    required DateTime originalDate,
    DateTime? originalDeliveryDate,
    required DateTime printedDeliveryDate,
    required String optionType, // 'TANGGAL_AWAL' | 'TANGGAL_BARU'
    required String actionType, // 'PRINT' | 'DOWNLOAD'
    required String userId,
    required String userName,
    required String userUsername,
    required String userRole,
    required bool isDeveloper,
    required double grandTotal,
  }) async {
    try {
      await _db.collection('invoice_print_logs').add({
        'invoiceNo': invoiceNo,
        'customerName': customerName,
        'originalDate': Timestamp.fromDate(originalDate),
        if (originalDeliveryDate != null) 'originalDeliveryDate': Timestamp.fromDate(originalDeliveryDate),
        'printedDeliveryDate': Timestamp.fromDate(printedDeliveryDate),
        'optionType': optionType,
        'actionType': actionType,
        'userId': userId,
        'userName': userName,
        'userUsername': userUsername,
        'userRole': userRole,
        'isDeveloper': isDeveloper,
        'timestamp': Timestamp.now(),
        'grandTotal': grandTotal,
      });
    } catch (e) {
      debugPrint('Error logging invoice print: $e');
    }
  }

  Stream<List<InvoicePrintLog>> streamInvoicePrintLogs({int limit = 50}) {
    return _db.collection('invoice_print_logs')
        .orderBy('timestamp', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => InvoicePrintLog.fromFirestore(doc)).toList();
    });
  }

  Future<void> deleteInvoicePrintLog(String logId) async {
    try {
      await _db.collection('invoice_print_logs').doc(logId).delete();
    } catch (e) {
      debugPrint('Error deleting print log: $e');
    }
  }

  Future<void> clearAllInvoicePrintLogs() async {
    try {
      final snap = await _db.collection('invoice_print_logs').get();
      final batch = _db.batch();
      for (var doc in snap.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    } catch (e) {
      debugPrint('Error clearing all print logs: $e');
    }
  }

  // ==========================================
  // REMOTE PRINT COMMANDS (WFH -> OFFICE PRINTER)
  // ==========================================

  Future<String?> sendRemotePrintCommand({
    required dynamic invoiceNo,
    required String customerName,
    DateTime? deliveryDate,
    required DateTime printedDeliveryDate,
    required String optionType, // 'TANGGAL_AWAL' | 'TANGGAL_BARU'
    required String requestedByUserId,
    required String requestedByUserName,
    String? targetUserId,
    String targetUserRole = 'kacab',
    double grandTotal = 0.0,
  }) async {
    try {
      final docRef = _db.collection('remote_print_commands').doc();
      final cmd = RemotePrintCommand(
        id: docRef.id,
        invoiceNo: invoiceNo.toString().replaceAll('#', '').trim(),
        customerName: customerName,
        deliveryDate: deliveryDate,
        printedDeliveryDate: printedDeliveryDate,
        optionType: optionType,
        status: 'PENDING',
        requestedByUserId: requestedByUserId,
        requestedByUserName: requestedByUserName,
        targetUserId: targetUserId,
        targetUserRole: targetUserRole,
        createdAt: DateTime.now(),
        grandTotal: grandTotal,
      );

      await docRef.set(cmd.toMap());
      return docRef.id;
    } catch (e) {
      debugPrint('Error sending remote print command: $e');
      return null;
    }
  }

  Stream<List<RemotePrintCommand>> streamPendingPrintCommands({String? targetUserId, String role = 'kacab'}) {
    return _db
        .collection('remote_print_commands')
        .where('status', isEqualTo: 'PENDING')
        .snapshots()
        .map((snapshot) {
      final all = snapshot.docs.map((doc) => RemotePrintCommand.fromFirestore(doc)).toList();
      // Filter in memory for role or specific target user
      return all.where((cmd) {
        if (targetUserId != null && cmd.targetUserId != null && cmd.targetUserId!.isNotEmpty && cmd.targetUserId != targetUserId) {
          return false;
        }
        if (cmd.targetUserRole != 'all' && cmd.targetUserRole.toLowerCase() != role.toLowerCase()) {
          return false;
        }
        return true;
      }).toList();
    });
  }

  Future<void> updatePrintCommandStatus(
    String commandId,
    String status, {
    String? errorMessage,
    String? printerStationName,
  }) async {
    try {
      final Map<String, dynamic> updateData = {
        'status': status,
      };
      if (status == 'PROCESSING' || status == 'COMPLETED' || status == 'FAILED') {
        updateData['processedAt'] = Timestamp.now();
      }
      if (errorMessage != null) {
        updateData['errorMessage'] = errorMessage;
      }
      if (printerStationName != null) {
        updateData['printerStationName'] = printerStationName;
      }

      await _db.collection('remote_print_commands').doc(commandId).update(updateData);
    } catch (e) {
      debugPrint('Error updating print command status: $e');
    }
  }

  Stream<List<RemotePrintCommand>> streamRecentPrintCommands({int limit = 30}) {
    return _db.collection('remote_print_commands')
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => RemotePrintCommand.fromFirestore(doc)).toList();
    });
  }

  Future<void> deletePrintCommand(String commandId) async {
    try {
      await _db.collection('remote_print_commands').doc(commandId).delete();
    } catch (e) {
      debugPrint('Error deleting print command: $e');
    }
  }

  Future<void> clearAllPrintCommands() async {
    try {
      final snap = await _db.collection('remote_print_commands').get();
      final batch = _db.batch();
      for (var doc in snap.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    } catch (e) {
      debugPrint('Error clearing all print commands: $e');
    }
  }

  // ==========================================
  // PRODUCTS CRUD
  // ==========================================

  Stream<List<Product>> streamProducts() {
    return _db.collection('products').snapshots().map((snapshot) {
      return snapshot.docs
          .map((doc) => Product.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  Future<void> saveProduct(Product product, {bool logMutation = false, double? oldStock}) async {
    await _db.collection('products').doc(product.id).set(product.toMap());

    if (product.kodeInduk.isNotEmpty) {
      final query = await _db
          .collection('products')
          .where('kodeInduk', isEqualTo: product.kodeInduk)
          .get();

      if (query.docs.isNotEmpty) {
        final batch = _db.batch();
        for (var doc in query.docs) {
          batch.update(doc.reference, {'stock': product.stock});
        }
        await batch.commit();
      }
    }

    // Log stock mutation for manual edits
    if (logMutation && oldStock != null && oldStock != product.stock) {
      final delta = product.stock - oldStock;
      await _logStockMutations([
        StockMutation(
          id: '',
          kodeInduk: product.kodeInduk,
          productName: product.name,
          type: 'EDIT_MANUAL',
          qty: delta,
          stockBefore: oldStock,
          stockAfter: product.stock,
          reference: 'Edit Manual Master Barang',
          timestamp: DateTime.now(),
        ),
      ]);
    }
  }

  /// Simpan atau hapus catatan kaki stok fisik per produk / kodeInduk TANPA mengubah angka stok & mutasi
  Future<void> updateProductStockNote(
    Product product, {
    required String stockNote,
    required double physicalDiff,
  }) async {
    final cleanNote = stockNote.trim();
    final hasNote = cleanNote.isNotEmpty || physicalDiff != 0.0;
    final updateData = <String, dynamic>{
      'stockNote': cleanNote,
      'physicalDiff': physicalDiff,
      'stockNoteUpdatedAt': hasNote ? Timestamp.now() : null,
    };

    if (product.kodeInduk.isNotEmpty) {
      final query = await _db
          .collection('products')
          .where('kodeInduk', isEqualTo: product.kodeInduk)
          .get();

      if (query.docs.isNotEmpty) {
        final batch = _db.batch();
        for (var doc in query.docs) {
          batch.update(doc.reference, updateData);
        }
        await batch.commit();
        return;
      }
    }
    await _db.collection('products').doc(product.id).update(updateData);
  }

  // ==========================================
  // STOCK MUTATION LOGGING
  // ==========================================

  Future<void> _logStockMutations(List<StockMutation> mutations) async {
    try {
      final batch = _db.batch();
      for (var m in mutations) {
        final docRef = _db.collection('stock_mutations').doc();
        batch.set(docRef, m.toFirestore());
      }
      await batch.commit();
    } catch (e) {
      debugPrint('Error logging stock mutations: $e');
    }
  }

  Stream<List<StockMutation>> streamStockMutations(
    String kodeInduk, {
    DateTime? startDate,
    DateTime? endDate,
    DateTime? date,
    int limit = 500,
  }) {
    DateTime? start = startDate;
    DateTime? end = endDate;
    if (date != null && start == null && end == null) {
      start = DateTime(date.year, date.month, date.day, 0, 0, 0);
      end = DateTime(date.year, date.month, date.day, 23, 59, 59, 999);
    }

    // Query by kodeInduk only (no composite index required in Firestore)
    return _db
        .collection('stock_mutations')
        .where('kodeInduk', isEqualTo: kodeInduk)
        .snapshots()
        .map((snapshot) {
      var list = snapshot.docs.map((doc) => StockMutation.fromFirestore(doc)).toList();

      if (start != null) {
        final s = start;
        list = list.where((m) => m.timestamp.isAfter(s.subtract(const Duration(seconds: 1)))).toList();
      }
      if (end != null) {
        final e = end;
        list = list.where((m) => m.timestamp.isBefore(e.add(const Duration(seconds: 1)))).toList();
      }

      list.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      if (list.length > limit) {
        list = list.sublist(0, limit);
      }
      return list;
    });
  }

  Stream<List<StockMutation>> streamAllStockMutations({
    DateTime? startDate,
    DateTime? endDate,
    DateTime? date,
    int limit = 500,
  }) {
    DateTime? start = startDate;
    DateTime? end = endDate;
    if (date != null && start == null && end == null) {
      start = DateTime(date.year, date.month, date.day, 0, 0, 0);
      end = DateTime(date.year, date.month, date.day, 23, 59, 59, 999);
    }

    Query query = _db.collection('stock_mutations');
    if (start != null) {
      query = query.where('timestamp', isGreaterThanOrEqualTo: Timestamp.fromDate(start));
    }
    if (end != null) {
      query = query.where('timestamp', isLessThanOrEqualTo: Timestamp.fromDate(end));
    }

    return query.snapshots().map((snapshot) {
      var list = snapshot.docs.map((doc) => StockMutation.fromFirestore(doc)).toList();
      list.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      if (list.length > limit) {
        list = list.sublist(0, limit);
      }
      return list;
    });
  }

  Future<void> deleteProduct(String id) async {
    await _db.collection('products').doc(id).delete();
  }

  Future<void> syncAllKodeIndukStocksToFirestore(Map<String, double> kodeIndukStockMap) async {
    try {
      final batch = _db.batch();
      bool needsCommit = false;

      for (var entry in kodeIndukStockMap.entries) {
        if (entry.key.isNotEmpty && entry.value > 0) {
          final query = await _db
              .collection('products')
              .where('kodeInduk', isEqualTo: entry.key)
              .get();

          for (var doc in query.docs) {
            final double currentDocStock = (doc.data()['stock'] ?? 0.0).toDouble();
            if (currentDocStock != entry.value) {
              batch.update(doc.reference, {'stock': entry.value});
              needsCommit = true;
            }
          }
        }
      }

      if (needsCommit) {
        await batch.commit();
      }
    } catch (e) {
      debugPrint("Error syncing kodeInduk stocks to Firestore: $e");
    }
  }

  // ==========================================
  // CUSTOMERS CRUD & ID GENERATION
  // ==========================================

  Stream<List<Customer>> streamCustomers() {
    return _db.collection('customers').snapshots().map((snapshot) {
      return snapshot.docs
          .map((doc) => Customer.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  Future<void> saveCustomer(Customer customer) async {
    await _db.collection('customers').doc(customer.id).set(customer.toMap());
  }

  Future<void> updateCustomerDeposit(String customerId, double newDeposit) async {
    await _db.collection('customers').doc(customerId).update({
      'depositBalance': newDeposit,
    });
  }

  Future<void> deleteCustomer(String id) async {
    await _db.collection('customers').doc(id).delete();
  }

  /// Compresses raw image bytes to crisp HD quality (max dimension 1600px, 85% JPEG quality).
  /// Guarantees that NIK, names, dates, and faces are crystal clear and sharp (no blur, no pixel blocks),
  /// while shrinking file size to ~150-250 KB to save Firebase storage limit.
  Uint8List compressKtpImage(Uint8List rawBytes) {
    // If the image is already compact (<= 800 KB), bypass pure-Dart decompression for instant saving (< 0.5s)
    if (rawBytes.lengthInBytes <= 800 * 1024) {
      return rawBytes;
    }

    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;

      img.Image resized = decoded;
      const maxDim = 1600;
      if (decoded.width > maxDim || decoded.height > maxDim) {
        if (decoded.width >= decoded.height) {
          resized = img.copyResize(decoded, width: maxDim, interpolation: img.Interpolation.linear);
        } else {
          resized = img.copyResize(decoded, height: maxDim, interpolation: img.Interpolation.linear);
        }
      }

      final compressed = img.encodeJpg(resized, quality: 85);
      return Uint8List.fromList(compressed);
    } catch (e) {
      debugPrint('KTP compression error, using raw bytes: $e');
      return rawBytes;
    }
  }

  Future<String> uploadCustomerKtpImage({
    required String customerId,
    required Uint8List imageBytes,
  }) async {
    final optimizedBytes = compressKtpImage(imageBytes);
    final cleanId = customerId.trim().replaceAll(RegExp(r'[^\w\-]'), '_');
    final objectPath = 'customers/ktp/$cleanId.jpg';
    const bucketName = 'aplikasi-transaksi-fiva-frozen.firebasestorage.app';

    // 1. Direct Firebase Storage REST Upload (Fast, reliable, bypasses web SDK hangs)
    try {
      final user = FirebaseAuth.instance.currentUser;
      final idToken = await user?.getIdToken();
      final uploadUrl = Uri.parse(
        'https://firebasestorage.googleapis.com/v0/b/$bucketName/o?name=${Uri.encodeComponent(objectPath)}',
      );

      final response = await http.post(
        uploadUrl,
        headers: {
          if (idToken != null && idToken.isNotEmpty) 'Authorization': 'Firebase $idToken',
          'Content-Type': 'image/jpeg',
        },
        body: optimizedBytes,
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final bucket = data['bucket'] ?? bucketName;
        final name = data['name'] ?? objectPath;
        final token = data['downloadTokens'] ?? '';
        return 'https://firebasestorage.googleapis.com/v0/b/$bucket/o/${Uri.encodeComponent(name)}?alt=media&token=$token';
      } else {
        debugPrint('REST storage upload status ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      debugPrint('REST storage upload attempt notice: $e');
    }

    // 2. Fallback via Firebase Storage SDK
    final ref = _storage.ref().child(objectPath);
    final metadata = SettableMetadata(
      contentType: 'image/jpeg',
      cacheControl: 'public, max-age=31536000',
      customMetadata: {
        'customerId': customerId,
        'uploadedAt': DateTime.now().toIso8601String(),
      },
    );

    final uploadTask = await ref.putData(optimizedBytes, metadata).timeout(
      const Duration(seconds: 40),
      onTimeout: () => throw TimeoutException('Waktu upload foto KTP habis (koneksi lambat). Silakan coba lagi.'),
    );
    final downloadUrl = await uploadTask.ref.getDownloadURL();
    return downloadUrl;
  }

  Future<String> uploadPaymentReceiptImage({
    required String invoiceNo,
    required Uint8List imageBytes,
  }) async {
    final cleanInv = invoiceNo.trim().replaceAll(RegExp(r'[^\w\-]'), '_');
    final filename = 'receipt_${cleanInv}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final objectPath = 'receipts/$cleanInv/$filename';
    const bucketName = 'aplikasi-transaksi-fiva-frozen.firebasestorage.app';

    // 1. Direct Firebase Storage REST Upload (Fast & reliable)
    try {
      final user = FirebaseAuth.instance.currentUser;
      final idToken = await user?.getIdToken();
      final uploadUrl = Uri.parse(
        'https://firebasestorage.googleapis.com/v0/b/$bucketName/o?name=${Uri.encodeComponent(objectPath)}',
      );

      final response = await http.post(
        uploadUrl,
        headers: {
          if (idToken != null && idToken.isNotEmpty) 'Authorization': 'Firebase $idToken',
          'Content-Type': 'image/jpeg',
        },
        body: imageBytes,
      ).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final bucket = data['bucket'] ?? bucketName;
        final name = data['name'] ?? objectPath;
        final token = data['downloadTokens'] ?? '';
        return 'https://firebasestorage.googleapis.com/v0/b/$bucket/o/${Uri.encodeComponent(name)}?alt=media&token=$token';
      }
    } catch (e) {
      debugPrint('REST receipt upload notice: $e');
    }

    // 2. Fallback via Firebase Storage SDK
    final ref = _storage.ref().child(objectPath);
    final metadata = SettableMetadata(
      contentType: 'image/jpeg',
      cacheControl: 'public, max-age=31536000',
      customMetadata: {
        'invoiceNo': invoiceNo,
        'uploadedAt': DateTime.now().toIso8601String(),
      },
    );

    final uploadTask = await ref.putData(imageBytes, metadata).timeout(
      const Duration(seconds: 30),
      onTimeout: () => throw TimeoutException('Waktu upload bukti transfer habis. Silakan coba lagi.'),
    );
    final downloadUrl = await uploadTask.ref.getDownloadURL();
    return downloadUrl;
  }

  Future<void> deleteCustomerKtpImage(String customerId) async {
    try {
      final cleanId = customerId.trim().replaceAll(RegExp(r'[^\w\-]'), '_');
      final ref = _storage.ref().child('customers/ktp/$cleanId.jpg');
      await ref.delete();
    } catch (e) {
      debugPrint('KTP image delete notice: $e');
    }
  }

  // VBA GetPlatKode port
  String getPlatKode(String city) {
    final cityName = city.trim().toUpperCase();
    switch (cityName) {
      // ===== G =====
      case "PEKALONGAN":
      case "TEGAL":
      case "BREBES":
      case "BATANG":
      case "PEMALANG":
        return "G";

      // ===== H =====
      case "SEMARANG":
      case "DEMAK":
      case "GROBOGAN":
      case "SALATIGA":
      case "GUBUG":
      case "PURWODADI":
      case "KENDAL":
        return "H";

      // ===== AA =====
      case "WONOSOBO":
      case "MAGELANG":
      case "PURWOREJO":
      case "TEMANGGUNG":
      case "KEBUMEN":
        return "AA";

      // ===== R =====
      case "BANJARNEGARA":
      case "PURBALINGGA":
      case "BANYUMAS":
      case "CILACAP":
        return "R";

      // ===== K =====
      case "KUDUS":
      case "JEPARA":
      case "PATI":
      case "REMBANG":
      case "BLORA":
        return "K";

      // ===== AD =====
      case "SOLO":
      case "SURAKARTA":
      case "SRAGEN":
      case "KARANGANYAR":
      case "KLATEN":
      case "BOYOLALI":
      case "COLOMADU":
      case "BANJARSARI":
        return "AD";

      // ===== AB (DIY) =====
      case "YOGYAKARTA":
      case "SLEMAN":
      case "BANTUL":
      case "KULONPROGO":
      case "GUNUNGKIDUL":
      case "WATES":
        return "AB";

      default:
        return "X";
    }
  }

  // VBA GenerateCustomerIDByCity port
  Future<String> generateCustomerID(String city) async {
    final plat = getPlatKode(city);
    if (plat == "X") {
      throw Exception("Kota belum terdaftar dalam kode plat wilayah!");
    }

    final query = await _db.collection('customers').get();
    int maxNumber = 0;

    for (var doc in query.docs) {
      final id = doc.id;
      if (id.startsWith(plat)) {
        final numberPart = id.substring(plat.length);
        final numVal = int.tryParse(numberPart) ?? 0;
        if (numVal > maxNumber) {
          maxNumber = numVal;
        }
      }
    }

    final nextNumber = maxNumber + 1;
    final paddedNumber = nextNumber.toString().padLeft(3, '0');
    return "$plat$paddedNumber";
  }

  // ==========================================
  // TRANSACTIONS & ERP SYNC
  // ==========================================

  Stream<List<model_tr.Transaction>> streamTransactions() {
    return _db
        .collection('transactions')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => model_tr.Transaction.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  Future<String> peekNextInvoiceNo({String type = 'PO'}) async {
    try {
      if (type == 'SA') {
        final counterRef = _db.collection('counters').doc('sample_transactions');
        final snap = await counterRef.get();
        int current = 54;
        if (snap.exists) {
          current = snap.data()?['lastSaNo'] ?? 54;
        }
        return 'SA${current + 1}';
      } else if (type == 'LA') {
        final counterRef = _db.collection('counters').doc('lampiran_transactions');
        final snap = await counterRef.get();
        int current = 0;
        if (snap.exists) {
          current = snap.data()?['lastLaNo'] ?? 0;
        }
        return 'LA${current + 1}';
      } else {
        final counterRef = _db.collection('counters').doc('transactions');
        final snap = await counterRef.get();
        int current = 180;
        if (snap.exists) {
          current = snap.data()?['lastInvoiceNo'] ?? current;
        }
        return '${current + 1}';
      }
    } catch (e) {
      debugPrint("peekNextInvoiceNo fallback due to: $e");
      try {
        final snap = await _db.collection('transactions').orderBy('date', descending: true).limit(30).get();
        int maxNo = (type == 'SA' ? 54 : (type == 'LA' ? 0 : 180));
        for (var doc in snap.docs) {
          final id = doc.id;
          if (type == 'SA') {
            if (id.startsWith('SA')) {
              final numPart = int.tryParse(id.replaceAll('SA', '')) ?? 0;
              if (numPart > maxNo) maxNo = numPart;
            }
          } else if (type == 'LA') {
            if (id.startsWith('LA')) {
              final numPart = int.tryParse(id.replaceAll('LA', '')) ?? 0;
              if (numPart > maxNo) maxNo = numPart;
            }
          } else {
            final numPart = int.tryParse(id) ?? 0;
            if (numPart > maxNo) maxNo = numPart;
          }
        }
        final next = maxNo + 1;
        if (type == 'SA') return 'SA$next';
        if (type == 'LA') return 'LA$next';
        return '$next';
      } catch (_) {
        final nowTs = DateTime.now().millisecondsSinceEpoch % 10000;
        if (type == 'SA') return 'SA$nowTs';
        if (type == 'LA') return 'LA$nowTs';
        return '$nowTs';
      }
    }
  }

  // Save transaction with Auto-Increment Invoice Number (PO, SA, or LA) & ERP update inside a Firestore Transaction
  Future<model_tr.Transaction> createTransaction({
    required String customerId,
    required String customerName,
    required String aliasName,
    required DateTime deliveryDate,
    required String city,
    required String province,
    required String country,
    required List<model_tr.TransactionItem> items,
    required double grandTotal,
    required String note,
    required String createdBy,
    String invoiceType = 'PO', // 'PO', 'SA', or 'LA'
    String? customSaNo,
    String? customLaNo,
    String? customInvoiceNo,
    String? idempotencyKey,
    List<String> sourceInvoices = const [],
    String lampiranInvoiceNo = '',
    bool isLampiran = false,
    String status = 'PENDING',
  }) async {
    // Idempotency check: if this key was already used, return existing transaction
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      try {
        final idempotencyRef = _db.collection('idempotency_keys').doc(idempotencyKey);
        final idempotencySnap = await idempotencyRef.get();
        if (idempotencySnap.exists) {
          final existingInvoiceNo = idempotencySnap.data()?['invoiceNo']?.toString() ?? '';
          if (existingInvoiceNo.isNotEmpty) {
            final existingDoc = await _db.collection('transactions').doc(existingInvoiceNo).get();
            if (existingDoc.exists) {
              debugPrint('Idempotency hit: returning existing invoice #$existingInvoiceNo');
              return model_tr.Transaction.fromMap(existingDoc.data()!, existingDoc.id);
            }
          }
        }
      } catch (e) {
        debugPrint("Idempotency check bypass/error: $e");
      }
    }

    final now = DateTime.now();
    String docId = '';

    if (customInvoiceNo != null && customInvoiceNo.trim().isNotEmpty) {
      docId = customInvoiceNo.trim().replaceAll('#', '');
    } else if (invoiceType == 'SA') {
      if (customSaNo != null && customSaNo.trim().isNotEmpty) {
        String clean = customSaNo.trim().toUpperCase();
        if (!clean.startsWith('SA')) {
          clean = 'SA$clean';
        }
        docId = clean;
      } else {
        try {
          final saCounterRef = _db.collection('counters').doc('sample_transactions');
          int nextSa = await _db.runTransaction<int>((transaction) async {
            final snap = await transaction.get(saCounterRef);
            int current = 54;
            if (snap.exists) {
              current = snap.data()?['lastSaNo'] ?? 54;
            }
            final next = current + 1;
            transaction.set(saCounterRef, {'lastSaNo': next});
            return next;
          });
          docId = 'SA$nextSa';
        } catch (e) {
          debugPrint("SA counter transaction error: $e, using fallback");
          docId = await peekNextInvoiceNo(type: 'SA');
        }
      }
    } else if (invoiceType == 'LA') {
      if (customLaNo != null && customLaNo.trim().isNotEmpty) {
        String clean = customLaNo.trim().toUpperCase();
        if (!clean.startsWith('LA')) {
          clean = 'LA$clean';
        }
        docId = clean;
      } else {
        try {
          final laCounterRef = _db.collection('counters').doc('lampiran_transactions');
          int nextLa = await _db.runTransaction<int>((transaction) async {
            final snap = await transaction.get(laCounterRef);
            int current = 0;
            if (snap.exists) {
              current = snap.data()?['lastLaNo'] ?? 0;
            }
            final next = current + 1;
            transaction.set(laCounterRef, {'lastLaNo': next});
            return next;
          });
          docId = 'LA$nextLa';
        } catch (e) {
          debugPrint("LA counter transaction error: $e, using fallback");
          docId = await peekNextInvoiceNo(type: 'LA');
        }
      }
    } else {
      try {
        final counterRef = _db.collection('counters').doc('transactions');
        int nextNo = await _db.runTransaction<int>((transaction) async {
          final counterSnapshot = await transaction.get(counterRef);
          int currentNo = 180;
          if (counterSnapshot.exists) {
            currentNo = counterSnapshot.data()?['lastInvoiceNo'] ?? currentNo;
          }
          final next = currentNo + 1;
          transaction.set(counterRef, {'lastInvoiceNo': next});
          return next;
        });
        docId = nextNo.toString();
      } catch (e) {
        debugPrint("PO counter transaction error: $e, using fallback");
        docId = await peekNextInvoiceNo(type: 'PO');
      }
    }

    final bool isZeroNominal = (grandTotal <= 0);
    final String initialTransferStatus = isZeroNominal ? 'PAID' : 'UNPAID';
    final DateTime? initialTransferDate = isZeroNominal ? now : null;

    final bool isManualInvoice = (customInvoiceNo != null && customInvoiceNo.trim().isNotEmpty);
    final DateTime effectiveDate = isManualInvoice ? deliveryDate : now;

    final trDoc = model_tr.Transaction(
      invoiceNo: docId,
      customerId: customerId,
      customerName: customerName,
      aliasName: aliasName,
      date: effectiveDate,
      deliveryDate: (status == 'DIKIRIM') ? effectiveDate : null,
      city: city,
      province: province,
      country: country,
      items: items,
      grandTotal: grandTotal,
      note: note,
      status: status,
      statusTransfer: initialTransferStatus,
      transferDate: initialTransferDate,
      createdBy: createdBy,
      createdAt: effectiveDate,
      sourceInvoices: sourceInvoices,
      lampiranInvoiceNo: lampiranInvoiceNo,
      isLampiran: (invoiceType == 'LA') || isLampiran,
    );

    // Save transaction (in createTransaction, stock is never deducted)
    await _db.collection('transactions').doc(docId).set(trDoc.toMap());

    // Save idempotency key to prevent duplicate creation
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      try {
        await _db.collection('idempotency_keys').doc(idempotencyKey).set({
          'invoiceNo': docId,
          'createdAt': Timestamp.fromDate(now),
        });
      } catch (e) {
        debugPrint("Idempotency key save bypass/error: $e");
      }
    }

    // Auto-sync to receivables collection if UNPAID or DIKIRIM
    if (trDoc.statusTransfer == 'UNPAID' || status == 'DIKIRIM') {
      try {
        await syncReceivableFromTransaction(trDoc);
      } catch (e) {
        debugPrint("Auto-sync receivable on create bypass/error: $e");
      }
    }

    return trDoc;
  }

  // Create merged Lampiran (LA) transaction aggregating items from multiple source transactions
  Future<model_tr.Transaction> createMergedLampiranTransaction({
    required List<model_tr.Transaction> sourceTransactions,
    required String customerId,
    required String customerName,
    required String aliasName,
    required DateTime deliveryDate,
    required String city,
    required String province,
    required String country,
    required String note,
    required String createdBy,
    String? customLaNo,
  }) async {
    final Map<String, model_tr.TransactionItem> mergedMap = {};
    for (var src in sourceTransactions) {
      for (var item in src.items) {
        final key = item.productId.isNotEmpty ? item.productId.trim().toLowerCase() : item.productName.trim().toLowerCase();
        if (mergedMap.containsKey(key)) {
          final existing = mergedMap[key]!;
          final double combinedQty = existing.qty + item.qty;
          final double combinedSubtotal = existing.subtotal + item.subtotal;
          mergedMap[key] = model_tr.TransactionItem(
            productId: existing.productId.isNotEmpty ? existing.productId : item.productId,
            productName: existing.productName,
            price: existing.price > 0 ? existing.price : item.price,
            qty: combinedQty,
            discountPercent: existing.discountPercent,
            subtotal: combinedSubtotal,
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

    final mergedItems = mergedMap.values.toList();
    final double calculatedGrandTotal = mergedItems.fold(0.0, (sum, i) => sum + i.subtotal);

    final cleanSourceInvoices = sourceTransactions
        .map((t) => t.invoiceNo.toString().replaceAll('#', '').trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final String finalNote = note.trim().isNotEmpty
        ? note.trim()
        : 'Lampiran penggabungan dari Invoice: #${cleanSourceInvoices.join(', #')}';

    final createdLa = await createTransaction(
      customerId: customerId,
      customerName: customerName,
      aliasName: aliasName,
      deliveryDate: deliveryDate,
      city: city,
      province: province,
      country: country,
      items: mergedItems,
      grandTotal: calculatedGrandTotal,
      note: finalNote,
      createdBy: createdBy,
      invoiceType: 'LA',
      customLaNo: customLaNo,
      sourceInvoices: cleanSourceInvoices,
      isLampiran: true,
    );

    // Link all source transactions to this LA invoice in Firestore
    try {
      final batch = _db.batch();
      for (var srcId in cleanSourceInvoices) {
        batch.update(_db.collection('transactions').doc(srcId), {
          'lampiranInvoiceNo': createdLa.invoiceNo,
        });
      }
      await batch.commit();
    } catch (e) {
      debugPrint("Error linking source invoices to LA in createMergedLampiranTransaction: $e");
    }

    return createdLa;
  }

  // Add / Merge source transactions into an existing Lampiran (LA) transaction
  Future<model_tr.Transaction> addTransactionsToExistingLampiran({
    required String targetLaInvoiceNo,
    required List<model_tr.Transaction> newSourceTransactions,
    String? customNote,
  }) async {
    final cleanLaNo = targetLaInvoiceNo.replaceAll('#', '').trim().toUpperCase();
    final laDocRef = _db.collection('transactions').doc(cleanLaNo);
    final laSnap = await laDocRef.get();
    if (!laSnap.exists || laSnap.data() == null) {
      throw Exception("Invoice Lampiran #$cleanLaNo tidak ditemukan di database!");
    }

    final existingLa = model_tr.Transaction.fromMap(laSnap.data()!, laSnap.id);

    // 1. Get existing source invoice numbers
    final existingSourceIds = getResolvedSourceInvoices(existingLa);

    // 2. Collect all new source invoice numbers
    final newSourceIds = newSourceTransactions
        .map((t) => t.invoiceNo.toString().replaceAll('#', '').trim())
        .where((e) => e.isNotEmpty && !existingSourceIds.contains(e))
        .toList();

    if (newSourceIds.isEmpty) {
      return existingLa; // Nothing new to add
    }

    // 3. Combined source IDs
    final List<String> combinedSourceIds = [...existingSourceIds, ...newSourceIds];

    // 4. Fetch all existing source transactions if possible to do a clean full aggregation
    final List<model_tr.Transaction> allSourceTransactions = [];
    for (var srcId in existingSourceIds) {
      try {
        final srcSnap = await _db.collection('transactions').doc(srcId).get();
        if (srcSnap.exists && srcSnap.data() != null) {
          allSourceTransactions.add(model_tr.Transaction.fromMap(srcSnap.data()!, srcSnap.id));
        }
      } catch (e) {
        debugPrint("Error fetching existing source invoice $srcId: $e");
      }
    }

    final Map<String, model_tr.TransactionItem> mergedMap = {};

    if (allSourceTransactions.length == existingSourceIds.length) {
      // Clean full aggregation from all individual source transactions
      final allToAggregate = [...allSourceTransactions, ...newSourceTransactions];
      for (var src in allToAggregate) {
        for (var item in src.items) {
          final key = item.productId.isNotEmpty ? item.productId.trim().toLowerCase() : item.productName.trim().toLowerCase();
          if (mergedMap.containsKey(key)) {
            final existing = mergedMap[key]!;
            final double combinedQty = existing.qty + item.qty;
            final double combinedSubtotal = existing.subtotal + item.subtotal;
            mergedMap[key] = model_tr.TransactionItem(
              productId: existing.productId.isNotEmpty ? existing.productId : item.productId,
              productName: existing.productName,
              price: existing.price > 0 ? existing.price : item.price,
              qty: combinedQty,
              discountPercent: existing.discountPercent,
              subtotal: combinedSubtotal,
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
    } else {
      // Baseline with existing items from existingLa, then add newSourceTransactions items
      for (var item in existingLa.items) {
        final key = item.productId.isNotEmpty ? item.productId.trim().toLowerCase() : item.productName.trim().toLowerCase();
        mergedMap[key] = item;
      }
      for (var src in newSourceTransactions) {
        for (var item in src.items) {
          final key = item.productId.isNotEmpty ? item.productId.trim().toLowerCase() : item.productName.trim().toLowerCase();
          if (mergedMap.containsKey(key)) {
            final existing = mergedMap[key]!;
            final double combinedQty = existing.qty + item.qty;
            final double combinedSubtotal = existing.subtotal + item.subtotal;
            mergedMap[key] = model_tr.TransactionItem(
              productId: existing.productId.isNotEmpty ? existing.productId : item.productId,
              productName: existing.productName,
              price: existing.price > 0 ? existing.price : item.price,
              qty: combinedQty,
              discountPercent: existing.discountPercent,
              subtotal: combinedSubtotal,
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
    }

    final mergedItems = mergedMap.values.toList();
    final double calculatedGrandTotal = mergedItems.fold(0.0, (sum, i) => sum + i.subtotal);

    final String finalNote = (customNote != null && customNote.trim().isNotEmpty)
        ? customNote.trim()
        : 'Lampiran penggabungan dari Invoice: #${combinedSourceIds.join(', #')}';

    // 5. Update Firestore in a batch
    final batch = _db.batch();
    batch.update(laDocRef, {
      'sourceInvoices': combinedSourceIds,
      'items': mergedItems.map((e) => e.toMap()).toList(),
      'grandTotal': calculatedGrandTotal,
      'note': finalNote,
    });

    for (var srcId in newSourceIds) {
      batch.update(_db.collection('transactions').doc(srcId), {
        'lampiranInvoiceNo': cleanLaNo,
      });
    }

    await batch.commit();

    return model_tr.Transaction(
      invoiceNo: existingLa.invoiceNo,
      customerId: existingLa.customerId,
      customerName: existingLa.customerName,
      aliasName: existingLa.aliasName,
      date: existingLa.date,
      deliveryDate: existingLa.deliveryDate,
      city: existingLa.city,
      province: existingLa.province,
      country: existingLa.country,
      items: mergedItems,
      grandTotal: calculatedGrandTotal,
      note: finalNote,
      status: existingLa.status,
      statusTransfer: existingLa.statusTransfer,
      transferDate: existingLa.transferDate,
      erpSyncDate: existingLa.erpSyncDate,
      isLocked: existingLa.isLocked,
      hasReturn: existingLa.hasReturn,
      returnAmount: existingLa.returnAmount,
      createdBy: existingLa.createdBy,
      createdAt: existingLa.createdAt,
      sourceInvoices: combinedSourceIds,
      lampiranInvoiceNo: existingLa.lampiranInvoiceNo,
      isLampiran: true,
      transferReceiptUrl: existingLa.transferReceiptUrl,
    );
  }

  Future<void> updateTransactionTransferStatus(dynamic invoiceNo, String status, DateTime? transferDate) async {
    final invClean = invoiceNo.toString().replaceAll('#', '').trim();
    await _db.collection('transactions').doc(invClean).update({
      'statusTransfer': status,
      'transferDate': transferDate != null ? Timestamp.fromDate(transferDate) : null,
    });
    // Auto-sync to receivables collection
    try {
      final isLunas = (status == 'PAID');
      final snap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      if (snap.docs.isNotEmpty) {
        for (var doc in snap.docs) {
          await doc.reference.update({
            'isLunas': isLunas,
          });
        }
      } else if (!isLunas) {
        // If not in receivables yet and changed to UNPAID, fetch transaction and sync it!
        final trSnap = await _db.collection('transactions').doc(invClean).get();
        if (trSnap.exists) {
          final tr = model_tr.Transaction.fromMap(trSnap.data()!, trSnap.id);
          await syncReceivableFromTransaction(tr);
        }
      }
    } catch (e) {
      debugPrint("Error syncing status to receivables: $e");
    }
  }

  Future<void> toggleTransactionLock(dynamic invoiceNo, bool isLocked) async {
    final invClean = invoiceNo.toString().replaceAll('#', '').trim();
    await _db.collection('transactions').doc(invClean).update({
      'isLocked': isLocked,
    });
    // Auto-sync isLocked to receivables collection
    try {
      final snap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      for (var doc in snap.docs) {
        await doc.reference.update({
          'isLocked': isLocked,
        });
      }
    } catch (e) {
      debugPrint("Error syncing isLocked to receivables: $e");
    }
  }

  Future<void> updateTransactionDeliveryDate(dynamic invoiceNo, DateTime deliveryDate) async {
    final invClean = invoiceNo.toString().replaceAll('#', '').trim();
    await _db.collection('transactions').doc(invClean).update({
      'deliveryDate': Timestamp.fromDate(deliveryDate),
    });
    // Auto-sync tglKirim to receivables collection
    try {
      final snap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      for (var doc in snap.docs) {
        await doc.reference.update({
          'tglKirim': Timestamp.fromDate(deliveryDate),
        });
      }
    } catch (e) {
      debugPrint("Error syncing tglKirim to receivables: $e");
    }
  }

  // ==========================================
  // RECEIVABLES / KARTU PIUTANG SINKRONISASI
  // ==========================================

  Future<void> syncReceivableFromTransaction(model_tr.Transaction tr) async {
    try {
      final invClean = tr.invoiceNo.toString().replaceAll('#', '').trim();
      final bool isMoved = tr.status == 'DIPINDAH' ||
          tr.note.startsWith('DIPINDAH') ||
          tr.movedToInvoice.isNotEmpty ||
          tr.movedItems.isNotEmpty ||
          tr.grandTotal <= 0;
      if (isMoved) {
        await deleteReceivableByInvoiceNo(invClean);
        return;
      }
      final customerName = tr.aliasName.trim().isNotEmpty ? tr.aliasName.trim() : tr.customerName.trim();
      final effectiveNominal = (tr.grandTotal - tr.returnAmount).clamp(0.0, double.infinity);
      final isLunas = (tr.statusTransfer == 'PAID');

      final snap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      if (snap.docs.isNotEmpty) {
        for (var doc in snap.docs) {
          await doc.reference.update({
            'toko': customerName,
            'kota': tr.city,
            'tglKirim': tr.deliveryDate != null ? Timestamp.fromDate(tr.deliveryDate!) : null,
            'nominal': effectiveNominal,
            'isLunas': isLunas,
            'erpSyncDate': tr.erpSyncDate != null ? Timestamp.fromDate(tr.erpSyncDate!) : null,
            'isLocked': tr.isLocked,
            'returnAmount': tr.returnAmount,
          });
        }
      } else {
        await _db.collection('receivables').add({
          'toko': customerName,
          'kota': tr.city,
          'noInvoice': invClean,
          'tglKirim': tr.deliveryDate != null ? Timestamp.fromDate(tr.deliveryDate!) : null,
          'nominal': effectiveNominal,
          'keterangan': tr.note,
          'isLunas': isLunas,
          'createdAt': FieldValue.serverTimestamp(),
          'erpSyncDate': tr.erpSyncDate != null ? Timestamp.fromDate(tr.erpSyncDate!) : null,
          'isLocked': tr.isLocked,
          'returnAmount': tr.returnAmount,
        });
      }
    } catch (e) {
      debugPrint("Error syncReceivableFromTransaction: $e");
    }
  }

  Future<void> deleteReceivableByInvoiceNo(dynamic invoiceNo) async {
    try {
      final invClean = invoiceNo.toString().replaceAll('#', '').trim();
      final snap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      for (var doc in snap.docs) {
        await doc.reference.delete();
      }
    } catch (e) {
      debugPrint("Error deleteReceivableByInvoiceNo: $e");
    }
  }

  Future<void> updateReceivablePaymentStatus(String noInvoice, bool isLunas, DateTime? transferDate) async {
    try {
      final invClean = noInvoice.replaceAll('#', '').trim();
      // 1. Update receivables collection
      final snap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      for (var doc in snap.docs) {
        await doc.reference.update({
          'isLunas': isLunas,
        });
      }

      // 2. Update transactions collection
      final trStatus = isLunas ? 'PAID' : 'UNPAID';
      final trDoc = await _db.collection('transactions').doc(invClean).get();
      if (trDoc.exists) {
        await trDoc.reference.update({
          'statusTransfer': trStatus,
          'transferDate': isLunas ? Timestamp.fromDate(transferDate ?? DateTime.now()) : null,
        });
      } else {
        final trSnap = await _db.collection('transactions').where('invoiceNo', isEqualTo: invClean).limit(1).get();
        if (trSnap.docs.isNotEmpty) {
          await trSnap.docs.first.reference.update({
            'statusTransfer': trStatus,
            'transferDate': isLunas ? Timestamp.fromDate(transferDate ?? DateTime.now()) : null,
          });
        }
      }
    } catch (e) {
      debugPrint("Error updateReceivablePaymentStatus: $e");
    }
  }

  Future<void> syncReceivableErpStatus(dynamic invoiceNo, DateTime? erpSyncDate) async {
    try {
      final invClean = invoiceNo.toString().replaceAll('#', '').trim();
      final snap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      final trDoc = await _db.collection('transactions').doc(invClean).get();
      double? effNominal;
      if (trDoc.exists) {
        final tr = model_tr.Transaction.fromMap(trDoc.data()!, trDoc.id);
        effNominal = (tr.grandTotal - tr.returnAmount).clamp(0.0, double.infinity);
      }
      for (var doc in snap.docs) {
        final Map<String, dynamic> updateData = {
          'erpSyncDate': erpSyncDate != null ? Timestamp.fromDate(erpSyncDate) : null,
        };
        if (effNominal != null) {
          updateData['nominal'] = effNominal;
        }
        await doc.reference.update(updateData);
      }
    } catch (e) {
      debugPrint("Error syncReceivableErpStatus: $e");
    }
  }

  Stream<List<Receivable>> streamReceivables() {
    return _db
        .collection('receivables')
        .snapshots()
        .map((snapshot) {
      final list = snapshot.docs
          .map((doc) => Receivable.fromFirestore(doc))
          .toList();
      list.sort((a, b) {
        if (a.tglKirim == null && b.tglKirim == null) return 0;
        if (a.tglKirim == null) return 1;
        if (b.tglKirim == null) return -1;
        return a.tglKirim!.compareTo(b.tglKirim!);
      });
      return list;
    });
  }

  // Helper to apply items to ERP summary in a transaction
  void _addToErpSummary(
    Transaction transaction,
    DocumentReference<Map<String, dynamic>> erpRef,
    DocumentSnapshot<Map<String, dynamic>>? erpSnap,
    model_tr.Transaction tr,
    String monthYear,
  ) {
    Map<String, dynamic> erpData = (erpSnap != null && erpSnap.exists)
        ? Map<String, dynamic>.from(erpSnap.data()!)
        : {
            'monthYear': monthYear,
            'customerId': tr.customerId,
            'customerName': tr.aliasName,
            'products': {},
            'totalIncome': 0.0,
            'invoices': [],
          };

    double currentIncome = (erpData['totalIncome'] ?? 0.0).toDouble();
    erpData['totalIncome'] = currentIncome + tr.grandTotal;

    Map<String, dynamic> productsMap = Map<String, dynamic>.from(erpData['products'] ?? {});
    for (var item in tr.items) {
      Map<String, dynamic> prodRecord = productsMap[item.productId] != null
          ? Map<String, dynamic>.from(productsMap[item.productId])
          : {'pcs': 0.0, 'kg': 0.0};
      double currentPcs = (prodRecord['pcs'] ?? 0.0).toDouble();
      double currentKg = (prodRecord['kg'] ?? 0.0).toDouble();
      prodRecord['pcs'] = currentPcs + item.qty;
      prodRecord['kg'] = currentKg + item.weightKg;
      productsMap[item.productId] = prodRecord;
    }
    erpData['products'] = productsMap;

    // Track invoices list
    List<dynamic> invoices = List<dynamic>.from(erpData['invoices'] ?? []);
    // Remove existing entry for this invoice (if re-adding)
    invoices.removeWhere((inv) => inv['invoiceNo'] == tr.invoiceNo);
    // Add invoice with items breakdown
    invoices.add({
      'invoiceNo': tr.invoiceNo,
      'grandTotal': tr.grandTotal,
      'date': Timestamp.fromDate(tr.date),
      'items': tr.items.map((item) => {
        'productId': item.productId,
        'productName': item.productName,
        'qty': item.qty,
        'weightKg': item.weightKg,
        'subtotal': item.subtotal,
        'isBonus': item.isBonus,
      }).toList(),
    });
    erpData['invoices'] = invoices;

    transaction.set(erpRef, erpData);
  }

  // Helper to remove items from ERP summary in a transaction
  void _removeFromErpSummary(
    Transaction transaction,
    DocumentReference<Map<String, dynamic>> erpRef,
    DocumentSnapshot<Map<String, dynamic>> erpSnap,
    model_tr.Transaction tr,
  ) {
    if (!erpSnap.exists) return;
    Map<String, dynamic> erpData = Map<String, dynamic>.from(erpSnap.data()!);
    double income = (erpData['totalIncome'] ?? 0.0).toDouble();
    erpData['totalIncome'] = (income - tr.grandTotal).clamp(0.0, double.infinity);

    Map<String, dynamic> productsMap = Map<String, dynamic>.from(erpData['products'] ?? {});
    for (var item in tr.items) {
      if (productsMap.containsKey(item.productId)) {
        Map<String, dynamic> prodRecord = Map<String, dynamic>.from(productsMap[item.productId]);
        double currentPcs = (prodRecord['pcs'] ?? 0.0).toDouble();
        double currentKg = (prodRecord['kg'] ?? 0.0).toDouble();
        prodRecord['pcs'] = currentPcs - item.qty;
        prodRecord['kg'] = currentKg - item.weightKg;
        if (prodRecord['pcs'] <= 0 && prodRecord['kg'] <= 0) {
          productsMap.remove(item.productId);
        } else {
          productsMap[item.productId] = prodRecord;
        }
      }
    }
    erpData['products'] = productsMap;

    // Remove invoice from invoices list
    List<dynamic> invoices = List<dynamic>.from(erpData['invoices'] ?? []);
    invoices.removeWhere((inv) => inv['invoiceNo'] == tr.invoiceNo);
    erpData['invoices'] = invoices;

    transaction.set(erpRef, erpData);
  }

  Future<void> updateTransactionErpStatus(dynamic invoiceNo, DateTime? newErpSyncDate) async {
    final invClean = invoiceNo.toString().replaceAll('#', '').trim();
    final docRef = _db.collection('transactions').doc(invClean);

    List<String> childSourceIds = [];

    await _db.runTransaction((transaction) async {
      final snap = await transaction.get(docRef);
      if (!snap.exists) {
        throw Exception("Transaksi tidak ditemukan!");
      }
      final oldTr = model_tr.Transaction.fromMap(snap.data()!, snap.id);
      if (oldTr.status == 'DIPINDAH' || oldTr.items.isEmpty || oldTr.note.startsWith('DIPINDAH')) {
        throw Exception("Invoice berstatus DIPINDAH tidak dapat di-update ke ERP. Hanya Invoice Tujuan yang disinkronkan ke ERP.");
      }
      final oldSyncDate = oldTr.erpSyncDate;

      final String? oldMonthYear = oldSyncDate != null ? DateFormat('MM-yyyy').format(oldSyncDate) : null;
      final String? newMonthYear = newErpSyncDate != null ? DateFormat('MM-yyyy').format(newErpSyncDate) : null;

      DocumentReference<Map<String, dynamic>>? oldErpRef;
      DocumentSnapshot<Map<String, dynamic>>? oldErpSnap;
      if (oldSyncDate != null && oldMonthYear != null) {
        oldErpRef = _db.collection('erp_summary').doc("${oldMonthYear}_${oldTr.customerId}");
        oldErpSnap = await transaction.get(oldErpRef);
      }

      DocumentReference<Map<String, dynamic>>? newErpRef;
      DocumentSnapshot<Map<String, dynamic>>? newErpSnap;
      if (newErpSyncDate != null && newMonthYear != null) {
        newErpRef = _db.collection('erp_summary').doc("${newMonthYear}_${oldTr.customerId}");
        if (oldErpRef != null && oldErpRef.path == newErpRef.path) {
          newErpSnap = oldErpSnap;
        } else {
          newErpSnap = await transaction.get(newErpRef);
        }
      }

      if (oldErpRef != null && oldErpSnap != null && (newErpRef == null || oldErpRef.path != newErpRef.path)) {
        _removeFromErpSummary(transaction, oldErpRef, oldErpSnap, oldTr);
      }

      if (newErpRef != null && (oldErpRef == null || oldErpRef.path != newErpRef.path)) {
        _addToErpSummary(transaction, newErpRef, newErpSnap, oldTr, newMonthYear!);
      }

      final isLa = oldTr.isLampiran ||
          invClean.toUpperCase().startsWith('LA') ||
          getResolvedSourceInvoices(oldTr).isNotEmpty;
      if (isLa) {
        childSourceIds = getResolvedSourceInvoices(oldTr);
      }

      transaction.update(docRef, {
        'erpSyncDate': newErpSyncDate != null ? Timestamp.fromDate(newErpSyncDate) : null,
      });
    });

    // Auto-sync ERP status to receivables collection
    await syncReceivableErpStatus(invClean, newErpSyncDate);

    // If this is an LA invoice, also cascade erpSyncDate to all its child source invoices!
    if (childSourceIds.isNotEmpty) {
      final effectiveTs = newErpSyncDate != null ? Timestamp.fromDate(newErpSyncDate) : null;
      for (final srcId in childSourceIds) {
        try {
          await _db.collection('transactions').doc(srcId).update({
            'erpSyncDate': effectiveTs,
          });
          await syncReceivableErpStatus(srcId, newErpSyncDate);
        } catch (e) {
          debugPrint("Error cascading ERP status to child invoice $srcId: $e");
        }
      }
    }
  }

  Future<List<DocumentReference<Map<String, dynamic>>>> _resolveProductRefs(
    String productId,
    String productName,
  ) async {
    final resolver = await _KodeIndukResolver.create(_db);
    final kInduk = resolver.resolveKodeInduk(productId, productName);
    return resolver.getRefsForKodeInduk(kInduk);
  }

  /// Natural comparison for invoice numbers (e.g. SA65 < SA66, SA9 < SA10, 625 < 634)
  static int compareInvoiceNumbers(String a, String b) {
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

  // Resolves the list of child/source invoice numbers for an LA invoice.
  // Checks sourceInvoices field first; if empty, falls back to parsing invoice numbers from note.
  // Returns invoice numbers sorted naturally (e.g. SA65 before SA66).
  List<String> getResolvedSourceInvoices(model_tr.Transaction tr) {
    List<String> list = [];
    if (tr.sourceInvoices.isNotEmpty) {
      list = tr.sourceInvoices
          .map((e) => e.replaceAll('#', '').trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else {
      final isLa = tr.isLampiran ||
          tr.invoiceNo.toUpperCase().replaceAll('#', '').trim().startsWith('LA');
      if (isLa && tr.note.isNotEmpty) {
        final matches = RegExp(r'#([a-zA-Z0-9_-]+)').allMatches(tr.note);
        for (final m in matches) {
          final code = m.group(1)?.replaceAll('#', '').trim();
          if (code != null && code.isNotEmpty && !list.contains(code)) {
            list.add(code);
          }
        }
      }
    }
    list.sort(compareInvoiceNumbers);
    return list;
  }

  // Update delivery status (DIKIRIM / PARSIAL / PENDING) and deliveryDate with automatic stock deduction/restoration
  Future<void> updateTransactionDeliveryStatus(
    dynamic invoiceNo,
    String newStatus,
    DateTime? newDeliveryDate, {
    bool bypassStock = false,
    Map<int, double>? shipQtyPerItemIndex,
  }) async {
    final invClean = invoiceNo.toString().replaceAll('#', '').trim();
    final docRef = _db.collection('transactions').doc(invClean);

    // Read initial transaction doc to determine items and old status BEFORE transaction
    final initSnap = await docRef.get();
    if (!initSnap.exists) {
      throw Exception("Transaksi tidak ditemukan!");
    }
    final initTr = model_tr.Transaction.fromMap(initSnap.data()!, initSnap.id);
    final String oldStatus = initTr.status;

    final isLa = initTr.isLampiran ||
        invClean.toUpperCase().startsWith('LA') ||
        getResolvedSourceInvoices(initTr).isNotEmpty;

    // Build updated items & delivery batches for non-LA partial/full shipments
    List<model_tr.TransactionItem> nextItems = List<model_tr.TransactionItem>.from(initTr.items);
    List<model_tr.DeliveryBatch> nextBatches = List<model_tr.DeliveryBatch>.from(initTr.deliveryBatches);
    String effectiveStatus = newStatus;
    final DateTime shipDate = newDeliveryDate ?? DateTime.now();
    final Map<int, double> currentShipmentByIdx = {};

    if (!isLa && initTr.items.isNotEmpty) {
      if (newStatus == 'PENDING') {
        nextItems = initTr.items.map((it) => it.copyWith(deliveredQty: 0.0)).toList();
        nextBatches = [];
        effectiveStatus = 'PENDING';
      } else if (newStatus == 'DIKIRIM') {
        final List<model_tr.DeliveryBatchItem> batchItems = [];
        for (int i = 0; i < initTr.items.length; i++) {
          final item = initTr.items[i];
          final double maxShippable = item.remainingQty;
          final double shipNow = shipQtyPerItemIndex != null
              ? (shipQtyPerItemIndex[i] ?? 0.0).clamp(0.0, maxShippable)
              : maxShippable;

          if (shipNow > 0.001) {
            currentShipmentByIdx[i] = shipNow;
            final double nextDeliv = (item.deliveredQty + shipNow).clamp(0.0, item.qty);
            nextItems[i] = item.copyWith(deliveredQty: nextDeliv);
            final double shipSubtotal = item.qty > 0 ? (item.subtotal * (shipNow / item.qty)) : 0.0;
            batchItems.add(model_tr.DeliveryBatchItem(
              productId: item.productId,
              productName: item.productName,
              qty: shipNow,
              subtotal: shipSubtotal.roundToDouble(),
              isBonus: item.isBonus,
            ));
          }
        }

        if (batchItems.isNotEmpty) {
          nextBatches.add(model_tr.DeliveryBatch(
            batchNumber: nextBatches.length + 1,
            deliveryDate: shipDate,
            items: batchItems,
          ));
        }

        final bool allDone = nextItems.every((it) => it.isDeliveredDone);
        final bool anyDelivered = nextItems.any((it) => it.deliveredQty > 0.001);
        effectiveStatus = allDone ? 'DIKIRIM' : (anyDelivered ? 'PARSIAL' : 'PENDING');
      }
    }

    // DEVELOPER ADMINISTRATIVE BYPASS (DAB):
    // Pure delivery status & delivery date change WITHOUT mutating physical warehouse stock!
    if (bypassStock) {
      final effectiveTglKirim = (effectiveStatus == 'PENDING')
          ? null
          : Timestamp.fromDate(shipDate);

      final Map<String, dynamic> dabUpdate = {
        'status': effectiveStatus,
        'deliveryDate': effectiveTglKirim,
      };
      if (!isLa && initTr.items.isNotEmpty) {
        dabUpdate['items'] = nextItems.map((e) => e.toMap()).toList();
        dabUpdate['deliveryBatches'] = nextBatches.map((e) => e.toMap()).toList();
      }
      await docRef.update(dabUpdate);

      if (isLa) {
        final sourceIds = getResolvedSourceInvoices(initTr);
        for (var srcId in sourceIds) {
          await _db.collection('transactions').doc(srcId).update({
            'status': effectiveStatus,
            'deliveryDate': effectiveTglKirim,
          });
          final cRecSnap = await _db.collection('receivables').where('noInvoice', isEqualTo: srcId).get();
          for (var cDoc in cRecSnap.docs) {
            await cDoc.reference.update({'tglKirim': effectiveTglKirim});
          }
        }
      }

      // Sync receivables
      try {
        final recSnap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
        for (var doc in recSnap.docs) {
          await doc.reference.update({'tglKirim': effectiveTglKirim});
        }
      } catch (e) {
        debugPrint("Error syncing receivables in updateTransactionDeliveryStatus DAB: $e");
      }
      return;
    }

    if (isLa) {
      // =========================================================================
      // LAMPIRAN (LA) TRANSACTIONS:
      // Single-cut stock rule: Stock is NEVER deducted directly on the LA invoice.
      // Stock is deducted / restored on its child source (SA) invoices!
      // =========================================================================
      final sourceIds = getResolvedSourceInvoices(initTr);
      final List<model_tr.Transaction> childTransactions = [];
      for (var srcId in sourceIds) {
        final snap = await _db.collection('transactions').doc(srcId).get();
        if (snap.exists) {
          childTransactions.add(model_tr.Transaction.fromMap(snap.data()!, snap.id));
        }
      }

      // Sort child transactions naturally (e.g. SA65 before SA66)
      childTransactions.sort((a, b) => compareInvoiceNumbers(a.invoiceNo, b.invoiceNo));

      if (newStatus == 'DIKIRIM') {
        // Find children that are NOT yet DIKIRIM (PENDING)
        final pendingChildren = childTransactions.where((c) => c.status != 'DIKIRIM').toList();

        if (pendingChildren.isNotEmpty) {
          final resolver = await _KodeIndukResolver.create(_db);

          // Aggregate delta per kodeInduk for pending children only
          final Map<String, double> deltaPerKodeInduk = {};
          for (var child in pendingChildren) {
            for (var item in child.items) {
              final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
              deltaPerKodeInduk[kInduk] = (deltaPerKodeInduk[kInduk] ?? 0.0) - item.qty;
            }
          }

          // PRE-CHECK PHYSICAL STOCK SUFFICIENCY
          final List<String> insufficientStockProducts = [];
          for (var entry in deltaPerKodeInduk.entries) {
            final kInduk = entry.key;
            final delta = entry.value;
            if (delta < 0) {
              final requiredQty = delta.abs();
              final refs = resolver.getRefsForKodeInduk(kInduk);
              for (var ref in refs) {
                final pSnap = await ref.get();
                if (pSnap.exists) {
                  final currentStock = (pSnap.data()?['stock'] ?? 0.0).toDouble();
                  if (currentStock < requiredQty) {
                    final pName = pSnap.data()?['name'] ?? kInduk;
                    insufficientStockProducts.add("• $pName (Stok Ada: ${currentStock.toInt()} pcs, Dibutuhkan: ${requiredQty.toInt()} pcs)");
                  }
                }
              }
            }
          }

          if (insufficientStockProducts.isNotEmpty) {
            throw Exception("STOK_TIDAK_CUKUP:\n${insufficientStockProducts.join('\n')}");
          }

          final effectiveDeliveryDate = newDeliveryDate != null
              ? Timestamp.fromDate(newDeliveryDate)
              : Timestamp.fromDate(DateTime.now());

          await _db.runTransaction((transaction) async {
            final Map<String, DocumentSnapshot> pSnapshots = {};
            for (var entry in deltaPerKodeInduk.entries) {
              final kInduk = entry.key;
              final refs = resolver.getRefsForKodeInduk(kInduk);
              for (var ref in refs) {
                final pSnap = await transaction.get(ref);
                if (pSnap.exists) pSnapshots[ref.path] = pSnap;
              }
            }

            for (var entry in deltaPerKodeInduk.entries) {
              final kInduk = entry.key;
              final delta = entry.value;
              final refs = resolver.getRefsForKodeInduk(kInduk);
              for (var ref in refs) {
                final pSnap = pSnapshots[ref.path];
                if (pSnap != null && pSnap.exists) {
                  final data = pSnap.data() as Map<String, dynamic>?;
                  final currentStock = (data?['stock'] ?? 0.0).toDouble();
                  transaction.update(ref, {'stock': currentStock + delta});
                }
              }
            }

            // Update all pending children to DIKIRIM and link lampiranInvoiceNo
            for (var child in pendingChildren) {
              transaction.update(_db.collection('transactions').doc(child.invoiceNo), {
                'status': 'DIKIRIM',
                'deliveryDate': effectiveDeliveryDate,
                'lampiranInvoiceNo': invClean,
              });
            }

            // Update parent LA document to DIKIRIM
            transaction.update(docRef, {
              'status': 'DIKIRIM',
              'deliveryDate': effectiveDeliveryDate,
            });
          });

          // Log stock mutations for pending children with sequential running stock tracking
          final List<StockMutation> mutations = [];
          final Map<String, double> runningStockPerKodeInduk = {};
          final Map<String, String> productNamePerKodeInduk = {};

          for (var entry in deltaPerKodeInduk.entries) {
            final kInduk = entry.key;
            final totalDelta = entry.value; // Negative for DIKIRIM (e.g. -12.0)
            final refs = resolver.getRefsForKodeInduk(kInduk);
            double currentDbStock = 0;
            String pName = kInduk;
            if (refs.isNotEmpty) {
              final pSnap = await refs.first.get();
              if (pSnap.exists) {
                final data = pSnap.data() as Map<String, dynamic>?;
                currentDbStock = (data?['stock'] ?? 0.0).toDouble();
                pName = data?['name'] ?? kInduk;
              }
            }
            // Since the transaction already deducted totalDelta (currentDbStock = initialStock + totalDelta),
            // the initial stock before this batch was: currentDbStock - totalDelta
            runningStockPerKodeInduk[kInduk] = currentDbStock - totalDelta;
            productNamePerKodeInduk[kInduk] = pName;
          }

          final baseTime = DateTime.now();
          int mutationIdx = 0;

          for (var child in pendingChildren) {
            for (var item in child.items) {
              final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
              final pName = productNamePerKodeInduk[kInduk] ?? item.productName;
              final currentStock = runningStockPerKodeInduk[kInduk] ?? 0.0;
              final stockBefore = currentStock;
              final stockAfter = stockBefore - item.qty;
              runningStockPerKodeInduk[kInduk] = stockAfter;

              mutations.add(StockMutation(
                id: '',
                kodeInduk: kInduk,
                productName: pName,
                type: 'KELUAR',
                qty: -item.qty,
                stockBefore: stockBefore,
                stockAfter: stockAfter,
                reference: 'Invoice #${child.invoiceNo} (via Lampiran #$invClean)',
                customerName: child.customerName,
                timestamp: baseTime.add(Duration(milliseconds: mutationIdx * 50)),
              ));
              mutationIdx++;
            }
          }

          if (mutations.isNotEmpty) {
            await _logStockMutations(mutations);
          }
        } else {
          // All children already DIKIRIM, just mark LA as DIKIRIM without mutating stock
          await docRef.update({
            'status': 'DIKIRIM',
            'deliveryDate': newDeliveryDate != null
                ? Timestamp.fromDate(newDeliveryDate)
                : Timestamp.fromDate(DateTime.now()),
          });
        }
      } else {
        // newStatus == 'PENDING'
        // Restore stock for children that are currently DIKIRIM
        final deliveredChildren = childTransactions.where((c) => c.status == 'DIKIRIM').toList();

        if (deliveredChildren.isNotEmpty) {
          final resolver = await _KodeIndukResolver.create(_db);
          final Map<String, double> deltaPerKodeInduk = {};
          for (var child in deliveredChildren) {
            for (var item in child.items) {
              final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
              deltaPerKodeInduk[kInduk] = (deltaPerKodeInduk[kInduk] ?? 0.0) + item.qty;
            }
          }

          await _db.runTransaction((transaction) async {
            final Map<String, DocumentSnapshot> pSnapshots = {};
            for (var entry in deltaPerKodeInduk.entries) {
              final kInduk = entry.key;
              final refs = resolver.getRefsForKodeInduk(kInduk);
              for (var ref in refs) {
                final pSnap = await transaction.get(ref);
                if (pSnap.exists) pSnapshots[ref.path] = pSnap;
              }
            }

            for (var entry in deltaPerKodeInduk.entries) {
              final kInduk = entry.key;
              final delta = entry.value;
              final refs = resolver.getRefsForKodeInduk(kInduk);
              for (var ref in refs) {
                final pSnap = pSnapshots[ref.path];
                if (pSnap != null && pSnap.exists) {
                  final data = pSnap.data() as Map<String, dynamic>?;
                  final currentStock = (data?['stock'] ?? 0.0).toDouble();
                  transaction.update(ref, {'stock': currentStock + delta});
                }
              }
            }

            // Update child documents to PENDING
            for (var child in deliveredChildren) {
              transaction.update(_db.collection('transactions').doc(child.invoiceNo), {
                'status': 'PENDING',
                'deliveryDate': null,
              });
            }

            // Update LA document to PENDING
            transaction.update(docRef, {
              'status': 'PENDING',
              'deliveryDate': null,
            });
          });

          // Log stock mutations (RETUR_STATUS) with sequential running stock tracking
          final List<StockMutation> mutations = [];
          final Map<String, double> runningStockPerKodeInduk = {};
          final Map<String, String> productNamePerKodeInduk = {};

          for (var entry in deltaPerKodeInduk.entries) {
            final kInduk = entry.key;
            final totalDelta = entry.value; // Positive for RETUR_STATUS (e.g. +12.0)
            final refs = resolver.getRefsForKodeInduk(kInduk);
            double currentDbStock = 0;
            String pName = kInduk;
            if (refs.isNotEmpty) {
              final pSnap = await refs.first.get();
              if (pSnap.exists) {
                final data = pSnap.data() as Map<String, dynamic>?;
                currentDbStock = (data?['stock'] ?? 0.0).toDouble();
                pName = data?['name'] ?? kInduk;
              }
            }
            // Since the transaction already added totalDelta (currentDbStock = initialStock + totalDelta),
            // the initial stock before this batch was: currentDbStock - totalDelta
            runningStockPerKodeInduk[kInduk] = currentDbStock - totalDelta;
            productNamePerKodeInduk[kInduk] = pName;
          }

          final baseTime = DateTime.now();
          int mutationIdx = 0;

          for (var child in deliveredChildren) {
            for (var item in child.items) {
              final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
              final pName = productNamePerKodeInduk[kInduk] ?? item.productName;
              final currentStock = runningStockPerKodeInduk[kInduk] ?? 0.0;
              final stockBefore = currentStock;
              final stockAfter = stockBefore + item.qty;
              runningStockPerKodeInduk[kInduk] = stockAfter;

              mutations.add(StockMutation(
                id: '',
                kodeInduk: kInduk,
                productName: pName,
                type: 'RETUR_STATUS',
                qty: item.qty,
                stockBefore: stockBefore,
                stockAfter: stockAfter,
                reference: 'Retur Status #${child.invoiceNo} (via Lampiran #$invClean)',
                customerName: child.customerName,
                timestamp: baseTime.add(Duration(milliseconds: mutationIdx * 50)),
              ));
              mutationIdx++;
            }
          }

          if (mutations.isNotEmpty) {
            await _logStockMutations(mutations);
          }
        } else {
          // No children are DIKIRIM, just set LA to PENDING
          await docRef.update({
            'status': 'PENDING',
            'deliveryDate': null,
          });
        }
      }

      // Sync receivables for LA and all children
      try {
        final allInvNos = [invClean, ...sourceIds];
        final effectiveTglKirim = (newStatus == 'PENDING')
            ? null
            : (newDeliveryDate != null ? Timestamp.fromDate(newDeliveryDate) : Timestamp.fromDate(DateTime.now()));
        for (var no in allInvNos) {
          final recSnap = await _db.collection('receivables').where('noInvoice', isEqualTo: no).get();
          for (var doc in recSnap.docs) {
            await doc.reference.update({'tglKirim': effectiveTglKirim});
          }
        }
      } catch (e) {
        debugPrint("Error syncing receivables in updateTransactionDeliveryStatus LA: $e");
      }

      return;
    }

    bool stockShouldDecrease = (newStatus == 'DIKIRIM' && currentShipmentByIdx.isNotEmpty);
    bool stockShouldIncrease = (newStatus == 'PENDING' && (oldStatus == 'DIKIRIM' || oldStatus == 'PARSIAL'));

    final resolver = await _KodeIndukResolver.create(_db);

    // Aggregate delta per kodeInduk (only by shipped delta or deliveredQty restored)
    final Map<String, double> deltaPerKodeInduk = {};
    if (stockShouldDecrease) {
      for (final entry in currentShipmentByIdx.entries) {
        final item = initTr.items[entry.key];
        final double shipQty = entry.value;
        if (shipQty <= 0) continue;
        final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
        deltaPerKodeInduk[kInduk] = (deltaPerKodeInduk[kInduk] ?? 0.0) - shipQty;
      }
    } else if (stockShouldIncrease) {
      for (var item in initTr.items) {
        final double restoreQty = item.deliveredQty > 0 ? item.deliveredQty : (oldStatus == 'DIKIRIM' ? item.qty : 0.0);
        if (restoreQty <= 0) continue;
        final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
        deltaPerKodeInduk[kInduk] = (deltaPerKodeInduk[kInduk] ?? 0.0) + restoreQty;
      }
    }

    // PRE-CHECK PHYSICAL STOCK SUFFICIENCY BEFORE TRANSACTION
    if (stockShouldDecrease) {
      final List<String> insufficientStockProducts = [];

      for (var entry in deltaPerKodeInduk.entries) {
        final kInduk = entry.key;
        final delta = entry.value;
        if (delta < 0) {
          final requiredQty = delta.abs();
          final refs = resolver.getRefsForKodeInduk(kInduk);
          for (var ref in refs) {
            final pSnap = await ref.get();
            if (pSnap.exists) {
              final currentStock = (pSnap.data()?['stock'] ?? 0.0).toDouble();
              if (currentStock < requiredQty) {
                final pName = pSnap.data()?['name'] ?? kInduk;
                insufficientStockProducts.add("• $pName (Stok Ada: ${currentStock.toInt()} pcs, Dibutuhkan: ${requiredQty.toInt()} pcs)");
              }
            }
          }
        }
      }

      if (insufficientStockProducts.isNotEmpty) {
        throw Exception("STOK_TIDAK_CUKUP:\n${insufficientStockProducts.join('\n')}");
      }
    }

    await _db.runTransaction((transaction) async {
      final snap = await transaction.get(docRef);
      if (!snap.exists) {
        throw Exception("Transaksi tidak ditemukan!");
      }

      final Map<String, DocumentSnapshot> pSnapshots = {};
      for (var entry in deltaPerKodeInduk.entries) {
        final kInduk = entry.key;
        final refs = resolver.getRefsForKodeInduk(kInduk);
        for (var ref in refs) {
          final pSnap = await transaction.get(ref);
          if (pSnap.exists) pSnapshots[ref.path] = pSnap;
        }
      }

      for (var entry in deltaPerKodeInduk.entries) {
        final kInduk = entry.key;
        final delta = entry.value;
        final refs = resolver.getRefsForKodeInduk(kInduk);
        for (var ref in refs) {
          final pSnap = pSnapshots[ref.path];
          if (pSnap != null && pSnap.exists) {
            final data = pSnap.data() as Map<String, dynamic>?;
            final currentStock = (data?['stock'] ?? 0.0).toDouble();
            transaction.update(ref, {'stock': currentStock + delta});
          }
        }
      }

      transaction.update(docRef, {
        'status': effectiveStatus,
        'deliveryDate': effectiveStatus == 'PENDING' ? null : Timestamp.fromDate(shipDate),
        'items': nextItems.map((e) => e.toMap()).toList(),
        'deliveryBatches': nextBatches.map((e) => e.toMap()).toList(),
      });
    });

    // Log stock mutations AFTER transaction succeeds
    if (deltaPerKodeInduk.isNotEmpty) {
      final String mutationType = stockShouldDecrease ? 'KELUAR' : 'RETUR_STATUS';
      final List<StockMutation> mutations = [];

      for (var entry in deltaPerKodeInduk.entries) {
        final kInduk = entry.key;
        final delta = entry.value;
        final refs = resolver.getRefsForKodeInduk(kInduk);
        String pName = kInduk;
        if (refs.isNotEmpty) {
          final pSnap = await refs.first.get();
          if (pSnap.exists) {
            pName = (pSnap.data() as Map<String, dynamic>?)?['name'] ?? kInduk;
          }
        }
        double currentStockAfter = 0;
        if (refs.isNotEmpty) {
          final pSnap = await refs.first.get();
          if (pSnap.exists) {
            currentStockAfter = ((pSnap.data() as Map<String, dynamic>?)?['stock'] ?? 0.0).toDouble();
          }
        }
        final stockBefore = currentStockAfter - delta;

        mutations.add(StockMutation(
          id: '',
          kodeInduk: kInduk,
          productName: pName,
          type: mutationType,
          qty: delta,
          stockBefore: stockBefore,
          stockAfter: currentStockAfter,
          reference: 'Invoice #${invClean}',
          customerName: initTr.customerName,
          timestamp: DateTime.now(),
        ));
      }

      await _logStockMutations(mutations);
    }

    // Auto-sync tglKirim to receivables collection
    try {
      final recSnap = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      final effectiveTglKirim = (effectiveStatus == 'PENDING')
          ? null
          : Timestamp.fromDate(shipDate);
      for (var doc in recSnap.docs) {
        await doc.reference.update({
          'tglKirim': effectiveTglKirim,
        });
      }
    } catch (e) {
      debugPrint("Error syncing tglKirim to receivables in updateTransactionDeliveryStatus: $e");
    }

    // CHECK IF THIS CHILD INVOICE BELONGS TO A PARENT LA INVOICE
    try {
      String parentLaNo = initTr.lampiranInvoiceNo.trim();
      if (parentLaNo.isEmpty) {
        final laSnap = await _db.collection('transactions').where('isLampiran', isEqualTo: true).get();
        for (var laDoc in laSnap.docs) {
          final laTr = model_tr.Transaction.fromMap(laDoc.data(), laDoc.id);
          final sources = getResolvedSourceInvoices(laTr);
          if (sources.contains(invClean)) {
            parentLaNo = laTr.invoiceNo;
            docRef.update({'lampiranInvoiceNo': parentLaNo}).catchError((_) {});
            break;
          }
        }
      }

      if (parentLaNo.isNotEmpty) {
        final parentSnap = await _db.collection('transactions').doc(parentLaNo).get();
        if (parentSnap.exists) {
          final parentTr = model_tr.Transaction.fromMap(parentSnap.data()!, parentSnap.id);
          final siblingIds = getResolvedSourceInvoices(parentTr);
          bool allDelivered = true;
          for (var sibId in siblingIds) {
            if (sibId == invClean) {
              if (effectiveStatus != 'DIKIRIM') allDelivered = false;
            } else {
              final sibSnap = await _db.collection('transactions').doc(sibId).get();
              if (sibSnap.exists) {
                final sibStatus = sibSnap.data()?['status'] ?? 'PENDING';
                if (sibStatus != 'DIKIRIM') {
                  allDelivered = false;
                }
              }
            }
          }

          if (allDelivered && parentTr.status != 'DIKIRIM') {
            final effectiveDate = newDeliveryDate != null ? Timestamp.fromDate(newDeliveryDate) : Timestamp.fromDate(DateTime.now());
            await _db.collection('transactions').doc(parentLaNo).update({
              'status': 'DIKIRIM',
              'deliveryDate': effectiveDate,
            });
            final pRec = await _db.collection('receivables').where('noInvoice', isEqualTo: parentLaNo).get();
            for (var d in pRec.docs) {
              await d.reference.update({'tglKirim': effectiveDate});
            }
          } else if (!allDelivered && parentTr.status == 'DIKIRIM') {
            await _db.collection('transactions').doc(parentLaNo).update({
              'status': 'PENDING',
              'deliveryDate': null,
            });
            final pRec = await _db.collection('receivables').where('noInvoice', isEqualTo: parentLaNo).get();
            for (var d in pRec.docs) {
              await d.reference.update({'tglKirim': null});
            }
          }
        }
      }
    } catch (e) {
      debugPrint("Error syncing parent LA status from child invoice: $e");
    }
  }

  // Get ERP summaries for a specific month - reads directly from transactions for 100% accuracy (0 Reads when cached)
  Future<List<Map<String, dynamic>>> getErpSummaries(String monthYear, {List<model_tr.Transaction>? cachedTransactions}) async {
    final Map<String, Map<String, dynamic>> customerErpMap = {};

    List<Map<String, dynamic>> rawTrDataList = [];

    if (cachedTransactions != null && cachedTransactions.isNotEmpty) {
      for (var tr in cachedTransactions) {
        if (tr.erpSyncDate == null) continue;
        final trMonthYear = DateFormat('MM-yyyy').format(tr.erpSyncDate!);
        if (trMonthYear != monthYear) continue;

        rawTrDataList.add({
          'id': tr.invoiceNo,
          'customerId': tr.customerId,
          'customerName': tr.customerName,
          'aliasName': tr.aliasName,
          'erpSyncDate': Timestamp.fromDate(tr.erpSyncDate!),
          'date': Timestamp.fromDate(tr.date),
          'grandTotal': tr.grandTotal,
          'isLampiran': tr.isLampiran,
          'lampiranInvoiceNo': tr.lampiranInvoiceNo,
          'sourceInvoices': tr.sourceInvoices,
          'note': tr.note,
          'items': tr.items.map((i) => {
            'productId': i.productId,
            'productName': i.productName,
            'qty': i.qty,
            'weightKg': i.weightKg,
            'subtotal': i.subtotal,
            'isBonus': i.isBonus,
          }).toList(),
        });
      }
    } else {
      try {
        final trSnap = await _db.collection('transactions').get(const GetOptions(source: Source.cache));
        if (trSnap.docs.isNotEmpty) {
          for (var doc in trSnap.docs) {
            final data = doc.data();
            final Timestamp? erpTs = data['erpSyncDate'] as Timestamp?;
            if (erpTs == null) continue;
            final erpDate = erpTs.toDate();
            final trMonthYear = DateFormat('MM-yyyy').format(erpDate);
            if (trMonthYear != monthYear) continue;
            data['id'] = doc.id;
            rawTrDataList.add(data);
          }
        }
      } catch (_) {}

      if (rawTrDataList.isEmpty) {
        final trSnap = await _db.collection('transactions').get();
        for (var doc in trSnap.docs) {
          final data = doc.data();
          final Timestamp? erpTs = data['erpSyncDate'] as Timestamp?;
          if (erpTs == null) continue;
          final erpDate = erpTs.toDate();
          final trMonthYear = DateFormat('MM-yyyy').format(erpDate);
          if (trMonthYear != monthYear) continue;
          data['id'] = doc.id;
          rawTrDataList.add(data);
        }
      }
    }

    // Identify all synced LA invoices in this period and collect their child IDs
    final Set<String> syncedLaNos = {};
    final Set<String> childIdsCoveredByLa = {};

    for (var trData in rawTrDataList) {
      final invId = (trData['id'] ?? trData['invoiceNo'] ?? '').toString().replaceAll('#', '').trim().toUpperCase();
      final isLa = trData['isLampiran'] == true || invId.startsWith('LA');
      if (isLa) {
        syncedLaNos.add(invId);
        final sources = trData['sourceInvoices'];
        if (sources is List) {
          for (var s in sources) {
            final sClean = s.toString().replaceAll('#', '').trim().toUpperCase();
            if (sClean.isNotEmpty) {
              childIdsCoveredByLa.add(sClean);
            }
          }
        }
        final note = (trData['note'] ?? '').toString();
        if (note.isNotEmpty) {
          final matches = RegExp(r'#([a-zA-Z0-9_-]+)').allMatches(note);
          for (final m in matches) {
            final code = m.group(1)?.replaceAll('#', '').trim().toUpperCase();
            if (code != null && code.isNotEmpty) {
              childIdsCoveredByLa.add(code);
            }
          }
        }
      }
    }

    for (var trData in rawTrDataList) {
      final invId = (trData['id'] ?? trData['invoiceNo'] ?? '').toString().replaceAll('#', '').trim().toUpperCase();
      final linkedLa = (trData['lampiranInvoiceNo'] ?? '').toString().replaceAll('#', '').trim().toUpperCase();

      // If this is a child invoice whose parent LA is already synced in ERP for this period,
      // skip it to avoid double-counting items/weight/sample in Stok Matrix & Detail Invoice ERP!
      if (childIdsCoveredByLa.contains(invId) || (linkedLa.isNotEmpty && syncedLaNos.contains(linkedLa))) {
        continue;
      }

      final Timestamp erpTs = trData['erpSyncDate'] as Timestamp;
      final erpDate = erpTs.toDate();

      final customerId = (trData['customerId'] ?? '').toString();
      final customerName = (trData['aliasName'] ?? trData['customerName'] ?? '').toString();
      final invoiceNo = trData['id'] ?? (trData['invoiceNo'] ?? 0);
      final trDate = (trData['date'] as Timestamp?)?.toDate() ?? erpDate;

      final items = (trData['items'] as List<dynamic>?) ?? [];

      if (!customerErpMap.containsKey(customerId)) {
        customerErpMap[customerId] = {
          'monthYear': monthYear,
          'customerId': customerId,
          'customerName': customerName,
          'totalIncome': 0.0,
          'products': <String, Map<String, double>>{},
          'invoices': <Map<String, dynamic>>[],
        };
      }

      final cRecord = customerErpMap[customerId]!;
      final productsMap = cRecord['products'] as Map<String, Map<String, double>>;
      final invoicesList = cRecord['invoices'] as List<Map<String, dynamic>>;

      double calculatedGrandTotal = 0.0;
      final List<Map<String, dynamic>> formattedItems = [];
      for (var item in items) {
        final itemMap = Map<String, dynamic>.from(item as Map);
        final productId = (itemMap['productId'] ?? '').toString();
        final productName = (itemMap['productName'] ?? '').toString();
        final qty = (itemMap['qty'] ?? 0.0).toDouble();
        final weightKg = (itemMap['weightKg'] ?? 0.0).toDouble();
        final subtotal = ((itemMap['subtotal'] ?? 0.0) as num).toDouble().roundToDouble();
        final isBonus = itemMap['isBonus'] == true;

        if (!productsMap.containsKey(productId)) {
          productsMap[productId] = {'pcs': 0.0, 'kg': 0.0};
        }
        productsMap[productId]!['pcs'] = productsMap[productId]!['pcs']! + qty;
        productsMap[productId]!['kg'] = productsMap[productId]!['kg']! + weightKg;

        if (!isBonus) {
          calculatedGrandTotal += subtotal;
        }

        formattedItems.add({
          'productId': productId,
          'productName': productName,
          'qty': qty,
          'weightKg': weightKg,
          'subtotal': subtotal,
          'isBonus': isBonus,
        });
      }

      cRecord['totalIncome'] = (cRecord['totalIncome'] as double) + calculatedGrandTotal;

      invoicesList.add({
        'invoiceNo': invoiceNo,
        'grandTotal': calculatedGrandTotal,
        'date': Timestamp.fromDate(trDate),
        'erpSyncDate': Timestamp.fromDate(erpDate),
        'isLampiran': trData['isLampiran'] == true || invoiceNo.toString().toUpperCase().replaceAll('#', '').trim().startsWith('LA'),
        'sourceInvoices': trData['sourceInvoices'] ?? [],
        'note': trData['note'] ?? '',
        'items': formattedItems,
      });
    }

    try {
      final erpSnap = await _db.collection('erp_summary').where('monthYear', isEqualTo: monthYear).get();
      for (var doc in erpSnap.docs) {
        final data = doc.data();
        final cId = (data['customerId'] ?? '').toString();
        if (cId.isNotEmpty && !customerErpMap.containsKey(cId)) {
          customerErpMap[cId] = data;
        }
      }
    } catch (e) {
      debugPrint("Error fetching erp_summary: $e");
    }

    return customerErpMap.values.toList();
  }

  // Import transaction (with specific invoice number, e.g. "625", "SA1", "SA34")
  Future<void> importTransaction({
    required dynamic invoiceNo,
    required String customerId,
    required String customerName,
    required String aliasName,
    DateTime? date,
    required DateTime deliveryDate,
    required String city,
    required String province,
    required String country,
    required List<Map<String, dynamic>> items,
    required double grandTotal,
    required String note,
    required String createdBy,
    String status = 'PENDING',
    String statusTransfer = 'UNPAID',
    DateTime? transferDate,
    DateTime? erpSyncDate,
  }) async {
    final now = DateTime.now();
    final listItems = items.map((e) => model_tr.TransactionItem.fromMap(e)).toList();
    final String docId = invoiceNo.toString();

    final trDoc = model_tr.Transaction(
      invoiceNo: docId,
      customerId: customerId,
      customerName: customerName,
      aliasName: aliasName,
      date: date ?? now,
      deliveryDate: deliveryDate,
      city: city,
      province: province,
      country: country,
      items: listItems,
      grandTotal: grandTotal,
      note: note,
      status: status,
      statusTransfer: statusTransfer,
      transferDate: transferDate,
      erpSyncDate: erpSyncDate,
      createdBy: createdBy,
      createdAt: now,
    );

    // Update lastInvoiceNo counter if imported numeric invoice number is larger
    final int? numericInv = int.tryParse(docId);
    if (numericInv != null) {
      final counterRef = _db.collection('counters').doc('transactions');
      await _db.runTransaction((transaction) async {
        final counterSnapshot = await transaction.get(counterRef);
        int currentNo = 180;
        if (counterSnapshot.exists) {
          currentNo = counterSnapshot.data()?['lastInvoiceNo'] ?? currentNo;
        }
        if (numericInv > currentNo) {
          transaction.set(counterRef, {'lastInvoiceNo': numericInv});
        }
      });
    }

    // Save transaction doc
    await _db.collection('transactions').doc(docId).set(trDoc.toMap());

    // If imported transaction has erpSyncDate set, sync to erp_summary collection
    if (erpSyncDate != null) {
      final String monthYear = DateFormat('MM-yyyy').format(erpSyncDate);
      final erpRef = _db.collection('erp_summary').doc("${monthYear}_${trDoc.customerId}");
      await _db.runTransaction((transaction) async {
        final erpSnap = await transaction.get(erpRef);
        _addToErpSummary(transaction, erpRef, erpSnap, trDoc, monthYear);
      });
    }
  }

  // Move items between two invoices with stock safety for PENDING -> DIKIRIM/PARSIAL moves
  Future<void> moveInvoiceItems({
    required model_tr.Transaction sourceTr,
    required model_tr.Transaction targetTr,
    List<model_tr.TransactionItem> newlyShippedItems = const [],
  }) async {
    final sourceRef = _db.collection('transactions').doc(sourceTr.invoiceNo.toString());
    final targetRef = _db.collection('transactions').doc(targetTr.invoiceNo.toString());

    if (newlyShippedItems.isNotEmpty) {
      final resolver = await _KodeIndukResolver.create(_db);
      final Map<String, double> deltaPerKodeInduk = {};
      for (final item in newlyShippedItems) {
        if (item.qty <= 0) continue;
        final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
        deltaPerKodeInduk[kInduk] = (deltaPerKodeInduk[kInduk] ?? 0.0) - item.qty;
      }

      for (final entry in deltaPerKodeInduk.entries) {
        final req = entry.value.abs();
        final refs = resolver.getRefsForKodeInduk(entry.key);
        for (final ref in refs) {
          final pSnap = await ref.get();
          if (pSnap.exists) {
            final cur = (pSnap.data()?['stock'] ?? 0.0).toDouble();
            if (cur < req) {
              final pName = pSnap.data()?['name'] ?? entry.key;
              throw Exception('STOK_TIDAK_CUKUP:\n• $pName (Stok Ada: ${cur.toInt()} pcs, Dibutuhkan: ${req.toInt()} pcs)');
            }
          }
        }
      }

      await _db.runTransaction((tx) async {
        final Map<String, DocumentSnapshot> pSnaps = {};
        for (final entry in deltaPerKodeInduk.entries) {
          for (final ref in resolver.getRefsForKodeInduk(entry.key)) {
            final pSnap = await tx.get(ref);
            if (pSnap.exists) pSnaps[ref.path] = pSnap;
          }
        }
        for (final entry in deltaPerKodeInduk.entries) {
          for (final ref in resolver.getRefsForKodeInduk(entry.key)) {
            final pSnap = pSnaps[ref.path];
            if (pSnap != null && pSnap.exists) {
              final data = pSnap.data() as Map<String, dynamic>?;
              final cur = (data?['stock'] ?? 0.0).toDouble();
              tx.update(ref, {'stock': cur + entry.value});
            }
          }
        }
        tx.set(sourceRef, sourceTr.toMap(), SetOptions(merge: true));
        tx.set(targetRef, targetTr.toMap(), SetOptions(merge: true));
      });
    } else {
      await sourceRef.set(sourceTr.toMap(), SetOptions(merge: true));
      await targetRef.set(targetTr.toMap(), SetOptions(merge: true));
    }

    // Auto-sync to receivables collection
    try {
      if (sourceTr.status == 'DIPINDAH' || sourceTr.items.isEmpty || sourceTr.grandTotal <= 0) {
        await deleteReceivableByInvoiceNo(sourceTr.invoiceNo);
      } else {
        await syncReceivableFromTransaction(sourceTr);
      }
      await syncReceivableFromTransaction(targetTr);
    } catch (e) {
      debugPrint("Error auto-syncing receivables in moveInvoiceItems: $e");
    }
  }

  // Update existing transaction with stock and ERP summary updates
  Future<void> updateTransaction(model_tr.Transaction updatedTr, {bool bypassStock = false}) async {
    final docRef = _db.collection('transactions').doc(updatedTr.invoiceNo.toString());

    // DEVELOPER ADMINISTRATIVE BYPASS (DAB) MODE:
    // Pure data correction (e.g. removing duplicate items from historical Excel migrations).
    // Mutasi stok fisik gudang DILEWATI 100% agar tidak mengembalikan barang ke stok riil 2026.
    if (bypassStock) {
      final Map<String, dynamic> data = updatedTr.toMap();
      data['erpSyncDate'] = updatedTr.erpSyncDate != null 
          ? Timestamp.fromDate(updatedTr.erpSyncDate!) 
          : null;
      await docRef.set(data, SetOptions(merge: true));

      // Auto-sync updated transaction data to receivables collection
      await syncReceivableFromTransaction(updatedTr);
      return;
    }

    // 1. READ OLD TRANSACTION FIRST
    final oldSnapInit = await docRef.get();
    if (!oldSnapInit.exists) {
      throw Exception("Transaksi tidak ditemukan!");
    }
    final oldTr = model_tr.Transaction.fromMap(oldSnapInit.data()!, oldSnapInit.id);

    final bool oldWasDelivered = (oldTr.status == 'DIKIRIM' || oldTr.status == 'PARSIAL');
    final bool newIsDelivered = (updatedTr.status == 'DIKIRIM' || updatedTr.status == 'PARSIAL');

    // 2. RESOLVE KODE INDUK & CALCULATE NET STOCK DELTA PER KODE INDUK
    final resolver = await _KodeIndukResolver.create(_db);
    final Map<String, double> netStockDeltaPerKodeInduk = {};

    if (oldWasDelivered) {
      for (var item in oldTr.items) {
        final double oldDeliv = item.deliveredQty > 0 ? item.deliveredQty : (oldTr.status == 'DIKIRIM' ? item.qty : 0.0);
        if (oldDeliv <= 0) continue;
        final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
        netStockDeltaPerKodeInduk[kInduk] = (netStockDeltaPerKodeInduk[kInduk] ?? 0.0) + oldDeliv;
      }
    }

    if (newIsDelivered) {
      for (var item in updatedTr.items) {
        final double newDeliv = updatedTr.status == 'DIKIRIM' ? item.qty : item.deliveredQty;
        if (newDeliv <= 0) continue;
        final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
        netStockDeltaPerKodeInduk[kInduk] = (netStockDeltaPerKodeInduk[kInduk] ?? 0.0) - newDeliv;
      }
    }

    // Filter out zero net stock changes
    netStockDeltaPerKodeInduk.removeWhere((key, value) => value == 0.0);

    // PRE-CHECK PHYSICAL STOCK SUFFICIENCY if netStockDelta requires stock deduction (-)
    final List<String> insufficientStockProducts = [];
    for (var entry in netStockDeltaPerKodeInduk.entries) {
      final kInduk = entry.key;
      final delta = entry.value;
      if (delta < 0) {
        final requiredQty = delta.abs();
        final refs = resolver.getRefsForKodeInduk(kInduk);
        for (var ref in refs) {
          final pSnap = await ref.get();
          if (pSnap.exists) {
            final data = pSnap.data() as Map<String, dynamic>?;
            final currentStock = (data?['stock'] ?? 0.0).toDouble();
            if (currentStock < requiredQty) {
              final pName = pSnap.data()?['name'] ?? kInduk;
              insufficientStockProducts.add("• $pName (Stok Ada: ${currentStock.toInt()} pcs, Dibutuhkan: ${requiredQty.toInt()} pcs)");
            }
          }
        }
      }
    }
    if (insufficientStockProducts.isNotEmpty) {
      throw Exception("STOK_TIDAK_CUKUP:\n${insufficientStockProducts.join('\n')}");
    }

    // 3. RUN FIRESTORE TRANSACTION
    await _db.runTransaction((transaction) async {
      // Step A: READ ALL DOCUMENTS FIRST
      final snap = await transaction.get(docRef);
      if (!snap.exists) {
        throw Exception("Transaksi tidak ditemukan!");
      }

      // Read product snapshots transactionally
      final Map<String, DocumentSnapshot> pSnapshots = {};
      for (var entry in netStockDeltaPerKodeInduk.entries) {
        final kInduk = entry.key;
        final refs = resolver.getRefsForKodeInduk(kInduk);
        for (var ref in refs) {
          final pSnap = await transaction.get(ref);
          if (pSnap.exists) pSnapshots[ref.path] = pSnap;
        }
      }

      // Read old ERP snap if erpSyncDate was set
      final String? oldMonthYear = oldTr.erpSyncDate != null ? DateFormat('MM-yyyy').format(oldTr.erpSyncDate!) : null;
      DocumentReference<Map<String, dynamic>>? oldErpRef;
      DocumentSnapshot<Map<String, dynamic>>? oldErpSnap;
      if (oldTr.erpSyncDate != null && oldMonthYear != null) {
        oldErpRef = _db.collection('erp_summary').doc("${oldMonthYear}_${oldTr.customerId}");
        oldErpSnap = await transaction.get(oldErpRef);
      }

      // Read new ERP snap if updated erpSyncDate is set
      final String? newMonthYear = updatedTr.erpSyncDate != null ? DateFormat('MM-yyyy').format(updatedTr.erpSyncDate!) : null;
      DocumentReference<Map<String, dynamic>>? newErpRef;
      DocumentSnapshot<Map<String, dynamic>>? newErpSnap;
      if (updatedTr.erpSyncDate != null && newMonthYear != null) {
        newErpRef = _db.collection('erp_summary').doc("${newMonthYear}_${updatedTr.customerId}");
        if (oldErpRef != null && oldErpRef.path == newErpRef.path) {
          newErpSnap = oldErpSnap;
        } else {
          newErpSnap = await transaction.get(newErpRef);
        }
      }

      // Step B: PERFORM ALL WRITES
      // 1) Update stock per kodeInduk
      for (var entry in netStockDeltaPerKodeInduk.entries) {
        final kInduk = entry.key;
        final delta = entry.value;
        final refs = resolver.getRefsForKodeInduk(kInduk);
        for (var ref in refs) {
          final pSnap = pSnapshots[ref.path];
          if (pSnap != null && pSnap.exists) {
            final data = pSnap.data() as Map<String, dynamic>?;
            final currentStock = (data?['stock'] ?? 0.0).toDouble();
            final newStock = currentStock + delta;
            transaction.update(ref, {'stock': newStock});
          }
        }
      }

      // 2) Update ERP Summaries
      if (oldErpRef != null && oldErpSnap != null && (newErpRef == null || oldErpRef.path != newErpRef.path)) {
        _removeFromErpSummary(transaction, oldErpRef, oldErpSnap, oldTr);
      }

      if (newErpRef != null && (oldErpRef == null || oldErpRef.path != newErpRef.path)) {
        _addToErpSummary(transaction, newErpRef, newErpSnap, updatedTr, newMonthYear!);
      }      // 3) Write updated transaction doc
      final Map<String, dynamic> data = updatedTr.toMap();
      data['erpSyncDate'] = updatedTr.erpSyncDate != null 
          ? Timestamp.fromDate(updatedTr.erpSyncDate!) 
          : null;
      transaction.set(docRef, data);
    });

    // Log stock mutations AFTER transaction succeeds (for edited DIKIRIM invoices)
    if (netStockDeltaPerKodeInduk.isNotEmpty) {
      final List<StockMutation> mutations = [];

      for (var entry in netStockDeltaPerKodeInduk.entries) {
        final kInduk = entry.key;
        final delta = entry.value; // delta < 0 means stock deducted (out), delta > 0 means stock restored (in)
        final refs = resolver.getRefsForKodeInduk(kInduk);
        String pName = kInduk;
        double currentStockAfter = 0;
        if (refs.isNotEmpty) {
          final pSnap = await refs.first.get();
          if (pSnap.exists) {
            final data = pSnap.data() as Map<String, dynamic>?;
            currentStockAfter = (data?['stock'] ?? 0.0).toDouble();
            pName = data?['name'] ?? kInduk;
          }
        }
        final stockBefore = currentStockAfter - delta;

        mutations.add(StockMutation(
          id: '',
          kodeInduk: kInduk,
          productName: pName,
          type: delta < 0 ? 'KELUAR' : 'MASUK',
          qty: delta,
          stockBefore: stockBefore,
          stockAfter: currentStockAfter,
          reference: 'Edit Invoice #${updatedTr.invoiceNo.toString()}',
          customerName: updatedTr.customerName,
          timestamp: DateTime.now(),
        ));
      }

      await _logStockMutations(mutations);
    }

    // Auto-sync updated transaction data to receivables collection
    await syncReceivableFromTransaction(updatedTr);
  }


  // Delete transaction (with stock restoration if DIKIRIM, excluding LA documents which use single-cut stock)
  Future<void> deleteTransaction(dynamic invoiceNo, {bool bypassStock = false}) async {
    final invClean = invoiceNo.toString().replaceAll('#', '').trim();
    final docRef = _db.collection('transactions').doc(invClean);

    if (bypassStock) {
      // DEVELOPER ADMINISTRATIVE BYPASS (DAB):
      // Pure deletion without stock restoration
      await docRef.delete();
      final recQuery = await _db.collection('receivables').where('noInvoice', isEqualTo: invClean).get();
      for (var rDoc in recQuery.docs) {
        await rDoc.reference.delete();
      }
      return;
    }

    final initSnap = await docRef.get();
    if (!initSnap.exists) {
      throw Exception("Transaksi tidak ditemukan!");
    }
    final initTr = model_tr.Transaction.fromMap(initSnap.data()!, initSnap.id);
    final isLa = initTr.isLampiran ||
        invClean.toUpperCase().startsWith('LA') ||
        getResolvedSourceInvoices(initTr).isNotEmpty;

    // Single-cut stock rule: LA never deducted stock directly, so deleting LA should NEVER restore physical stock!
    final bool wasDelivered = (initTr.status == 'DIKIRIM' || initTr.status == 'PARSIAL') && !isLa;

    final resolver = await _KodeIndukResolver.create(_db);

    // Aggregate qty per kodeInduk for stock restoration
    final Map<String, double> totalQtyPerKodeInduk = {};
    if (wasDelivered) {
      for (var item in initTr.items) {
        final double deliv = item.deliveredQty > 0 ? item.deliveredQty : (initTr.status == 'DIKIRIM' ? item.qty : 0.0);
        if (deliv <= 0) continue;
        final kInduk = resolver.resolveKodeInduk(item.productId, item.productName);
        totalQtyPerKodeInduk[kInduk] = (totalQtyPerKodeInduk[kInduk] ?? 0.0) + deliv;
      }
    }

    await _db.runTransaction((transaction) async {
      // 1. READ ALL DOCUMENTS FIRST
      final snap = await transaction.get(docRef);
      if (!snap.exists) {
        throw Exception("Transaksi tidak ditemukan!");
      }
      final oldTr = model_tr.Transaction.fromMap(snap.data()!, snap.id);

      // Read product snapshots transactionally
      final Map<String, DocumentSnapshot> pSnapshots = {};
      if (wasDelivered) {
        for (var entry in totalQtyPerKodeInduk.entries) {
          final kInduk = entry.key;
          final refs = resolver.getRefsForKodeInduk(kInduk);
          for (var ref in refs) {
            final pSnap = await transaction.get(ref);
            if (pSnap.exists) pSnapshots[ref.path] = pSnap;
          }
        }
      }

      // Check ERP summary document for old transaction
      DocumentReference<Map<String, dynamic>>? erpRef;
      DocumentSnapshot<Map<String, dynamic>>? erpSnap;
      if (oldTr.erpSyncDate != null) {
        final monthYear = DateFormat('MM-yyyy').format(oldTr.erpSyncDate!);
        erpRef = _db.collection('erp_summary').doc("${monthYear}_${oldTr.customerId}");
        erpSnap = await transaction.get(erpRef);
      }

      // 2. WRITE ALL UPDATES
      // Restore physical stock (only for non-LA documents)
      if (wasDelivered) {
        for (var entry in totalQtyPerKodeInduk.entries) {
          final kInduk = entry.key;
          final totalQty = entry.value;
          final refs = resolver.getRefsForKodeInduk(kInduk);
          for (var ref in refs) {
            final pSnap = pSnapshots[ref.path];
            if (pSnap != null && pSnap.exists) {
              final data = pSnap.data() as Map<String, dynamic>?;
              final currentStock = (data?['stock'] ?? 0.0).toDouble();
              transaction.update(ref, {'stock': currentStock + totalQty});
            }
          }
        }
      }

      // Remove from ERP summary
      if (erpRef != null && erpSnap != null && erpSnap.exists) {
        _removeFromErpSummary(transaction, erpRef, erpSnap, oldTr);
      }

      // Delete the transaction document
      transaction.delete(docRef);
    });

    // If it's an LA invoice, unlink all source child invoices
    if (isLa) {
      try {
        final sourceIds = getResolvedSourceInvoices(initTr);
        final batch = _db.batch();
        for (var srcId in sourceIds) {
          batch.update(_db.collection('transactions').doc(srcId), {
            'lampiranInvoiceNo': '',
          });
        }
        await batch.commit();
      } catch (e) {
        debugPrint("Error unlinking source invoices on LA delete: $e");
      }
    } else if (initTr.lampiranInvoiceNo.isNotEmpty) {
      // If a child SA is deleted, unlink it from parent LA's sourceInvoices list
      try {
        final pRef = _db.collection('transactions').doc(initTr.lampiranInvoiceNo);
        final pSnap = await pRef.get();
        if (pSnap.exists) {
          final pTr = model_tr.Transaction.fromMap(pSnap.data()!, pSnap.id);
          final updatedSources = List<String>.from(pTr.sourceInvoices)..remove(invClean);
          await pRef.update({
            'sourceInvoices': updatedSources,
          });
        }
      } catch (e) {
        debugPrint("Error updating parent LA on child delete: $e");
      }
    }

    // Log stock mutations AFTER transaction succeeds (for deleted DIKIRIM non-LA invoices)
    if (wasDelivered && totalQtyPerKodeInduk.isNotEmpty) {
      final List<StockMutation> mutations = [];

      for (var entry in totalQtyPerKodeInduk.entries) {
        final kInduk = entry.key;
        final totalQty = entry.value;
        final refs = resolver.getRefsForKodeInduk(kInduk);
        String pName = kInduk;
        double currentStockAfter = 0;
        if (refs.isNotEmpty) {
          final pSnap = await refs.first.get();
          if (pSnap.exists) {
            final data = pSnap.data() as Map<String, dynamic>?;
            currentStockAfter = (data?['stock'] ?? 0.0).toDouble();
            pName = data?['name'] ?? kInduk;
          }
        }
        final stockBefore = currentStockAfter - totalQty;

        mutations.add(StockMutation(
          id: '',
          kodeInduk: kInduk,
          productName: pName,
          type: 'HAPUS_INVOICE',
          qty: totalQty,
          stockBefore: stockBefore,
          stockAfter: currentStockAfter,
          reference: 'Hapus Invoice #${invClean}',
          customerName: initTr.customerName,
          timestamp: DateTime.now(),
        ));
      }

      await _logStockMutations(mutations);
    }

    // Auto-delete from receivables collection
    await deleteReceivableByInvoiceNo(invClean);
  }

  // ==========================================
  // STAFF & ATTENDANCE MANAGEMENT
  // ==========================================

  Stream<List<Staff>> streamStaff() {
    return _db.collection('staff').snapshots().map((snapshot) {
      return snapshot.docs
          .map((doc) => Staff.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  Future<void> saveStaff(Staff staff) async {
    final docRef = staff.id.isNotEmpty
        ? _db.collection('staff').doc(staff.id)
        : _db.collection('staff').doc();
    await docRef.set(staff.toMap(), SetOptions(merge: true));
  }

  Future<void> deleteStaff(String staffId) async {
    await _db.collection('staff').doc(staffId).delete();
  }

  Stream<List<AttendanceRecord>> streamAttendanceByMonthYear(String monthYear) {
    return _db
        .collection('attendance')
        .where('monthYear', isEqualTo: monthYear)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => AttendanceRecord.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  Future<void> saveAttendanceRecord(AttendanceRecord record) async {
    await _db.collection('attendance').doc(record.id).set(record.toMap());
  }

  Future<void> deleteAttendanceRecord(String id) async {
    await _db.collection('attendance').doc(id).delete();
  }

  Future<String?> getHrdPhone() async {
    try {
      final doc = await _db.collection('settings').doc('attendance').get();
      if (doc.exists && doc.data()?['hrdPhone'] != null) {
        return doc.data()!['hrdPhone'] as String;
      }
    } catch (_) {}
    return null;
  }

  Future<void> saveHrdPhone(String phone) async {
    try {
      await _db.collection('settings').doc('attendance').set(
        {'hrdPhone': phone},
        SetOptions(merge: true),
      );
    } catch (_) {}
  }

  // ==========================================
  // TRANSACTION RETURNS CRUD
  // ==========================================

  Future<void> saveTransactionReturn(TransactionReturn retData) async {
    final batch = _db.batch();

    final retRef = _db.collection('returns').doc();
    batch.set(retRef, retData.toMap());

    final trRef = _db.collection('transactions').doc(retData.invoiceNo);
    batch.update(trRef, {
      'returnAmount': FieldValue.increment(retData.totalReturnAmount),
      'hasReturn': true,
    });

    final List<StockMutation> mutations = [];
    final Map<String, double> runningStockByProdId = {};
    final baseTime = DateTime.now();
    int mutIdx = 0;

    for (final item in retData.items) {
      if (item.condition == 'BAGUS' && item.qtyReturned > 0) {
        DocumentSnapshot? prodSnap;
        final directDoc = await _db.collection('products').doc(item.productId).get();
        if (directDoc.exists) {
          prodSnap = directDoc;
        } else if (item.productName.trim().isNotEmpty) {
          final byName = await _db
              .collection('products')
              .where('name', isEqualTo: item.productName.trim())
              .limit(1)
              .get();
          if (byName.docs.isNotEmpty) {
            prodSnap = byName.docs.first;
          }
        }
        if (prodSnap != null) {
          final data = prodSnap.data() as Map<String, dynamic>?;
          final currentStock = runningStockByProdId.containsKey(prodSnap.id)
              ? runningStockByProdId[prodSnap.id]!
              : ((data?['stock'] is num) ? (data!['stock'] as num).toDouble() : 0.0);
          final stockAfter = currentStock + item.qtyReturned;
          runningStockByProdId[prodSnap.id] = stockAfter;

          batch.update(prodSnap.reference, {
            'stock': FieldValue.increment(item.qtyReturned),
          });

          final kodeInduk = (data?['kodeInduk'] ?? '').toString().trim();
          mutations.add(StockMutation(
            id: '',
            kodeInduk: kodeInduk.isNotEmpty ? kodeInduk : prodSnap.id,
            productName: (data?['name'] ?? item.productName).toString(),
            type: 'RETUR_STATUS',
            qty: item.qtyReturned,
            stockBefore: currentStock,
            stockAfter: stockAfter,
            reference: 'Retur Produk Nota #${retData.invoiceNo}',
            referenceId: retData.invoiceNo,
            customerName: retData.aliasName.trim().isNotEmpty
                ? retData.aliasName.trim()
                : retData.customerName.trim(),
            timestamp: baseTime.add(Duration(milliseconds: mutIdx * 50)),
          ));
          mutIdx++;
        }
      }
    }

    await batch.commit();
    if (mutations.isNotEmpty) {
      await _logStockMutations(mutations);
    }
  }

  Future<void> cancelTransactionReturn(model_tr.Transaction tr) async {
    final invNo = tr.invoiceNo.toString();
    final invClean = invNo.replaceAll('#', '').trim();

    final returnsSnap = await _db
        .collection('returns')
        .where('invoiceNo', isEqualTo: invNo)
        .get();

    final batch = _db.batch();
    final List<StockMutation> mutations = [];
    final Map<String, double> runningStockByProdId = {};
    final baseTime = DateTime.now();
    int mutIdx = 0;

    for (final doc in returnsSnap.docs) {
      final ret = TransactionReturn.fromMap(doc.data(), doc.id);
      for (final item in ret.items) {
        if (item.condition == 'BAGUS' && item.qtyReturned > 0) {
          DocumentSnapshot? prodSnap;
          if (item.productId.trim().isNotEmpty) {
            final directDoc = await _db.collection('products').doc(item.productId).get();
            if (directDoc.exists) {
              prodSnap = directDoc;
            }
          }
          if (prodSnap == null && item.productName.trim().isNotEmpty) {
            final byName = await _db
                .collection('products')
                .where('name', isEqualTo: item.productName.trim())
                .limit(1)
                .get();
            if (byName.docs.isNotEmpty) {
              prodSnap = byName.docs.first;
            }
          }
          if (prodSnap != null) {
            final data = prodSnap.data() as Map<String, dynamic>?;
            final currentStock = runningStockByProdId.containsKey(prodSnap.id)
                ? runningStockByProdId[prodSnap.id]!
                : ((data?['stock'] is num) ? (data!['stock'] as num).toDouble() : 0.0);
            final stockAfter = currentStock - item.qtyReturned;
            runningStockByProdId[prodSnap.id] = stockAfter;

            batch.update(prodSnap.reference, {
              'stock': FieldValue.increment(-item.qtyReturned),
            });

            final kodeInduk = (data?['kodeInduk'] ?? '').toString().trim();
            mutations.add(StockMutation(
              id: '',
              kodeInduk: kodeInduk.isNotEmpty ? kodeInduk : prodSnap.id,
              productName: (data?['name'] ?? item.productName).toString(),
              type: 'RETUR_STATUS',
              qty: -item.qtyReturned,
              stockBefore: currentStock,
              stockAfter: stockAfter,
              reference: 'Batal Retur Nota #$invNo',
              referenceId: invNo,
              customerName: tr.aliasName.trim().isNotEmpty
                  ? tr.aliasName.trim()
                  : tr.customerName.trim(),
              timestamp: baseTime.add(Duration(milliseconds: mutIdx * 50)),
            ));
            mutIdx++;
          }
        }
      }
      batch.delete(doc.reference);
    }

    final trRef = _db.collection('transactions').doc(invNo);
    batch.update(trRef, {
      'returnAmount': 0.0,
      'hasReturn': false,
    });

    final recSnap = await _db
        .collection('receivables')
        .where('noInvoice', isEqualTo: invClean)
        .get();
    for (final recDoc in recSnap.docs) {
      batch.update(recDoc.reference, {
        'returnAmount': 0.0,
        'nominal': tr.grandTotal,
      });
    }

    await batch.commit();
    if (mutations.isNotEmpty) {
      await _logStockMutations(mutations);
    }
  }

  Stream<List<TransactionReturn>> streamReturns() {
    return _db.collection('returns').snapshots().map((snapshot) {
      return snapshot.docs
          .map((doc) => TransactionReturn.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  // ==========================================
  // OPERATIONAL INVOICES (DEVELOPER ONLY)
  // ==========================================

  Stream<List<OperationalInvoice>> streamOperationalInvoices() {
    return _db
        .collection('operational_invoices')
        .snapshots()
        .map((snapshot) {
      final list = snapshot.docs
          .map((doc) => OperationalInvoice.fromMap(doc.data(), doc.id))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    });
  }

  Future<void> saveOperationalInvoice(OperationalInvoice invoice) async {
    final docRef = invoice.id.isNotEmpty
        ? _db.collection('operational_invoices').doc(invoice.id)
        : _db.collection('operational_invoices').doc();
    await docRef.set(invoice.toMap(), SetOptions(merge: true));
  }

  Future<void> deleteOperationalInvoice(String id) async {
    await _db.collection('operational_invoices').doc(id).delete();
  }

  // ==========================================
  // OPERATIONAL CATEGORIES CRUD (DYNAMIC)
  // ==========================================

  Stream<List<OperationalCategory>> streamOperationalCategories() {
    return _db.collection('operational_categories').snapshots().map((snapshot) {
      final list = snapshot.docs
          .map((doc) => OperationalCategory.fromMap(doc.data(), doc.id))
          .toList();
      list.sort((a, b) => a.name.compareTo(b.name));
      return list;
    });
  }

  Future<void> saveOperationalCategory(OperationalCategory category) async {
    final docRef = category.id.isNotEmpty
        ? _db.collection('operational_categories').doc(category.id)
        : _db.collection('operational_categories').doc();
    await docRef.set(category.toMap(), SetOptions(merge: true));
  }

  Future<void> deleteOperationalCategory(String id) async {
    await _db.collection('operational_categories').doc(id).delete();
  }

  // ==========================================
  // OPERATIONAL PAYMENT METHODS CRUD (DYNAMIC)
  // ==========================================

  Stream<List<OperationalPaymentMethod>> streamOperationalPaymentMethods() {
    return _db.collection('operational_payment_methods').snapshots().map((snapshot) {
      final list = snapshot.docs
          .map((doc) => OperationalPaymentMethod.fromMap(doc.data(), doc.id))
          .toList();
      list.sort((a, b) => a.name.compareTo(b.name));
      return list;
    });
  }

  Future<void> saveOperationalPaymentMethod(OperationalPaymentMethod method) async {
    final docRef = method.id.isNotEmpty
        ? _db.collection('operational_payment_methods').doc(method.id)
        : _db.collection('operational_payment_methods').doc();
    await docRef.set(method.toMap(), SetOptions(merge: true));
  }

  Future<void> deleteOperationalPaymentMethod(String id) async {
    await _db.collection('operational_payment_methods').doc(id).delete();
  }

  Future<void> seedDefaultOperationalCategoriesIfEmpty() async {
    final snap = await _db.collection('operational_categories').get();
    if (snap.docs.isEmpty) {
      final defaults = [
        'Maintenance & Upgrade Server (Firebase / Cloud)',
        'Pengembangan & Biaya Program (App Dev)',
        'Domain & Cloud Infrastructure',
        'Biaya Operasional Maintenance Rutin',
        'Lainnya',
      ];
      final batch = _db.batch();
      for (var name in defaults) {
        final ref = _db.collection('operational_categories').doc();
        batch.set(ref, {
          'name': name,
          'description': 'Kategori bawaan sistem',
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }
  }

  Future<void> seedDefaultOperationalPaymentMethodsIfEmpty() async {
    final snap = await _db.collection('operational_payment_methods').get();
    if (snap.docs.isEmpty) {
      final defaults = [
        'DANA / E-Wallet',
        'Transfer Bank (BCA/Mandiri)',
        'Kas / Cash',
        'Lainnya',
      ];
      final batch = _db.batch();
      for (var name in defaults) {
        final ref = _db.collection('operational_payment_methods').doc();
        batch.set(ref, {
          'name': name,
          'description': 'Metode pembayaran bawaan sistem',
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }
  }

  // ==========================================
  // WA CONTACTS (PERSISTENT CONTACT LIST FOR WHATSAPP SHARE)
  // ==========================================
  Stream<List<WaContact>> streamWaContacts() {
    return _db.collection('wa_contacts').orderBy('name').snapshots().map((snapshot) {
      return snapshot.docs.map((doc) => WaContact.fromFirestore(doc)).toList();
    });
  }

  Future<void> saveWaContact(WaContact contact) async {
    final ref = contact.id.isNotEmpty
        ? _db.collection('wa_contacts').doc(contact.id)
        : _db.collection('wa_contacts').doc();
    await ref.set(contact.toFirestore(), SetOptions(merge: true));
  }

  Future<void> deleteWaContact(String id) async {
    await _db.collection('wa_contacts').doc(id).delete();
  }

  // ==========================================
  // BO WA CONTACTS (SEPARATE CONTACT LIST FOR BIAYA OPERASIONAL BULANAN)
  // ==========================================
  Stream<List<BoWaContact>> streamBoWaContacts() {
    return _db.collection('bo_wa_contacts').orderBy('name').snapshots().map((snapshot) {
      return snapshot.docs.map((doc) => BoWaContact.fromFirestore(doc)).toList();
    });
  }

  Future<void> saveBoWaContact(BoWaContact contact) async {
    final ref = contact.id.isNotEmpty
        ? _db.collection('bo_wa_contacts').doc(contact.id)
        : _db.collection('bo_wa_contacts').doc();
    await ref.set(contact.toFirestore(), SetOptions(merge: true));
  }

  Future<void> deleteBoWaContact(String id) async {
    await _db.collection('bo_wa_contacts').doc(id).delete();
  }

  Future<void> seedDefaultWaContactsIfEmpty() async {
    final snap = await _db.collection('wa_contacts').get();
    if (snap.docs.isEmpty) {
      final defaults = [
        {
          'name': 'Bu Silvi',
          'phone': '082114513410',
          'role': 'Admin ERP',
          'template': 'siang Bu Silvi',
          'templateFormat': 'admin_erp',
        },
        {
          'name': 'Joko Setiawan',
          'phone': '',
          'role': 'Kacab Jateng',
          'template': 'assalammualaikum Pak Joko,',
          'templateFormat': 'kacab',
        },
      ];
      final batch = _db.batch();
      for (var c in defaults) {
        final ref = _db.collection('wa_contacts').doc();
        batch.set(ref, {
          'name': c['name'],
          'phone': c['phone'],
          'role': c['role'],
          'template': c['template'],
          'templateFormat': c['templateFormat'] ?? 'admin_erp',
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }
  }

  // ==========================================
  // MONTHLY TARGETS (TARGET BULANAN PER-AREA/PERIODE)
  // ==========================================

  Stream<double> streamMonthlyTarget(String monthYear, {double defaultTarget = 310947810.0}) {
    final cleanMonth = monthYear.trim();
    if (cleanMonth.isEmpty || cleanMonth == 'SEMUA') {
      return Stream.value(defaultTarget);
    }
    return _db.collection('monthly_targets').doc(cleanMonth).snapshots().map((snapshot) {
      if (snapshot.exists && snapshot.data() != null) {
        final val = snapshot.data()!['targetAmount'];
        if (val is num) return val.toDouble();
      }
      return defaultTarget;
    });
  }

  Future<double> getMonthlyTarget(String monthYear, {double defaultTarget = 310947810.0}) async {
    final cleanMonth = monthYear.trim();
    if (cleanMonth.isEmpty || cleanMonth == 'SEMUA') return defaultTarget;
    try {
      final doc = await _db.collection('monthly_targets').doc(cleanMonth).get();
      if (doc.exists && doc.data() != null) {
        final val = doc.data()!['targetAmount'];
        if (val is num) return val.toDouble();
      }
    } catch (_) {}
    return defaultTarget;
  }

  Stream<Map<String, double>> streamAllMonthlyTargets({double defaultTarget = 310947810.0}) {
    return _db.collection('monthly_targets').snapshots().map((snapshot) {
      final Map<String, double> result = {};
      for (var doc in snapshot.docs) {
        final val = doc.data()['targetAmount'];
        if (val is num) {
          result[doc.id] = val.toDouble();
        }
      }
      return result;
    });
  }

  Future<Map<String, double>> getAllMonthlyTargets() async {
    try {
      final snapshot = await _db.collection('monthly_targets').get();
      final Map<String, double> result = {};
      for (var doc in snapshot.docs) {
        final val = doc.data()['targetAmount'];
        if (val is num) {
          result[doc.id] = val.toDouble();
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  Future<void> setMonthlyTarget(String monthYear, double targetAmount, {String updatedBy = 'LUCIFAX (DEV)'}) async {
    final cleanMonth = monthYear.trim();
    if (cleanMonth.isEmpty || cleanMonth == 'SEMUA') return;
    await _db.collection('monthly_targets').doc(cleanMonth).set({
      'monthYear': cleanMonth,
      'targetAmount': targetAmount,
      'area': 'JAWA TENGAH',
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': updatedBy,
    }, SetOptions(merge: true));
  }

  // ==========================================
  // AI KNOWLEDGE BASE & CHAT SCANNER
  // ==========================================
  Stream<List<AiKnowledgeRule>> streamAiKnowledgeRules() {
    return _db
        .collection('ai_knowledge_rules')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
          final seenKeys = <String>{};
          final list = <AiKnowledgeRule>[];

          for (var doc in snapshot.docs) {
            var r = AiKnowledgeRule.fromFirestore(doc);
            if (r.keyword.toLowerCase().contains('beres merah') && r.mappedValue.contains('24S')) {
              r = r.copyWith(mappedValue: r.mappedValue.replaceAll('24S', '24'));
            }
            // Auto-migrate MMM rule to official master customer ID 0002 (MAJU MARKET MANDIRI)
            if (r.keyword.trim().toUpperCase() == 'MMM' && (r.mappedValue.contains('MAKMUR') || r.targetId == null || r.targetId!.isEmpty)) {
              doc.reference.update({
                'mappedValue': 'MAJU MARKET MANDIRI',
                'targetId': '0002',
              }).catchError((_) {});
              r = r.copyWith(mappedValue: 'MAJU MARKET MANDIRI', targetId: '0002');
            }

            final key = '${r.type.toLowerCase().trim()}|${r.keyword.toLowerCase().trim()}';
            if (!seenKeys.contains(key)) {
              seenKeys.add(key);
              list.add(r);
            } else {
              // Automatically delete existing duplicate document from Firestore in the background
              doc.reference.delete().catchError((_) {});
            }
          }
          return list;
        });
  }

  /// Seeds default AI knowledge rules with smart deduplication & auto-cleanup of existing duplicates
  Future<int> seedAiKnowledgeRules(List<AiKnowledgeRule> defaultRules) async {
    final col = _db.collection('ai_knowledge_rules');
    final snap = await col.get();

    final existingMap = <String, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
    for (var doc in snap.docs) {
      final data = doc.data();
      final type = (data['type'] ?? '').toString().toLowerCase().trim();
      final keyword = (data['keyword'] ?? '').toString().toLowerCase().trim();
      final key = '$type|$keyword';
      existingMap.putIfAbsent(key, () => []).add(doc);
    }

    int count = 0;
    for (var r in defaultRules) {
      final key = '${r.type.toLowerCase().trim()}|${r.keyword.toLowerCase().trim()}';
      if (existingMap.containsKey(key)) {
        final docs = existingMap[key]!;
        await docs.first.reference.set(
          r.copyWith(id: docs.first.id).toMap(),
          SetOptions(merge: true),
        );
        for (int i = 1; i < docs.length; i++) {
          await docs[i].reference.delete().catchError((_) {});
        }
      } else {
        await col.add(r.toMap());
      }
      count++;
    }
    return count;
  }

  Future<void> saveAiKnowledgeRule(AiKnowledgeRule rule) async {
    final col = _db.collection('ai_knowledge_rules');
    if (rule.id.isEmpty) {
      await col.add(rule.toMap());
    } else {
      await col.doc(rule.id).set(rule.toMap(), SetOptions(merge: true));
    }
  }

  Future<void> deleteAiKnowledgeRule(String ruleId) async {
    if (ruleId.isNotEmpty) {
      await _db.collection('ai_knowledge_rules').doc(ruleId).delete();
    }
  }

  Future<String> getAiGeneralInstructions() async {
    try {
      final doc = await _db.collection('app_settings').doc('ai_instructions').get();
      if (doc.exists) {
        return (doc.data()?['instructions'] ?? '').toString();
      }
    } catch (e) {
      debugPrint('Error getting AI general instructions: $e');
    }
    return '';
  }

  Future<void> saveAiGeneralInstructions(String instructions) async {
    await _db.collection('app_settings').doc('ai_instructions').set({
      'instructions': instructions,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// Scans the latest transaction for a specific customer and product to retrieve historical price & discount
  Future<Map<String, dynamic>?> getLastCustomerProductPricing(
    String customerName,
    String productId, {
    String? customerId,
    String? productName,
  }) async {
    try {
      final cleanCustId = (customerId ?? '').trim();
      final cleanCust = customerName.trim().toLowerCase();
      final cleanProdId = productId.trim().toLowerCase();
      final cleanProdName = (productName ?? '').trim().toLowerCase();

      // Query recent transactions
      final snap = await _db
          .collection('transactions')
          .orderBy('createdAt', descending: true)
          .limit(350)
          .get();

      for (var doc in snap.docs) {
        final data = doc.data();
        final docCustId = (data['customerId'] ?? '').toString().trim().toLowerCase();
        final cName = (data['customerName'] ?? '').toString().trim().toLowerCase();
        final cAlias = (data['aliasName'] ?? '').toString().trim().toLowerCase();

        bool matchCust = false;
        if (cleanCustId.isNotEmpty) {
          // STRICT ID MATCHING: If customer has an ID, ONLY match transactions with this exact ID!
          // Or if transaction has no ID recorded, allow EXACT full name match (min 4 chars)
          if (docCustId.isNotEmpty) {
            matchCust = (docCustId == cleanCustId.toLowerCase() || docCustId.replaceAll('g', '') == cleanCustId.toLowerCase().replaceAll('g', ''));
          } else if (cleanCust.length >= 4 && cName.isNotEmpty && (cName == cleanCust || cAlias == cleanCust)) {
            matchCust = true;
          }
        } else {
          // Unregistered customer: require EXACT match on name or alias (min 3 chars, NEVER substring contains)
          if (cleanCust.length >= 3 && cName.isNotEmpty && cName == cleanCust) {
            matchCust = true;
          } else if (cleanCust.length >= 3 && cAlias.isNotEmpty && cAlias == cleanCust) {
            matchCust = true;
          }
        }

        if (matchCust) {
          final itemsRaw = data['items'] as List<dynamic>? ?? [];
          for (var itemMap in itemsRaw) {
            if (itemMap is Map<String, dynamic>) {
              final pId = (itemMap['productId'] ?? '').toString().trim().toLowerCase();
              final pName = (itemMap['productName'] ?? '').toString().trim().toLowerCase();

              // Skip bonus items (price == 0 or name contains bonus) when retrieving pricing
              final itemPrice = (itemMap['price'] ?? 0.0).toDouble();
              final isBonus = itemMap['isBonus'] == true || pName.contains('(bonus)');
              if (itemPrice <= 0 || isBonus) continue;

              bool matchProd = false;
              if (cleanProdId.isNotEmpty && pId == cleanProdId) {
                matchProd = true;
              } else if (cleanProdName.isNotEmpty) {
                if (pName == cleanProdName || pName.startsWith(cleanProdName) || cleanProdName.startsWith(pName)) {
                  matchProd = true;
                } else {
                  // Variant family normalization (e.g. "24" vs "24S", "Tier 2", dsb)
                  final pNorm = pName.replaceAll(RegExp(r'[^a-z0-9]'), '').replaceAll('24s', '24').replaceAll('13s', '13').replaceAll('7s', '7').replaceAll('2500g', '500g');
                  final targetNorm = cleanProdName.replaceAll(RegExp(r'[^a-z0-9]'), '').replaceAll('24s', '24').replaceAll('13s', '13').replaceAll('7s', '7').replaceAll('2500g', '500g');
                  if (pNorm.isNotEmpty && pNorm == targetNorm) {
                    matchProd = true;
                  }
                }
              }

              if (matchProd) {
                return {
                  'price': itemPrice,
                  'discountPercent': (itemMap['discountPercent'] ?? 0.0).toDouble(),
                  'discountAmount': (itemMap['discountAmount'] ?? 0.0).toDouble(),
                  'invoiceNo': data['invoiceNo'] ?? '',
                  'date': data['date'] != null && data['date'] is Timestamp ? (data['date'] as Timestamp).toDate() : null,
                  'productName': itemMap['productName'] ?? '',
                };
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Error scanning last customer product pricing: $e');
    }
    return null;
  }

  /// Scans all transactions and compiles the latest product preferences, prices, and discounts
  /// for each customer into the dedicated 'customer_product_memory' collection.
  Future<Map<String, dynamic>> syncCustomerProductMemory() async {
    try {
      // 1. Fetch master customers & master products
      final custSnap = await _db.collection('customers').get();
      final masterCustomers = custSnap.docs
          .map((d) => Customer.fromMap(d.data(), d.id))
          .toList();

      final prodSnap = await _db.collection('products').get();
      final masterProducts = prodSnap.docs
          .map((d) => Product.fromMap(d.data(), d.id))
          .toList();

      // 2. Fetch all transactions
      final trSnap = await _db.collection('transactions').get();
      final docs = trSnap.docs;

      // Helper function to extract reliable date
      DateTime extractDate(Map<String, dynamic> data) {
        if (data['date'] is Timestamp) return (data['date'] as Timestamp).toDate();
        if (data['createdAt'] is Timestamp) return (data['createdAt'] as Timestamp).toDate();
        if (data['date'] is String) {
          try {
            return DateFormat('dd-MM-yyyy').parse(data['date'] as String);
          } catch (_) {}
          try {
            return DateTime.parse(data['date'] as String);
          } catch (_) {}
        }
        return DateTime(2000);
      }

      // Sort transactions descending by effective date and numeric invoiceNo
      final sortedDocs = List<QueryDocumentSnapshot<Map<String, dynamic>>>.from(docs)
        ..sort((a, b) {
          final dateA = extractDate(a.data());
          final dateB = extractDate(b.data());
          final dateComp = dateB.compareTo(dateA);
          if (dateComp != 0) return dateComp;

          final invA = int.tryParse((a.data()['invoiceNo'] ?? '').toString()) ?? 0;
          final invB = int.tryParse((b.data()['invoiceNo'] ?? '').toString()) ?? 0;
          return invB.compareTo(invA);
        });

      // Customer memory map: customerId/cleanKey -> Map of productKey -> CustomerProductHistory
      final Map<String, Map<String, CustomerProductHistory>> memoryMap = {};
      final Map<String, Map<String, String>> customerMetadata = {};

      for (var doc in sortedDocs) {
        final data = doc.data();
        final docCustId = (data['customerId'] ?? '').toString().trim();
        final cName = (data['customerName'] ?? '').toString().trim().toLowerCase();
        final cAlias = (data['aliasName'] ?? '').toString().trim().toLowerCase();
        final invNo = (data['invoiceNo'] ?? '').toString();
        final docDate = extractDate(data);

        // Find matching master customer
        Customer? matchedCust;
        if (docCustId.isNotEmpty) {
          final cleanDocCustId = docCustId.toLowerCase().replaceAll('g', '');
          matchedCust = masterCustomers.firstWhere(
            (c) => c.id.toLowerCase() == docCustId.toLowerCase() ||
                c.id.toLowerCase().replaceAll('g', '') == cleanDocCustId,
            orElse: () => Customer(id: '', customerName: '', aliasName: '', address: '', city: '', province: '', country: '', phone: '', ktpNumber: ''),
          );
          if (matchedCust.id.isEmpty) matchedCust = null;
        }

        if (matchedCust == null && cAlias.isNotEmpty) {
          matchedCust = masterCustomers.firstWhere(
            (c) => c.aliasName.trim().toLowerCase() == cAlias ||
                c.aliasName.trim().toLowerCase().contains(cAlias) ||
                cAlias.contains(c.aliasName.trim().toLowerCase()),
            orElse: () => Customer(id: '', customerName: '', aliasName: '', address: '', city: '', province: '', country: '', phone: '', ktpNumber: ''),
          );
          if (matchedCust.id.isEmpty) matchedCust = null;
        }

        if (matchedCust == null && cName.isNotEmpty) {
          matchedCust = masterCustomers.firstWhere(
            (c) {
              final mName = c.customerName.trim().toLowerCase();
              final mAlias = c.aliasName.trim().toLowerCase();
              return mName == cName ||
                  (mAlias.isNotEmpty && cName.contains(mAlias)) ||
                  (mName.isNotEmpty && cName.contains(mName)) ||
                  (mName.isNotEmpty && mName.contains(cName));
            },
            orElse: () => Customer(id: '', customerName: '', aliasName: '', address: '', city: '', province: '', country: '', phone: '', ktpNumber: ''),
          );
          if (matchedCust.id.isEmpty) matchedCust = null;
        }

        // Determine key
        final custKey = matchedCust != null && matchedCust.id.isNotEmpty
            ? matchedCust.id
            : (docCustId.isNotEmpty ? docCustId : (cAlias.isNotEmpty ? cAlias : cName));

        if (custKey.isEmpty) continue;

        customerMetadata.putIfAbsent(custKey, () => {
          'customerId': matchedCust?.id ?? docCustId,
          'customerName': matchedCust?.customerName ?? (data['customerName'] ?? '').toString(),
          'aliasName': matchedCust?.aliasName ?? (data['aliasName'] ?? '').toString(),
          'city': matchedCust?.city ?? (data['city'] ?? '').toString(),
        });

        final custProducts = memoryMap.putIfAbsent(custKey, () => <String, CustomerProductHistory>{});

        final itemsRaw = data['items'] as List<dynamic>? ?? [];
        for (var itemMap in itemsRaw) {
          if (itemMap is Map<String, dynamic>) {
            final pId = (itemMap['productId'] ?? '').toString().trim();
            final pName = (itemMap['productName'] ?? '').toString().trim();
            final itemPrice = (itemMap['price'] ?? 0.0).toDouble();
            final isBonus = itemMap['isBonus'] == true || pName.toLowerCase().contains('(bonus)');

            if (itemPrice <= 0 || isBonus || pName.isEmpty) continue;

            // Resolve to Canonical Master Product (unifying legacy names and master codes)
            Product? matchedProd;
            if (pId.isNotEmpty) {
              matchedProd = masterProducts.firstWhere(
                (p) => p.id.toLowerCase() == pId.toLowerCase() ||
                    p.kodeInduk.toLowerCase() == pId.toLowerCase() ||
                    p.name.toLowerCase() == pId.toLowerCase(),
                orElse: () => Product(id: '', name: '', price: 0, stock: 0, isiKarton: 1, sizeGrams: 0),
              );
              if (matchedProd.id.isEmpty) matchedProd = null;
            }

            if (matchedProd == null && pName.isNotEmpty) {
              matchedProd = masterProducts.firstWhere(
                (p) => p.name.toLowerCase() == pName.toLowerCase() ||
                    p.id.toLowerCase() == pName.toLowerCase(),
                orElse: () => Product(id: '', name: '', price: 0, stock: 0, isiKarton: 1, sizeGrams: 0),
              );
              if (matchedProd.id.isEmpty) matchedProd = null;
            }

            final canonicalId = matchedProd != null && matchedProd.id.isNotEmpty ? matchedProd.id : pId;
            final canonicalName = matchedProd != null && matchedProd.name.isNotEmpty ? matchedProd.name : pName;
            final pKey = canonicalId.isNotEmpty ? canonicalId.toLowerCase() : canonicalName.toLowerCase();

            if (!custProducts.containsKey(pKey)) {
              custProducts[pKey] = CustomerProductHistory(
                productId: canonicalId,
                productName: canonicalName,
                price: itemPrice,
                discountPercent: (itemMap['discountPercent'] ?? 0.0).toDouble(),
                discountAmount: (itemMap['discountAmount'] ?? 0.0).toDouble(),
                invoiceNo: invNo,
                date: docDate,
                purchaseCount: 1,
              );
            } else {
              final existing = custProducts[pKey]!;
              custProducts[pKey] = CustomerProductHistory(
                productId: existing.productId,
                productName: existing.productName,
                price: existing.price,
                discountPercent: existing.discountPercent,
                discountAmount: existing.discountAmount,
                invoiceNo: existing.invoiceNo,
                date: existing.date,
                purchaseCount: existing.purchaseCount + 1,
              );
            }
          }
        }
      }

      // 3. Save to Firestore 'customer_product_memory'
      final batch = _db.batch();
      int batchCount = 0;
      int totalProductsLearned = 0;

      for (var entry in memoryMap.entries) {
        final custKey = entry.key;
        final meta = customerMetadata[custKey] ?? {};
        final prods = entry.value.values.toList();
        totalProductsLearned += prods.length;

        final docRef = _db.collection('customer_product_memory').doc(custKey);
        batch.set(docRef, {
          'customerId': meta['customerId'] ?? '',
          'customerName': meta['customerName'] ?? '',
          'aliasName': meta['aliasName'] ?? '',
          'city': meta['city'] ?? '',
          'updatedAt': FieldValue.serverTimestamp(),
          'products': prods.map((p) => {
            'productId': p.productId,
            'productName': p.productName,
            'price': p.price,
            'discountPercent': p.discountPercent,
            'discountAmount': p.discountAmount,
            'invoiceNo': p.invoiceNo,
            'date': p.date != null ? Timestamp.fromDate(p.date!) : null,
            'purchaseCount': p.purchaseCount,
          }).toList(),
        });
        batchCount++;

        if (batchCount >= 450) {
          await batch.commit();
          batchCount = 0;
        }
      }

      if (batchCount > 0) {
        await batch.commit();
      }

      return {
        'success': true,
        'customersCount': memoryMap.length,
        'productsCount': totalProductsLearned,
      };
    } catch (e) {
      debugPrint('Error syncing customer product memory: $e');
      return {
        'success': false,
        'error': e.toString(),
      };
    }
  }

  /// Retrieves all distinct products previously purchased by a specific customer,
  /// ordered by recency, with their latest price, discount, and frequency.
  Future<List<CustomerProductHistory>> getCustomerProductHistory({
    required String customerName,
    String? customerId,
    String? aliasName,
  }) async {
    final results = <String, CustomerProductHistory>{};
    try {
      final cleanCustId = (customerId ?? '').trim();
      final cleanCust = customerName.trim().toLowerCase();
      final cleanAlias = (aliasName ?? '').trim().toLowerCase();

      // 1. Check pre-compiled 'customer_product_memory' collection
      if (cleanCustId.isNotEmpty) {
        final memDoc = await _db.collection('customer_product_memory').doc(cleanCustId).get();
        if (memDoc.exists && memDoc.data()?['products'] != null) {
          final prodsRaw = memDoc.data()!['products'] as List<dynamic>;
          for (var item in prodsRaw) {
            if (item is Map<String, dynamic>) {
              final pId = (item['productId'] ?? '').toString();
              final pName = (item['productName'] ?? '').toString();
              final key = pId.isNotEmpty ? pId.toLowerCase() : pName.toLowerCase();
              results[key] = CustomerProductHistory(
                productId: pId,
                productName: pName,
                price: (item['price'] ?? 0.0).toDouble(),
                discountPercent: (item['discountPercent'] ?? 0.0).toDouble(),
                discountAmount: (item['discountAmount'] ?? 0.0).toDouble(),
                invoiceNo: (item['invoiceNo'] ?? '').toString(),
                date: item['date'] != null && item['date'] is Timestamp ? (item['date'] as Timestamp).toDate() : null,
                purchaseCount: (item['purchaseCount'] ?? 1) as int,
              );
            }
          }
          if (results.isNotEmpty) return results.values.toList();
        }

        // Also check memory documents where customerId field matches (if doc.id was different)
        final memSnap = await _db.collection('customer_product_memory').get();
        for (var d in memSnap.docs) {
          final mData = d.data();
          final mCustId = (mData['customerId'] ?? '').toString().toLowerCase().trim();
          if (mCustId == cleanCustId.toLowerCase() || mCustId.replaceAll('g', '') == cleanCustId.toLowerCase().replaceAll('g', '')) {
            if (mData['products'] != null) {
              final prodsRaw = mData['products'] as List<dynamic>;
              for (var item in prodsRaw) {
                if (item is Map<String, dynamic>) {
                  final pId = (item['productId'] ?? '').toString();
                  final pName = (item['productName'] ?? '').toString();
                  final key = pId.isNotEmpty ? pId.toLowerCase() : pName.toLowerCase();
                  results[key] = CustomerProductHistory(
                    productId: pId,
                    productName: pName,
                    price: (item['price'] ?? 0.0).toDouble(),
                    discountPercent: (item['discountPercent'] ?? 0.0).toDouble(),
                    discountAmount: (item['discountAmount'] ?? 0.0).toDouble(),
                    invoiceNo: (item['invoiceNo'] ?? '').toString(),
                    date: item['date'] != null && item['date'] is Timestamp ? (item['date'] as Timestamp).toDate() : null,
                    purchaseCount: (item['purchaseCount'] ?? 1) as int,
                  );
                }
              }
              if (results.isNotEmpty) return results.values.toList();
            }
          }
        }
      } else {
        // Customer has NO ID yet (unregistered / raw chat name).
        // Require EXACT match on name or alias (minimum 3 characters, NEVER substring contains on empty strings!)
        if (cleanAlias.length >= 3 || cleanCust.length >= 3) {
          final memSnap = await _db.collection('customer_product_memory').get();
          for (var d in memSnap.docs) {
            final mData = d.data();
            final mName = (mData['customerName'] ?? '').toString().trim().toLowerCase();
            final mAlias = (mData['aliasName'] ?? '').toString().trim().toLowerCase();

            bool isMatch = false;
            if (cleanAlias.length >= 3 && mAlias.isNotEmpty && cleanAlias == mAlias) {
              isMatch = true;
            } else if (cleanCust.length >= 3 && mName.isNotEmpty && cleanCust == mName) {
              isMatch = true;
            }

            if (isMatch && mData['products'] != null) {
              final prodsRaw = mData['products'] as List<dynamic>;
              for (var item in prodsRaw) {
                if (item is Map<String, dynamic>) {
                  final pId = (item['productId'] ?? '').toString();
                  final pName = (item['productName'] ?? '').toString();
                  final key = pId.isNotEmpty ? pId.toLowerCase() : pName.toLowerCase();
                  results[key] = CustomerProductHistory(
                    productId: pId,
                    productName: pName,
                    price: (item['price'] ?? 0.0).toDouble(),
                    discountPercent: (item['discountPercent'] ?? 0.0).toDouble(),
                    discountAmount: (item['discountAmount'] ?? 0.0).toDouble(),
                    invoiceNo: (item['invoiceNo'] ?? '').toString(),
                    date: item['date'] != null && item['date'] is Timestamp ? (item['date'] as Timestamp).toDate() : null,
                    purchaseCount: (item['purchaseCount'] ?? 1) as int,
                  );
                }
              }
              if (results.isNotEmpty) return results.values.toList();
            }
          }
        }
      }

      // 2. Fallback: Live Scan from transactions with strict customer matching
      final snap = await _db.collection('transactions').get();
      final prodSnap = await _db.collection('products').get();
      final masterProducts = prodSnap.docs
          .map((d) => Product.fromMap(d.data(), d.id))
          .toList();

      DateTime extractDate(Map<String, dynamic> data) {
        if (data['date'] is Timestamp) return (data['date'] as Timestamp).toDate();
        if (data['createdAt'] is Timestamp) return (data['createdAt'] as Timestamp).toDate();
        if (data['date'] is String) {
          try {
            return DateFormat('dd-MM-yyyy').parse(data['date'] as String);
          } catch (_) {}
          try {
            return DateTime.parse(data['date'] as String);
          } catch (_) {}
        }
        return DateTime(2000);
      }

      final sortedDocs = List<QueryDocumentSnapshot<Map<String, dynamic>>>.from(snap.docs)
        ..sort((a, b) {
          final dateA = extractDate(a.data());
          final dateB = extractDate(b.data());
          final dateComp = dateB.compareTo(dateA);
          if (dateComp != 0) return dateComp;

          final invA = int.tryParse((a.data()['invoiceNo'] ?? '').toString()) ?? 0;
          final invB = int.tryParse((b.data()['invoiceNo'] ?? '').toString()) ?? 0;
          return invB.compareTo(invA);
        });

      for (var doc in sortedDocs) {
        final data = doc.data();
        final docCustId = (data['customerId'] ?? '').toString().trim().toLowerCase();
        final cName = (data['customerName'] ?? '').toString().trim().toLowerCase();
        final cAlias = (data['aliasName'] ?? '').toString().trim().toLowerCase();

        bool matchCust = false;
        if (cleanCustId.isNotEmpty) {
          // If customer has an ID, ONLY match transactions with this exact ID!
          // Or if transaction has no ID recorded, allow EXACT full name match (min 4 chars)
          if (docCustId.isNotEmpty) {
            matchCust = (docCustId == cleanCustId.toLowerCase() || docCustId.replaceAll('g', '') == cleanCustId.toLowerCase().replaceAll('g', ''));
          } else if (cleanCust.length >= 4 && cName.isNotEmpty && (cName == cleanCust || cAlias == cleanCust)) {
            matchCust = true;
          }
        } else {
          // Unregistered customer: require EXACT match on name or alias (min 3 chars, NEVER substring contains)
          if (cleanCust.length >= 3 && cName.isNotEmpty && cName == cleanCust) {
            matchCust = true;
          } else if (cleanAlias.length >= 3 && cAlias.isNotEmpty && cAlias == cleanAlias) {
            matchCust = true;
          }
        }

        if (matchCust) {
          final itemsRaw = data['items'] as List<dynamic>? ?? [];
          for (var itemMap in itemsRaw) {
            if (itemMap is Map<String, dynamic>) {
              final pId = (itemMap['productId'] ?? '').toString().trim();
              final pName = (itemMap['productName'] ?? '').toString().trim();
              final itemPrice = (itemMap['price'] ?? 0.0).toDouble();
              final isBonus = itemMap['isBonus'] == true || pName.toLowerCase().contains('(bonus)');

              if (itemPrice <= 0 || isBonus || pName.isEmpty) continue;

              Product? matchedProd;
              if (pId.isNotEmpty) {
                matchedProd = masterProducts.firstWhere(
                  (p) => p.id.toLowerCase() == pId.toLowerCase() ||
                      p.kodeInduk.toLowerCase() == pId.toLowerCase() ||
                      p.name.toLowerCase() == pId.toLowerCase(),
                  orElse: () => Product(id: '', name: '', price: 0, stock: 0, isiKarton: 1, sizeGrams: 0),
                );
                if (matchedProd.id.isEmpty) matchedProd = null;
              }

              if (matchedProd == null && pName.isNotEmpty) {
                matchedProd = masterProducts.firstWhere(
                  (p) => p.name.toLowerCase() == pName.toLowerCase() ||
                      p.id.toLowerCase() == pName.toLowerCase(),
                  orElse: () => Product(id: '', name: '', price: 0, stock: 0, isiKarton: 1, sizeGrams: 0),
                );
                if (matchedProd.id.isEmpty) matchedProd = null;
              }

              final canonicalId = matchedProd != null && matchedProd.id.isNotEmpty ? matchedProd.id : pId;
              final canonicalName = matchedProd != null && matchedProd.name.isNotEmpty ? matchedProd.name : pName;
              final key = canonicalId.isNotEmpty ? canonicalId.toLowerCase() : canonicalName.toLowerCase();

              if (!results.containsKey(key)) {
                results[key] = CustomerProductHistory(
                  productId: canonicalId,
                  productName: canonicalName,
                  price: itemPrice,
                  discountPercent: (itemMap['discountPercent'] ?? 0.0).toDouble(),
                  discountAmount: (itemMap['discountAmount'] ?? 0.0).toDouble(),
                  invoiceNo: (data['invoiceNo'] ?? '').toString(),
                  date: extractDate(data),
                  purchaseCount: 1,
                );
              } else {
                final existing = results[key]!;
                results[key] = CustomerProductHistory(
                  productId: existing.productId,
                  productName: existing.productName,
                  price: existing.price,
                  discountPercent: existing.discountPercent,
                  discountAmount: existing.discountAmount,
                  invoiceNo: existing.invoiceNo,
                  date: existing.date,
                  purchaseCount: existing.purchaseCount + 1,
                );
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Error getting customer product history: $e');
    }
    return results.values.toList();
  }

  // ==========================================
  // WHATSAPP GATEWAY & INCOMING PO CHATS (DEV ONLY)
  // ==========================================

  /// Stream status of WhatsApp Multi-Device Gateway
  Stream<WaGatewaySession> streamWaGatewaySession() {
    return _db.collection('wa_bot_session').doc('gateway').snapshots().map((snap) {
      if (!snap.exists) return WaGatewaySession(status: 'DISCONNECTED');
      return WaGatewaySession.fromMap(snap.data());
    });
  }

  /// Send command to WhatsApp Gateway microservice (e.g. 'RESTART', 'LOGOUT')
  Future<void> sendWaGatewayCommand(String command) async {
    await _db.collection('wa_bot_session').doc('gateway_command').set({
      'command': command,
      'timestamp': FieldValue.serverTimestamp(),
      'executed': false,
    });
  }

  /// Stream daftar node perangkat yang aktif/siaga di cluster WA Gateway
  Stream<List<WaGatewayNode>> streamWaGatewayNodes() {
    return _db.collection('wa_gateway_nodes').snapshots().map((snap) {
      final list = snap.docs
          .map((d) => WaGatewayNode.fromMap(d.data(), d.id))
          .where((node) => node.isAlive)
          .toList();
      list.sort((a, b) => (b.lastHeartbeat ?? DateTime(0)).compareTo(a.lastHeartbeat ?? DateTime(0)));
      return list;
    });
  }

  /// Kirim sinyal pengalihan gateway ke perangkat spesifik
  Future<void> sendWaGatewaySwitchTarget({
    required String targetInstanceId,
    String? targetDeviceName,
  }) async {
    await _db.collection('wa_bot_session').doc('gateway_command').set({
      'command': 'SWITCH_TO',
      'targetInstanceId': targetInstanceId,
      'targetDeviceName': targetDeviceName,
      'timestamp': FieldValue.serverTimestamp(),
      'executed': false,
    });
  }

  /// Stream incoming WhatsApp chats
  Stream<List<IncomingPoChat>> streamIncomingPoChats({int limit = 50}) {
    return _db
        .collection('incoming_po_chats')
        .orderBy('receivedAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) => snap.docs.map((d) => IncomingPoChat.fromMap(d.data(), d.id)).toList());
  }

  /// Stream incoming WhatsApp chats for a specific whitelisted sender phone
  Stream<List<IncomingPoChat>> streamIncomingPoChatsByPhone(String senderPhone, {int limit = 50}) {
    final digits = senderPhone.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return streamIncomingPoChats(limit: limit);

    final variants = <String>{digits};
    if (digits.startsWith('62') && digits.length > 2) {
      variants.add('0${digits.substring(2)}');
      variants.add('+$digits');
    } else if (digits.startsWith('0') && digits.length > 1) {
      variants.add('62${digits.substring(1)}');
      variants.add('+62${digits.substring(1)}');
    }

    return _db
        .collection('incoming_po_chats')
        .where('senderPhone', whereIn: variants.take(10).toList())
        .snapshots()
        .map((snap) {
      final list = snap.docs.map((d) => IncomingPoChat.fromMap(d.data(), d.id)).toList();
      list.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
      return list.length > limit ? list.sublist(0, limit) : list;
    });
  }

  /// Safely delete a Firebase Storage file from `payment_receipts/` or `receipts/`
  /// ONLY if it is no longer referenced by any transaction, receivable, or active inbox chat.
  Future<void> deleteStorageUrlIfUnused(String? url, {String? excludeInboxDocId}) async {
    if (url == null || url.trim().isEmpty) return;
    if (!url.contains('firebasestorage.googleapis.com') &&
        !url.contains('payment_receipts/') &&
        !url.contains('receipts/')) {
      return;
    }

    String? storagePath;
    final match = RegExp(r'/o/([^?]+)').firstMatch(url);
    if (match != null && match.group(1) != null) {
      storagePath = Uri.decodeComponent(match.group(1)!);
    }
    if (storagePath == null ||
        (!storagePath.startsWith('payment_receipts/') && !storagePath.startsWith('receipts/'))) {
      return; // Safety: never touch customers/ktp/ or other folders
    }

    try {
      // 1. Check transactions
      final trSnap = await _db
          .collection('transactions')
          .where('transferReceiptUrl', isEqualTo: url)
          .limit(1)
          .get();
      if (trSnap.docs.isNotEmpty) return;

      // 2. Check receivables
      final recSnap1 = await _db
          .collection('receivables')
          .where('latestReceiptUrl', isEqualTo: url)
          .limit(1)
          .get();
      if (recSnap1.docs.isNotEmpty) return;

      final recSnap2 = await _db
          .collection('receivables')
          .where('transferReceiptUrl', isEqualTo: url)
          .limit(1)
          .get();
      if (recSnap2.docs.isNotEmpty) return;

      // 3. Check active (non-dismissed) incoming_po_chats
      final inboxSnap = await _db
          .collection('incoming_po_chats')
          .where('imageUrl', isEqualTo: url)
          .get();
      for (final d in inboxSnap.docs) {
        if (d.id == excludeInboxDocId) continue;
        final st = (d.data()['status'] ?? '').toString().toLowerCase();
        if (st != 'dismissed') return;
      }

      await _storage.ref(storagePath).delete();
      debugPrint('[STORAGE CLEANUP] 🗑️ Deleted unused Storage file: $storagePath');
    } catch (e) {
      debugPrint('[STORAGE CLEANUP NOTICE] $e');
    }
  }

  /// Update status of incoming chat ('pending', 'processed', 'dismissed')
  Future<void> updateIncomingPoChatStatus(String id, String status) async {
    String? imgUrl;
    String? quotedUrl;
    if (status == 'dismissed') {
      try {
        final doc = await _db.collection('incoming_po_chats').doc(id).get();
        if (doc.exists) {
          imgUrl = doc.data()?['imageUrl']?.toString();
          quotedUrl = doc.data()?['quotedImageUrl']?.toString();
        }
      } catch (_) {}
    }

    await _db.collection('incoming_po_chats').doc(id).update({
      'status': status,
      'processedAt': FieldValue.serverTimestamp(),
    });

    if (status == 'dismissed') {
      await deleteStorageUrlIfUnused(imgUrl, excludeInboxDocId: id);
      await deleteStorageUrlIfUnused(quotedUrl, excludeInboxDocId: id);
    }
  }

  /// Delete an incoming chat document
  Future<void> deleteIncomingPoChat(String id) async {
    String? imgUrl;
    String? quotedUrl;
    try {
      final doc = await _db.collection('incoming_po_chats').doc(id).get();
      if (doc.exists) {
        imgUrl = doc.data()?['imageUrl']?.toString();
        quotedUrl = doc.data()?['quotedImageUrl']?.toString();
      }
    } catch (_) {}

    await _db.collection('incoming_po_chats').doc(id).delete();
    await deleteStorageUrlIfUnused(imgUrl, excludeInboxDocId: id);
    await deleteStorageUrlIfUnused(quotedUrl, excludeInboxDocId: id);
  }

  /// Add incoming chat (for simulation or gateway injection)
  Future<String> addIncomingPoChat(IncomingPoChat chat) async {
    final docRef = await _db.collection('incoming_po_chats').add(chat.toMap());
    await _db.collection('incoming_wa_orders').doc(docRef.id).set(chat.toMap());
    return docRef.id;
  }

  /// Stream Auto-PO & Whitelist settings
  Stream<WaAutoPoSettings> streamWaAutoPoSettings() {
    return _db.collection('app_settings').doc('wa_auto_po_settings').snapshots().map((snap) {
      if (!snap.exists) return WaAutoPoSettings(strictWhitelistOnly: true, autoPoEnabled: false);
      return WaAutoPoSettings.fromMap(snap.data());
    });
  }

  /// Save Auto-PO & Whitelist settings
  Future<void> saveWaAutoPoSettings(WaAutoPoSettings settings) async {
    final map = settings.toMap();
    await _db.collection('app_settings').doc('wa_auto_po_settings').set(map, SetOptions(merge: true));
    await _db.collection('wa_bot_session').doc('settings').set(map, SetOptions(merge: true));
  }

}




class _KodeIndukResolver {
  final Map<String, List<DocumentReference<Map<String, dynamic>>>> kodeIndukToRefs = {};
  final Map<String, String> productIdToKodeInduk = {};
  final Map<String, String> productNameToKodeInduk = {};

  static Future<_KodeIndukResolver> create(FirebaseFirestore db) async {
    final resolver = _KodeIndukResolver();
    final allProdsQuery = await db.collection('products').get();

    for (var d in allProdsQuery.docs) {
      final docId = d.id.trim();
      final data = d.data();
      final name = (data['name'] ?? '').toString().trim();
      final rawKodeInduk = (data['kodeInduk'] ?? '').toString().trim();
      final kodeInduk = rawKodeInduk.isNotEmpty ? rawKodeInduk : docId;

      if (docId.isNotEmpty) {
        resolver.productIdToKodeInduk[docId.toLowerCase()] = kodeInduk;
      }
      if (name.isNotEmpty) {
        resolver.productNameToKodeInduk[name.toLowerCase()] = kodeInduk;
      }

      resolver.kodeIndukToRefs.putIfAbsent(kodeInduk, () => []).add(d.reference);
    }
    return resolver;
  }

  String resolveKodeInduk(String productId, String productName) {
    final cleanId = productId.trim().toLowerCase();
    final cleanName = productName.trim().toLowerCase();

    if (cleanId.isNotEmpty && productIdToKodeInduk.containsKey(cleanId)) {
      return productIdToKodeInduk[cleanId]!;
    }
    if (cleanName.isNotEmpty && productNameToKodeInduk.containsKey(cleanName)) {
      return productNameToKodeInduk[cleanName]!;
    }
    return productId.trim().isNotEmpty ? productId.trim() : productName.trim();
  }

  List<DocumentReference<Map<String, dynamic>>> getRefsForKodeInduk(String kodeInduk) {
    return kodeIndukToRefs[kodeInduk] ?? [];
  }
}
