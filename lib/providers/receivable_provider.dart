import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/receivable.dart';
import '../services/firebase_service.dart';

class ReceivableProvider with ChangeNotifier {
  final FirebaseService _dbService = FirebaseService();
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  List<Receivable> _receivables = [];
  bool _isLoading = true;
  String? _error;
  StreamSubscription? _subscription;
  StreamSubscription? _authSubscription;

  List<Receivable> get receivables => _receivables;
  bool get isLoading => _isLoading;
  String? get error => _error;

  double get totalUnpaid {
    return _receivables
        .where((r) => !r.isLunas && !r.isLocked)
        .fold(0.0, (acc, r) => acc + r.remainingAmount);
  }

  double get totalPaid {
    return _receivables
        .where((r) => !r.isLocked)
        .fold(0.0, (acc, r) => acc + r.effectivePaidAmount);
  }

  ReceivableProvider() {
    _authSubscription = _auth.authStateChanges().listen((user) {
      _subscription?.cancel();
      if (user != null) {
        _isLoading = true;
        notifyListeners();
        _subscription = _dbService.streamReceivables().listen((list) {
          _receivables = list;
          _isLoading = false;
          notifyListeners();
        }, onError: (error) {
          debugPrint("Receivable stream error: $error");
          _error = error.toString();
          _isLoading = false;
          notifyListeners();
        });
      } else {
        _receivables = [];
        _isLoading = false;
        notifyListeners();
      }
    });
  }

  Future<void> fetchReceivables() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final snapshot = await _db
          .collection('receivables')
          .get();

      final list = snapshot.docs
          .map((doc) => Receivable.fromFirestore(doc))
          .toList();
      list.sort((a, b) {
        if (a.tglKirim == null && b.tglKirim == null) return 0;
        if (a.tglKirim == null) return 1;
        if (b.tglKirim == null) return -1;
        return a.tglKirim!.compareTo(b.tglKirim!);
      });
      _receivables = list;
    } catch (e) {
      _error = e.toString();
      debugPrint("Error fetching receivables: $e");
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> addReceivable(Receivable item) async {
    try {
      final docRef = await _db.collection('receivables').add(item.toFirestore());
      final newItem = item.copyWith(id: docRef.id);
      _receivables.insert(0, newItem);
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      debugPrint("Error adding receivable: $e");
      notifyListeners();
      return false;
    }
  }

  Future<bool> recordPayment({
    required String receivableId,
    required String noInvoice,
    required double paymentAmount,
    required DateTime paymentDate,
    String note = '',
    String paymentMethod = 'Transfer',
    String? receiptUrl,
    double overpaymentToDeposit = 0.0,
    String? customerId,
  }) async {
    try {
      final index = _receivables.indexWhere((r) => r.id == receivableId);
      if (index == -1) return false;
      final current = _receivables[index];

      final newPayment = PaymentRecord(
        id: 'pay_${DateTime.now().millisecondsSinceEpoch}',
        amount: paymentAmount,
        date: paymentDate,
        note: note,
        paymentMethod: paymentMethod,
        receiptUrl: receiptUrl,
        createdAt: DateTime.now(),
      );

      final updatedPayments = List<PaymentRecord>.from(current.payments)..add(newPayment);
      final newPaidAmount = current.effectivePaidAmount + paymentAmount;
      final bool willBeLunas = newPaidAmount >= (current.effectiveNominal - 1.0);

      // 1. Update receivables in Firestore
      await _db.collection('receivables').doc(receivableId).update({
        'paidAmount': newPaidAmount,
        'isLunas': willBeLunas,
        'payments': updatedPayments.map((p) => p.toMap()).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      // 2. If overpayment to deposit, update customer's depositBalance
      if (overpaymentToDeposit > 0 && customerId != null && customerId.isNotEmpty) {
        await _db.collection('customers').doc(customerId).update({
          'depositBalance': FieldValue.increment(overpaymentToDeposit),
        });
      }

      // 3. Update local state
      _receivables[index] = current.copyWith(
        paidAmount: newPaidAmount,
        isLunas: willBeLunas,
        payments: updatedPayments,
      );
      notifyListeners();

      // 4. Sync to transactions collection in Firestore
      final trStatus = willBeLunas
          ? 'PAID'
          : (newPaidAmount > 0 ? 'PARTIAL' : 'UNPAID');
      final double remainingAfter =
          (current.effectiveNominal - newPaidAmount).clamp(0.0, double.infinity);
      await _syncTransactionPaymentFields(
        noInvoice: noInvoice,
        buildUpdate: (existing) {
          final existingDetails = existing?['transferBankDetails'];
          final Map<String, dynamic> updatedDetails = existingDetails is Map
              ? Map<String, dynamic>.from(existingDetails)
              : <String, dynamic>{};
          updatedDetails['amount'] = paymentAmount;
          updatedDetails['totalPaid'] = newPaidAmount;
          updatedDetails['isPartial'] = !willBeLunas;
          updatedDetails['remaining'] = willBeLunas ? 0.0 : remainingAfter;
          updatedDetails['totalTagihan'] = current.effectiveNominal;
          updatedDetails['transferDate'] = paymentDate.toIso8601String();
          if ((updatedDetails['bank'] ?? '').toString().trim().isEmpty) {
            updatedDetails['bank'] = paymentMethod;
          }
          return {
            'statusTransfer': trStatus,
            'transferDate': willBeLunas ? Timestamp.fromDate(paymentDate) : null,
            if (receiptUrl != null && receiptUrl.isNotEmpty) 'transferReceiptUrl': receiptUrl,
            'transferBankDetails': newPaidAmount > 0 ? updatedDetails : FieldValue.delete(),
          };
        },
      );

      return true;
    } catch (e) {
      _error = e.toString();
      debugPrint("Error recordPayment: $e");
      notifyListeners();
      return false;
    }
  }

  /// Menautkan atau memperbarui foto bukti transfer pada faktur piutang (bisa spesifik per cicilan via paymentId)
  Future<bool> attachReceiptToReceivable({
    required String receivableId,
    required String noInvoice,
    required String receiptUrl,
    String? paymentId,
  }) async {
    try {
      final index = _receivables.indexWhere((r) => r.id == receivableId);
      if (index == -1) return false;
      final current = _receivables[index];

      List<PaymentRecord> updatedPayments = List<PaymentRecord>.from(current.payments);
      if (updatedPayments.isNotEmpty) {
        int targetIdx = -1;
        if (paymentId != null && paymentId.isNotEmpty) {
          targetIdx = updatedPayments.indexWhere((p) => p.id == paymentId);
        }
        if (targetIdx == -1) {
          targetIdx = updatedPayments.lastIndexWhere((p) => p.receiptUrl == null || p.receiptUrl!.isEmpty);
          if (targetIdx == -1) targetIdx = updatedPayments.length - 1;
        }

        final target = updatedPayments[targetIdx];
        updatedPayments[targetIdx] = PaymentRecord(
          id: target.id,
          amount: target.amount,
          date: target.date,
          note: target.note,
          paymentMethod: target.paymentMethod,
          receiptUrl: receiptUrl,
          createdAt: target.createdAt,
        );
      } else {
        updatedPayments.add(PaymentRecord(
          id: 'pay_receipt_${DateTime.now().millisecondsSinceEpoch}',
          amount: current.effectivePaidAmount > 0 ? current.effectivePaidAmount : current.effectiveNominal,
          date: current.tglKirim ?? DateTime.now(),
          note: 'Lampiran Bukti Transfer Susulan',
          paymentMethod: 'Transfer',
          receiptUrl: receiptUrl,
          createdAt: DateTime.now(),
        ));
      }

      await _db.collection('receivables').doc(receivableId).update({
        'latestReceiptUrl': receiptUrl,
        'transferReceiptUrl': receiptUrl,
        'payments': updatedPayments.map((p) => p.toMap()).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      _receivables[index] = current.copyWith(
        payments: updatedPayments,
        directReceiptUrl: receiptUrl,
      );
      notifyListeners();

      // Sinkronisasi ke koleksi transactions
      final invClean = noInvoice.replaceAll('#', '').trim();
      try {
        final trDoc = await _db.collection('transactions').doc(invClean).get();
        if (trDoc.exists) {
          await trDoc.reference.update({
            'transferReceiptUrl': receiptUrl,
            'receiptUrl': receiptUrl,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } else {
          final trSnap = await _db.collection('transactions').where('invoiceNo', isEqualTo: invClean).limit(1).get();
          if (trSnap.docs.isNotEmpty) {
            await trSnap.docs.first.reference.update({
              'transferReceiptUrl': receiptUrl,
              'receiptUrl': receiptUrl,
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
        }
      } catch (txErr) {
        debugPrint('Sync receipt to transactions notice: $txErr');
      }

      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      debugPrint("Error attachReceiptToReceivable: $e");
      notifyListeners();
      return false;
    }
  }

  /// Menghapus foto bukti transfer dari cicilan tertentu tanpa menghapus nominal pembayaran
  Future<bool> removeReceiptFromPayment({
    required String receivableId,
    required String noInvoice,
    required String paymentId,
  }) async {
    try {
      final index = _receivables.indexWhere((r) => r.id == receivableId);
      if (index == -1) return false;
      final current = _receivables[index];

      final pIdx = current.payments.indexWhere((p) => p.id == paymentId);
      if (pIdx == -1) return false;

      final updatedPayments = List<PaymentRecord>.from(current.payments);
      final target = updatedPayments[pIdx];
      final removedUrl = target.receiptUrl;
      updatedPayments[pIdx] = PaymentRecord(
        id: target.id,
        amount: target.amount,
        date: target.date,
        note: target.note,
        paymentMethod: target.paymentMethod,
        receiptUrl: null,
        createdAt: target.createdAt,
      );

      String? remainingLatest;
      for (final p in updatedPayments.reversed) {
        if (p.receiptUrl != null && p.receiptUrl!.isNotEmpty) {
          remainingLatest = p.receiptUrl;
          break;
        }
      }

      await _db.collection('receivables').doc(receivableId).update({
        'latestReceiptUrl': remainingLatest,
        'transferReceiptUrl': remainingLatest,
        'payments': updatedPayments.map((p) => p.toMap()).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      _receivables[index] = current.copyWith(
        payments: updatedPayments,
        directReceiptUrl: remainingLatest,
      );
      notifyListeners();
      await FirebaseService().deleteStorageUrlIfUnused(removedUrl);
      return true;
    } catch (e) {
      _error = e.toString();
      debugPrint("Error removeReceiptFromPayment: $e");
      notifyListeners();
      return false;
    }
  }

  Future<bool> deletePaymentRecord({
    required String receivableId,
    required String noInvoice,
    required String paymentId,
  }) async {
    try {
      final index = _receivables.indexWhere((r) => r.id == receivableId);
      if (index == -1) return false;
      final current = _receivables[index];

      final deletedUrls = current.payments
          .where((p) => p.id == paymentId && p.receiptUrl != null && p.receiptUrl!.isNotEmpty)
          .map((p) => p.receiptUrl!)
          .toList();
      final updatedPayments = current.payments.where((p) => p.id != paymentId).toList();
      final newPaidAmount = updatedPayments.fold(0.0, (acc, p) => acc + p.amount);
      final bool willBeLunas = newPaidAmount >= (current.effectiveNominal - 1.0) && newPaidAmount > 0;

      String? remainingLatest;
      for (final p in updatedPayments.reversed) {
        if (p.receiptUrl != null && p.receiptUrl!.isNotEmpty) {
          remainingLatest = p.receiptUrl;
          break;
        }
      }

      await _db.collection('receivables').doc(receivableId).update({
        'paidAmount': newPaidAmount,
        'isLunas': willBeLunas,
        'latestReceiptUrl': remainingLatest,
        'transferReceiptUrl': remainingLatest,
        'payments': updatedPayments.map((p) => p.toMap()).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      _receivables[index] = current.copyWith(
        paidAmount: newPaidAmount,
        isLunas: willBeLunas,
        payments: updatedPayments,
        directReceiptUrl: remainingLatest,
      );
      notifyListeners();

      final trStatus = willBeLunas
          ? 'PAID'
          : (newPaidAmount > 0 ? 'PARTIAL' : 'UNPAID');
      final double remainingAfter =
          (current.effectiveNominal - newPaidAmount).clamp(0.0, double.infinity);
      await _syncTransactionPaymentFields(
        noInvoice: noInvoice,
        buildUpdate: (existing) {
          if (newPaidAmount <= 0) {
            return {
              'statusTransfer': 'UNPAID',
              'transferDate': null,
              'transferReceiptUrl': null,
              'transferBankDetails': FieldValue.delete(),
            };
          }
          final existingDetails = existing?['transferBankDetails'];
          final Map<String, dynamic> updatedDetails = existingDetails is Map
              ? Map<String, dynamic>.from(existingDetails)
              : <String, dynamic>{};
          updatedDetails['totalPaid'] = newPaidAmount;
          updatedDetails['isPartial'] = !willBeLunas;
          updatedDetails['remaining'] = willBeLunas ? 0.0 : remainingAfter;
          updatedDetails['totalTagihan'] = current.effectiveNominal;
          if (updatedPayments.isNotEmpty) {
            updatedDetails['amount'] = updatedPayments.last.amount;
          }
          return {
            'statusTransfer': trStatus,
            'transferDate': willBeLunas ? Timestamp.fromDate(DateTime.now()) : null,
            if (!willBeLunas) 'transferReceiptUrl': remainingLatest,
            'transferBankDetails': updatedDetails,
          };
        },
      );

      for (final url in deletedUrls) {
        await FirebaseService().deleteStorageUrlIfUnused(url);
      }

      return true;
    } catch (e) {
      _error = e.toString();
      debugPrint("Error deletePaymentRecord: $e");
      notifyListeners();
      return false;
    }
  }

  Future<bool> markLunasWithDate(String id, String noInvoice, bool isLunas, DateTime? transferDate) async {
    try {
      final index = _receivables.indexWhere((r) => r.id == id);
      double newPaid = 0.0;
      List<PaymentRecord> newPayments = [];

      final List<String> urlsToCleanup = [];
      if (index != -1) {
        final current = _receivables[index];
        if (!isLunas) {
          for (final p in current.payments) {
            if (p.receiptUrl != null && p.receiptUrl!.isNotEmpty) {
              urlsToCleanup.add(p.receiptUrl!);
            }
          }
          if (current.directReceiptUrl != null && current.directReceiptUrl!.isNotEmpty) {
            urlsToCleanup.add(current.directReceiptUrl!);
          }
        }
        if (isLunas) {
          newPaid = current.effectiveNominal;
          newPayments = List<PaymentRecord>.from(current.payments);
          if (newPayments.isEmpty) {
            newPayments.add(PaymentRecord(
              id: 'pay_${DateTime.now().millisecondsSinceEpoch}',
              amount: newPaid,
              date: transferDate ?? DateTime.now(),
              note: 'Pelunasan Penuh',
              paymentMethod: 'Transfer',
              createdAt: DateTime.now(),
            ));
          }
        } else {
          newPaid = 0.0;
          newPayments = [];
        }
      }

      // 1. Update receivables in Firestore
      await _db.collection('receivables').doc(id).update({
        'isLunas': isLunas,
        'paidAmount': newPaid,
        'payments': newPayments.map((p) => p.toMap()).toList(),
        if (!isLunas) 'latestReceiptUrl': null,
        if (!isLunas) 'transferReceiptUrl': null,
      });

      // 2. Update local state
      if (index != -1) {
        _receivables[index] = _receivables[index].copyWith(
          isLunas: isLunas,
          paidAmount: newPaid,
          payments: newPayments,
          directReceiptUrl: isLunas ? _receivables[index].directReceiptUrl : null,
        );
        notifyListeners();
      }

      // 3. Sync to transactions collection in Firestore
      final trStatus = isLunas ? 'PAID' : 'UNPAID';
      await _syncTransactionPaymentFields(
        noInvoice: noInvoice,
        beforeUpdate: (data) {
          if (!isLunas) {
            final trUrl = data['transferReceiptUrl']?.toString();
            if (trUrl != null && trUrl.isNotEmpty) urlsToCleanup.add(trUrl);
          }
        },
        buildUpdate: (_) => {
          'statusTransfer': trStatus,
          'transferDate': isLunas ? Timestamp.fromDate(transferDate ?? DateTime.now()) : null,
          if (!isLunas) 'transferReceiptUrl': null,
          if (!isLunas) 'transferBankDetails': FieldValue.delete(),
        },
      );

      if (!isLunas && urlsToCleanup.isNotEmpty) {
        for (final url in urlsToCleanup.toSet()) {
          await FirebaseService().deleteStorageUrlIfUnused(url);
        }
      }

      return true;
    } catch (e) {
      _error = e.toString();
      debugPrint("Error markLunasWithDate: $e");
      notifyListeners();
      return false;
    }
  }

  Future<bool> toggleLunas(String id, bool currentStatus, {DateTime? transferDate}) async {
    final index = _receivables.indexWhere((r) => r.id == id);
    final noInvoice = (index != -1) ? _receivables[index].noInvoice : '';
    return await markLunasWithDate(id, noInvoice, !currentStatus, transferDate);
  }

  Future<bool> deleteReceivable(String id) async {
    try {
      await _db.collection('receivables').doc(id).delete();
      _receivables.removeWhere((r) => r.id == id);
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      debugPrint("Error deleting receivable: $e");
      notifyListeners();
      return false;
    }
  }

  Future<void> _syncTransactionPaymentFields({
    required String noInvoice,
    void Function(Map<String, dynamic> data)? beforeUpdate,
    required Map<String, dynamic> Function(Map<String, dynamic>? existingData) buildUpdate,
  }) async {
    final invClean = noInvoice.replaceAll('#', '').trim();
    if (invClean.isEmpty) return;

    final trDoc = await _db.collection('transactions').doc(invClean).get();
    if (trDoc.exists) {
      final data = trDoc.data() ?? <String, dynamic>{};
      beforeUpdate?.call(data);
      await trDoc.reference.update(buildUpdate(data));
      return;
    }

    final trSnap = await _db
        .collection('transactions')
        .where('invoiceNo', isEqualTo: invClean)
        .limit(1)
        .get();
    if (trSnap.docs.isNotEmpty) {
      final doc = trSnap.docs.first;
      final data = doc.data();
      beforeUpdate?.call(data);
      await doc.reference.update(buildUpdate(data));
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _authSubscription?.cancel();
    super.dispose();
  }
}
