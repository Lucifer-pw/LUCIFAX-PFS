import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/incoming_po_chat.dart';
import '../models/wa_gateway_session.dart';
import '../models/wa_auto_po_settings.dart';
import '../models/ai_knowledge_rule.dart';
import '../models/customer.dart';
import '../models/transaction.dart' as model_tr;
import '../providers/customer_provider.dart';
import '../providers/receivable_provider.dart';
import '../providers/transaction_provider.dart';
import '../providers/product_provider.dart';
import '../services/firebase_service.dart';
import '../services/ai_chat_parser_service.dart';
import '../widgets/ai_chat_order_dialog.dart';
import '../widgets/wa_revision_dialog.dart';
import '../services/ktp_cache_service.dart';
import '../utils/error_sanitizer.dart';

class _InvoiceLinkCandidate {
  final String invoiceNo;
  final String customerName;
  final String? city;
  final double totalAmount;
  final double remainingAmount;
  final bool isUnpaid;
  final DateTime? date;
  final bool isExactMatch;

  _InvoiceLinkCandidate({
    required this.invoiceNo,
    required this.customerName,
    this.city,
    required this.totalAmount,
    required this.remainingAmount,
    required this.isUnpaid,
    this.date,
    this.isExactMatch = false,
  });
}

class WaGatewayView extends StatefulWidget {
  const WaGatewayView({super.key});

  @override
  State<WaGatewayView> createState() => _WaGatewayViewState();
}

class _WaGatewayViewState extends State<WaGatewayView> {
  bool _hidePhoneNumbers = true;

  @override
  void initState() {
    super.initState();
    _loadHidePhonePreference();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        Provider.of<ReceivableProvider>(context, listen: false).fetchReceivables();
      } catch (_) {}
    });
  }

  Future<void> _loadHidePhonePreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _hidePhoneNumbers = prefs.getBool('pref_hide_wa_phone_numbers') ?? true;
        });
      }
    } catch (_) {}
  }

  Future<void> _toggleHidePhoneNumbers() async {
    setState(() {
      _hidePhoneNumbers = !_hidePhoneNumbers;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('pref_hide_wa_phone_numbers', _hidePhoneNumbers);
    } catch (_) {}
  }

  String _maskPhone(String? phone) {
    if (phone == null || phone.isEmpty) return '-';
    if (!_hidePhoneNumbers) return phone;
    String clean = phone.trim();
    bool hasPlus = clean.startsWith('+');
    if (hasPlus) clean = clean.substring(1);
    if (clean.length <= 6) return (hasPlus ? '+' : '') + '••••••';
    final prefix = clean.substring(0, clean.length >= 5 ? 5 : 3);
    final suffix = clean.substring(clean.length - 3);
    return '${hasPlus ? "+" : ""}$prefix•••••$suffix';
  }
  final FirebaseService _firebaseService = FirebaseService();
  final TextEditingController _searchController = TextEditingController();
  String _selectedStatusFilter = 'all'; // 'all', 'pending', 'processed', 'dismissed'
  String? _selectedContactPhone; // null = Semua Kontak Whitelist
  final Set<String> _processingChatIds = {};
  bool _isProcessingBatch = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _openInAiScanner(IncomingPoChat chat) {
    showAiChatOrderDialog(context, initialChatText: chat.messageText);
    if (chat.status == 'pending' || chat.status == 'awaiting_clarification') {
      _firebaseService.updateIncomingPoChatStatus(chat.id, 'processed');
    }
  }

  void _showProcessRevisionDialog(IncomingPoChat chat) {
    final customerProvider = Provider.of<CustomerProvider>(context, listen: false);
    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final txProvider = Provider.of<TransactionProvider>(context, listen: false);

    showProcessRevisionDialog(
      context,
      chat: chat,
      customerProvider: customerProvider,
      productProvider: productProvider,
      txProvider: txProvider,
      firebaseService: _firebaseService,
      onSuccess: (invoiceNo, message) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(message),
              backgroundColor: Colors.teal,
              duration: const Duration(seconds: 4),
            ),
          );
        }
      },
      onMakeNewPo: () {
        _processSingleChatToPo(chat, isAuto: false);
      },
    );
  }

  bool _phonesMatch(String a, String b) {
    final da = a.replaceAll(RegExp(r'\D'), '');
    final db = b.replaceAll(RegExp(r'\D'), '');
    if (da.isEmpty || db.isEmpty) return false;
    if (da == db) return true;
    final normA = da.startsWith('62') ? da.substring(2) : (da.startsWith('0') ? da.substring(1) : da);
    final normB = db.startsWith('62') ? db.substring(2) : (db.startsWith('0') ? db.substring(1) : db);
    if (normA == normB) return true;
    if (normA.length >= 8 && normB.length >= 8) {
      return normA.endsWith(normB) || normB.endsWith(normA);
    }
    return false;
  }

  Future<void> _processSingleChatToPo(IncomingPoChat chat, {bool isAuto = false}) async {
    if (chat.isTransferSlip || chat.messageType == 'TRANSFER_SLIP' || chat.messageType == 'ERP_REPORT' || chat.dismissReason == 'LAPORAN_MASUK_ERP') return;
    if (_isProcessingBatch && !isAuto) return;
    if (_looksLikeAppOrTerminalScreenshot(chat.messageText) ||
        _looksLikeAppOrTerminalScreenshot(chat.caption ?? '')) {
      debugPrint('[AI PARSER SCREENSHOT GUARD] 📵 Chat ${chat.id} terdeteksi sebagai screenshot aplikasi/terminal. Dilewati.');
      if (isAuto) {
        await _firebaseService.updateIncomingPoChatStatus(chat.id, 'dismissed');
        await FirebaseFirestore.instance.collection('incoming_po_chats').doc(chat.id).update({
          'dismissReason': 'SCREENSHOT_APLIKASI_NON_PO',
          'isOrderDetected': false,
        }).catchError((_) {});
      }
      return;
    }

    if (isAuto) {
      try {
        final chatDocRef = FirebaseFirestore.instance.collection('incoming_po_chats').doc(chat.id);
        final claimed = await FirebaseFirestore.instance.runTransaction<bool>((tx) async {
          final snap = await tx.get(chatDocRef);
          if (!snap.exists) return false;
          final data = snap.data() ?? {};
          final status = (data['status'] ?? 'pending').toString().toLowerCase();
          if (status == 'processed' || status == 'dismissed') return false;

          final claimUntil = data['autoClaimUntil'];
          if (claimUntil is Timestamp && claimUntil.toDate().isAfter(DateTime.now())) {
            return false;
          }

          tx.update(chatDocRef, {
            'autoClaimUntil': Timestamp.fromDate(DateTime.now().add(const Duration(seconds: 60))),
          });
          return true;
        });

        if (!claimed) {
          debugPrint('[AUTO-PO CLAIM SKIP] ⏭️ Chat ${chat.id} sudah diklaim atau diproses perangkat lain.');
          return;
        }
      } catch (claimErr) {
        debugPrint('[AUTO-PO CLAIM WARN] $claimErr');
      }
    }

    if (!isAuto) setState(() => _isProcessingBatch = true);

    try {
      final customerProvider = Provider.of<CustomerProvider>(context, listen: false);
      final productProvider = Provider.of<ProductProvider>(context, listen: false);
      final parserService = AiChatParserService(_firebaseService);

      final textLower = chat.messageText.toLowerCase();
      final captionLower = (chat.caption ?? '').toLowerCase();
      final bool isFivaInvoice = textLower.contains('fiva solo food') || textLower.contains('putra fiva') ||
          (textLower.contains('invoice') && textLower.contains('diterima'));
      final bool isErpText = captionLower.contains('msk erp') || captionLower.contains('masuk erp') ||
          textLower.startsWith('msk erp') || textLower.startsWith('masuk erp');

      if (isFivaInvoice || isErpText) {
        final hasOrderVerbs = RegExp(r'\b(order|pesan|krm|kirim)\b').hasMatch(textLower);
        if (!hasOrderVerbs || isFivaInvoice) {
          debugPrint('[AI PARSER] 📄 Chat ini terdeteksi sebagai Laporan/Instruksi Masuk ERP atau Faktur Fisik Fiva. Bukan PO baru.');
          await _firebaseService.updateIncomingPoChatStatus(chat.id, 'dismissed');
          await FirebaseFirestore.instance.collection('incoming_po_chats').doc(chat.id).update({
            'dismissReason': 'LAPORAN_MASUK_ERP',
            'messageType': 'ERP_REPORT',
            'isOrderDetected': false,
          }).catchError((_) {});
          if (!isAuto && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Pesan ini terdeteksi sebagai Laporan/Instruksi Masuk ERP (Bukan PO).'),
                backgroundColor: Colors.purple,
              ),
            );
          }
          return;
        }
      }

      List<AiKnowledgeRule> rulesSnap = [];
      String generalInstructions = '';
      try {
        rulesSnap = await _firebaseService.streamAiKnowledgeRules().first.timeout(const Duration(seconds: 4));
      } catch (_) {
        rulesSnap = [];
      }

      try {
        generalInstructions = await _firebaseService.getAiGeneralInstructions().timeout(const Duration(seconds: 4));
      } catch (_) {
        generalInstructions = '';
      }

      final drafts = await parserService.parseChatOrders(
        rawChat: chat.messageText,
        customers: customerProvider.customers,
        products: productProvider.products,
        rules: rulesSnap,
        generalInstructions: generalInstructions,
        senderPhone: chat.senderPhone,
      );

      // Validate: Must have at least 1 item with qty > 0
      if (drafts.isEmpty || drafts.first.items.isEmpty) {
        // Casual chat / non-order / ERP report
        final reason = (isFivaInvoice || isErpText) ? 'LAPORAN_MASUK_ERP' : 'BUKAN_ORDER';
        final mType = (isFivaInvoice || isErpText) ? 'ERP_REPORT' : chat.messageType;
        await _firebaseService.updateIncomingPoChatStatus(chat.id, 'dismissed');
        await FirebaseFirestore.instance.collection('incoming_po_chats').doc(chat.id).update({
          'dismissReason': reason,
          'messageType': mType,
          'isOrderDetected': false,
        }).catchError((_) {});

        if (!isAuto && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(reason == 'LAPORAN_MASUK_ERP'
                  ? 'Pesan ini terdeteksi sebagai Laporan/Instruksi Masuk ERP (status: DIABAIKAN).'
                  : 'Pesan ini terdeteksi bukan format pesanan (status: DIABAIKAN).'),
              backgroundColor: reason == 'LAPORAN_MASUK_ERP' ? Colors.purple : Colors.orange,
            ),
          );
        }
        return;
      }

      final List<String> createdInvoiceNos = [];
      final List<String> createdStoreNames = [];

      for (int dIdx = 0; dIdx < drafts.length; dIdx++) {
        final draft = drafts[dIdx];
        if (draft.items.isEmpty) continue;

        // Safety Guard: Cegah PO sampah OCR / nomor fax terbaca kuantiti (> 500 Jt atau > 20.000 pcs)
        if (draft.grandTotal > 500000000 || draft.items.any((it) => it.qtyPcs > 20000)) {
          debugPrint('[AI PARSER SAFETY GUARD] ⛔ GrandTotal Rp ${draft.grandTotal} atau kuantiti melebihi batas wajar (> Rp 500 Jt atau > 20.000 pcs). Auto-PO dialihkan ke review.');
          await _firebaseService.updateIncomingPoChatStatus(chat.id, 'review_needed');
          await FirebaseFirestore.instance.collection('incoming_po_chats').doc(chat.id).update({
            'dismissReason': 'KUANTITI_ATAU_TOTAL_DI_LUAR_BATAS_WAJAR',
          }).catchError((_) {});
          if (!isAuto && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('⚠️ Kuantiti atau Grand Total di luar batas wajar (> Rp 500 Jt). Butuh verifikasi manual.'),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }

        // Resolve or Auto-Register Customer for THIS draft
        Customer targetCustomer;
        if (draft.customerId.isNotEmpty) {
          targetCustomer = customerProvider.customers.firstWhere(
            (c) => c.id == draft.customerId,
            orElse: () => Customer(
              id: draft.customerId,
              customerName: draft.customerName,
              aliasName: draft.aliasName,
              address: '',
              city: draft.city,
              province: draft.province,
              country: 'INDONESIA',
              phone: chat.senderPhone,
              ktpNumber: '',
            ),
          );
        } else {
          // Fallback: Check if senderPhone matches any registered customer
          // HANYA jika teks chat tidak menyebut nama toko secara eksplisit (mencegah order atas nama toko lain dibajak nomor pengirim)
          final hasExplicitStoreName = draft.customerName.trim().isNotEmpty &&
              draft.customerName.trim().toLowerCase() != 'pelanggan whatsapp';
          Customer? matchedByPhone;
          if (!hasExplicitStoreName && chat.senderPhone.isNotEmpty) {
            for (var c in customerProvider.customers) {
              if (c.phone.isNotEmpty && _phonesMatch(c.phone, chat.senderPhone)) {
                matchedByPhone = c;
                break;
              }
            }
          }

          if (matchedByPhone != null) {
            targetCustomer = matchedByPhone;
          } else {
            targetCustomer = customerProvider.customers.firstWhere(
              (c) => c.customerName.toLowerCase() == draft.customerName.toLowerCase() ||
                  (c.aliasName.isNotEmpty && c.aliasName.toLowerCase() == draft.customerName.toLowerCase()),
              orElse: () => Customer(
                id: '',
                customerName: draft.customerName,
                aliasName: draft.aliasName,
                address: '',
                city: draft.city.isNotEmpty ? draft.city : 'SEMARANG',
                province: draft.province.isNotEmpty ? draft.province : 'JAWA TENGAH',
                country: 'INDONESIA',
                phone: chat.senderPhone,
                ktpNumber: '',
              ),
            );
          }

          if (targetCustomer.id.isEmpty) {
            final validLetters = targetCustomer.customerName.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').trim();
            if (validLetters.length < 3 || targetCustomer.customerName.contains(r'\')) {
              // Abaikan nama pelanggan tidak valid/sampah OCR
              continue;
            }
            try {
              await customerProvider.saveCustomer(targetCustomer);
            } catch (_) {}
          }
        }

        // Convert items to TransactionItem
        final trItems = draft.items.map((it) {
          return model_tr.TransactionItem(
            productId: it.productId,
            productName: it.productName,
            price: it.price,
            qty: it.qtyPcs,
            discountPercent: it.discountPercent,
            subtotal: it.subtotal,
            sizeGrams: it.sizeGrams,
            isBonus: it.isBonus,
          );
        }).toList();

        // Create Transaction with user specified revised defaults:
        // statusDikirim: 'PENDING', statusTransfer: 'UNPAID', statusERP: ''
        final createdTr = await _firebaseService.createTransaction(
          customerId: targetCustomer.id,
          customerName: targetCustomer.customerName,
          aliasName: targetCustomer.aliasName,
          deliveryDate: DateTime.now(),
          city: targetCustomer.city.isNotEmpty ? targetCustomer.city : 'SEMARANG',
          province: targetCustomer.province.isNotEmpty ? targetCustomer.province : 'JAWA TENGAH',
          country: 'INDONESIA',
          items: trItems,
          grandTotal: draft.grandTotal,
          note: draft.note, // Kept empty unless bonus rule applies (e.g. NOTE : BONUS 1 KARTON...)
          createdBy: 'AI Auto-PO Gateway',
          idempotencyKey: 'wa_${chat.id}_$dIdx',
        );

        createdInvoiceNos.add(createdTr.invoiceNo);
        final displayName = targetCustomer.aliasName.isNotEmpty ? targetCustomer.aliasName : targetCustomer.customerName;
        createdStoreNames.add(displayName);
      }

      if (createdInvoiceNos.isEmpty) {
        return;
      }

      final allInvoicesStr = createdInvoiceNos.join(', ');

      // Update incoming_po_chats document
      await FirebaseFirestore.instance.collection('incoming_po_chats').doc(chat.id).update({
        'status': 'processed',
        'createdInvoiceNo': allInvoicesStr,
        'createdTransactionId': allInvoicesStr,
        'processedAt': FieldValue.serverTimestamp(),
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🎉 ${createdInvoiceNos.length} PO Berhasil Dibuat: ${createdStoreNames.join(' & ')} (Invoice #$allInvoicesStr)'),
            backgroundColor: Colors.teal,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      debugPrint('Error processing auto-PO: $e');
      if (!isAuto && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal membuat PO: ${sanitizeErrorMessage(e)}'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (!isAuto && mounted) setState(() => _isProcessingBatch = false);
    }
  }

  bool _isRevisionChat(String text) {
    if (text.isEmpty) return false;
    return RegExp(r'\b(revisi|susulan|tambahan?|tmbh|ralat|kurangi?|batalin?|ganti)\b', caseSensitive: false).hasMatch(text);
  }

  bool _isBankSlipLike(IncomingPoChat chat) {
    if (chat.isTransferSlip || chat.messageType == 'TRANSFER_SLIP' || chat.messageType == 'TRANSFER_SLIP_REPLY') return true;
    final text = ('${chat.messageText} ${chat.caption ?? ''} ${chat.rawOcrText ?? ''} ${chat.quotedOcrText ?? ''}').toUpperCase();
    return text.contains('SETORAN TUNAI') ||
           text.contains('BUKTI SETORAN') ||
           text.contains('SETOR TUNAI') ||
           text.contains('PENYETOR') ||
           text.contains('TELLER') ||
           text.contains('M-TRANSFER') ||
           text.contains('TRANSFER DANA') ||
           text.contains('TRANSAKSI BERHASIL') ||
           text.contains('BUKTI TRANSAKSI') ||
           text.contains('REKENING PENERIMA') ||
           text.contains('PUTRA FIVA') ||
           text.contains('UTRA FIVA') ||
           text.contains('2306039099') ||
           text.contains('5306039099') ||
           text.contains('SWITCHING CR') ||
           text.contains('SWITCHING') ||
           text.contains('NEW BRI MOB') ||
           text.contains('BI-FAST') ||
           (text.contains('TRF ') && (text.contains('CR') || text.contains('DB'))) ||
           RegExp(r'\b\d{1,3}(?:[.,]\d{3})+\s*(?:CR|DB)\b').hasMatch(text);
  }

  bool _looksLikeAppOrTerminalScreenshot(String raw) {
    final t = raw.toLowerCase();
    if (t.trim().isEmpty) return false;
    if (RegExp(r'detail\s+invoice\s*#?\d+', caseSensitive: false).hasMatch(t) ||
        RegExp(r'(?:erpfivafood|stock\.quant|on\s+hand\s+quantity|available\s+quantity|update\s+quantity|total\s+master\s+barang|catatan\s+kaki\s+stok\s+fisik|riwayat\s+stok\s+fisik|kartu\s+piutang\s+toko|master\s*ba\.{2})', caseSensitive: false).hasMatch(t) ||
        (RegExp(r'\bnmid\s*:', caseSensitive: false).hasMatch(t) && RegExp(r'\b(?:qris|bris|merch)\b', caseSensitive: false).hasMatch(t)) ||
        t.contains('preview skim barang datang') ||
        t.contains('kelola nomor whitelist')) {
      return true;
    }
    const indicators = [
      'detail invoice',
      'daftar barang:',
      'status kirim:',
      'status bayar:',
      'grandtotal karton:',
      'update status kirim',
      'edit transaksi',
      'download pdf',
      'kunci invoice',
      'siapkan ke odoo',
      'cetak / print',
      'harga unit',
      'total karton',
      'master barang',
      'masterba',
      'total master barang',
      'stok tersedia',
      'stok habis',
      'mutasi stok',
      'stok fisik',
      'catatan kaki stok',
      'cari barang / kode',
      'kode induk',
      'isi karton',
      'histori transaksi',
      'nmid:',
      'qris',
      '[autonomous po]',
      '[buffer wa',
      '[settings sync]',
      '[l-w.a.v.i.s',
      'strict filter blocked',
      'role check',
      // Indikator UI Odoo ERP & Browser/Desktop Screenshot
      'erpfivafood',
      'stock.quant',
      'inventory overview',
      'unit of measure',
      'on hand quantity',
      'available quantity',
      'physical locations',
      'partner locations',
      'cv fivafood',
      'fivafood and meat supply',
      'type here to search',
      'ask gemini',
      'view_type=list',
      '[produk lk]',
    ];
    final hits = indicators.where((ind) => t.contains(ind)).length;
    return hits >= 2;
  }

  bool _isSenderOfficeForAutoPo(String senderPhone, WaAutoPoSettings settings) {
    if (settings.whitelistContacts.isEmpty) return true;
    final cleanSender = senderPhone.replaceAll(RegExp(r'\D'), '');
    if (cleanSender.isEmpty) return false;
    for (final c in settings.whitelistContacts) {
      final phone = (c['phone'] ?? '').replaceAll(RegExp(r'\D'), '');
      if (phone.isNotEmpty && _phonesMatch(cleanSender, phone)) {
        final isEnabled = c['enabled'] != 'false';
        final rawRole = (c['role'] ?? 'OFFICE').toUpperCase();
        final isOffice = rawRole != 'GENERAL' && rawRole != 'UMUM';
        return isEnabled && isOffice;
      }
    }
    return false;
  }

  void _checkAndAutoProcess(List<IncomingPoChat> chats, WaAutoPoSettings settings) {
    // 1. Auto-PO untuk pesanan teks (hanya jika autoPoEnabled aktif & pengirim berstatus KANTOR/OFFICE)
    if (settings.autoPoEnabled) {
      for (var chat in chats) {
        if (chat.isTransferSlip || chat.messageType == 'TRANSFER_SLIP' || chat.messageType == 'BARANG_DATANG' || _isBankSlipLike(chat)) continue;

        // ROLE GUARD: Hanya kontak KANTOR (OFFICE) yang boleh memicu Auto-PO otomatis.
        // Kontak UMUM (GENERAL) hanya mendapat salam umum / review manual dan tidak dibuatkan faktur otomatis.
        if (!_isSenderOfficeForAutoPo(chat.senderPhone, settings)) {
          continue;
        }

        // SCREENSHOT GUARD: Tolak screenshot UI aplikasi Lucifax-PFS atau log terminal Termux
        if (_looksLikeAppOrTerminalScreenshot(chat.messageText) ||
            _looksLikeAppOrTerminalScreenshot(chat.caption ?? '')) {
          continue;
        }

        // PENTING: Auto-PO HANYA memproses pesan yang benar-benar terdeteksi sebagai ORDER_PO!
        // Jangan auto-proses CASUAL_CHAT, konfirmasi transfer/bayar, atau obrolan santai!
        if (!chat.isOrderDetected || chat.messageType != 'ORDER_PO') {
          continue;
        }

        // PENTING: Untuk pesan foto/gambar non-struk, WAJIB terverifikasi valid ORDER_PO
        if (chat.hasImage && (chat.messageType != 'ORDER_PO' || !chat.isOrderDetected)) {
          continue;
        }

        // PENTING: Jika chat adalah REVISI / SUSULAN / TAMBAHAN, JANGAN auto-PO!
        // Wajib menunggu tindakan manual admin untuk memilih invoice target atau membuat PO baru.
        if (_isRevisionChat(chat.messageText) || (chat.caption != null && _isRevisionChat(chat.caption!))) {
          continue;
        }

        // PENTING: Tahan Auto-PO jika W.A.V.I.S sedang menunggu balasan klarifikasi varian dari pengirim
        if (chat.status == 'awaiting_clarification') {
          continue;
        }

        if (chat.status == 'pending' && !_processingChatIds.contains(chat.id)) {
          _processingChatIds.add(chat.id);
          _processSingleChatToPo(chat, isAuto: true);
        }
      }
    }

    // 2. Auto-Settle untuk bukti transfer (Opsi B: jika autoSettleTransferSlips aktif dan ada faktur target)
    if (settings.autoSettleTransferSlips) {
      for (var chat in chats) {
        if ((chat.isTransferSlip || chat.messageType == 'TRANSFER_SLIP') &&
            chat.status == 'pending' &&
            chat.matchedInvoiceNo != null &&
            chat.matchedInvoiceNo!.isNotEmpty &&
            !chat.isPaymentApplied &&
            !_processingChatIds.contains(chat.id)) {
          _processingChatIds.add(chat.id);
          _confirmTransferPayment(chat, chat.matchedInvoiceNo!);
        }
      }
    }
  }

  Future<void> _showManageWhitelistDialog(BuildContext context, WaAutoPoSettings settings) async {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();
    WaAutoPoSettings localSettings = settings;
    int? editingIndex;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final contacts = List<Map<String, String>>.from(localSettings.whitelistContacts);
          final isEditing = editingIndex != null && editingIndex! < contacts.length;
          final screenSize = MediaQuery.of(dialogCtx).size;
          final isMobile = screenSize.width < 600;

          Future<void> saveContact() async {
            final name = nameController.text.trim();
            final phone = phoneController.text.trim().replaceAll(RegExp(r'\D'), '');
            if (phone.isEmpty) return;

            try {
              final updatedContacts = List<Map<String, String>>.from(
                localSettings.whitelistContacts.map((c) => Map<String, String>.from(c)),
              );
              if (isEditing) {
                final currentEnabled = updatedContacts[editingIndex!]['enabled'] ?? 'true';
                final currentInteractive = updatedContacts[editingIndex!]['interactive'] ?? 'true';
                final currentRole = updatedContacts[editingIndex!]['role'] ?? 'OFFICE';
                updatedContacts[editingIndex!] = {
                  'name': name.isNotEmpty ? name : 'Kontak #${editingIndex! + 1}',
                  'phone': phone,
                  'enabled': currentEnabled,
                  'interactive': currentInteractive,
                  'role': currentRole,
                };
              } else {
                updatedContacts.add({
                  'name': name.isNotEmpty ? name : 'Kontak #${updatedContacts.length + 1}',
                  'phone': phone,
                  'enabled': 'true',
                  'interactive': 'true',
                  'role': 'OFFICE',
                });
              }

              final updated = localSettings.copyWith(whitelistContacts: updatedContacts);
              await _firebaseService.saveWaAutoPoSettings(updated);

              nameController.clear();
              phoneController.clear();
              setDialogState(() {
                localSettings = updated;
                editingIndex = null;
              });
            } catch (e) {
              debugPrint('Gagal simpan kontak whitelist: $e');
            }
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF1E293B),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            insetPadding: EdgeInsets.symmetric(
              horizontal: isMobile ? 12 : 40,
              vertical: isMobile ? 16 : 24,
            ),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFF0284C7).withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.security_rounded, color: Color(0xFF38BDF8), size: 22),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Kelola Nomor Whitelist', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                      SizedBox(height: 2),
                      Text(
                        'Hanya chat dari nomor ini yang akan ditangkap ke database',
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: isMobile ? double.maxFinite : 580,
              height: isMobile ? (screenSize.height * 0.72).clamp(420.0, 580.0) : 520,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Strict Mode Toggle inside Dialog
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: localSettings.strictWhitelistOnly ? Colors.teal.withOpacity(0.4) : const Color(0xFF334155)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          localSettings.strictWhitelistOnly ? Icons.verified_user_rounded : Icons.shield_outlined,
                          color: localSettings.strictWhitelistOnly ? Colors.tealAccent : const Color(0xFF64748B),
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Aktifkan Filter Ketat (Strict Whitelist)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                              Text(
                                localSettings.strictWhitelistOnly
                                    ? 'Aktif: Chat dari nomor luar langsung dibuang di memori (tidak disimpan).'
                                    : 'Nonaktif: Semua nomor WhatsApp yang masuk diterima.',
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Switch(
                          value: localSettings.strictWhitelistOnly,
                          activeColor: Colors.tealAccent,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          onChanged: (val) async {
                            try {
                              final updated = localSettings.copyWith(strictWhitelistOnly: val);
                              await _firebaseService.saveWaAutoPoSettings(updated);
                              setDialogState(() {
                                localSettings = updated;
                              });
                            } catch (e) {
                              debugPrint('Gagal update strict whitelist: $e');
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Add / Edit Whitelist Contact Form
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isEditing ? const Color(0xFF0284C7).withOpacity(0.12) : const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: isEditing ? const Color(0xFF38BDF8) : const Color(0xFF334155)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (isEditing)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                const Icon(Icons.edit_rounded, color: Color(0xFF38BDF8), size: 14),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Mode Edit: "${contacts[editingIndex!]['name'] ?? 'Kontak'}"',
                                    style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (isMobile) ...[
                          TextField(
                            controller: nameController,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Nama Kontak (e.g. Pak BC)',
                              hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                              prefixIcon: const Icon(Icons.badge_outlined, color: Color(0xFF64748B), size: 16),
                              prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                              filled: true,
                              fillColor: const Color(0xFF1E293B),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: phoneController,
                                  keyboardType: TextInputType.phone,
                                  style: const TextStyle(color: Colors.white, fontSize: 13),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: 'Nomor WA (0812...)',
                                    hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                                    prefixIcon: const Icon(Icons.phone_outlined, color: Color(0xFF64748B), size: 16),
                                    prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                    filled: true,
                                    fillColor: const Color(0xFF1E293B),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: isEditing ? const Color(0xFF10B981) : const Color(0xFF0284C7),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                onPressed: saveContact,
                                child: Text(
                                  isEditing ? 'Simpan' : '+ Tambah',
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                ),
                              ),
                              if (isEditing) ...[
                                const SizedBox(width: 6),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF94A3B8),
                                    side: const BorderSide(color: Color(0xFF475569)),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onPressed: () {
                                    nameController.clear();
                                    phoneController.clear();
                                    setDialogState(() {
                                      editingIndex = null;
                                    });
                                  },
                                  child: const Text('Batal', style: TextStyle(fontSize: 12)),
                                ),
                              ],
                            ],
                          ),
                        ] else ...[
                          Row(
                            children: [
                              Expanded(
                                flex: 5,
                                child: TextField(
                                  controller: nameController,
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                  decoration: InputDecoration(
                                    hintText: 'Nama Kontak (e.g. Pak BC)',
                                    hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                    filled: true,
                                    fillColor: const Color(0xFF1E293B),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 5,
                                child: TextField(
                                  controller: phoneController,
                                  keyboardType: TextInputType.phone,
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                  decoration: InputDecoration(
                                    hintText: 'Nomor WA (e.g. 081234567890)',
                                    hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                    filled: true,
                                    fillColor: const Color(0xFF1E293B),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: isEditing ? const Color(0xFF10B981) : const Color(0xFF0284C7),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                onPressed: saveContact,
                                child: Text(
                                  isEditing ? 'Simpan' : '+ Tambah',
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                ),
                              ),
                              if (isEditing) ...[
                                const SizedBox(width: 6),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF94A3B8),
                                    side: const BorderSide(color: Color(0xFF475569)),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onPressed: () {
                                    nameController.clear();
                                    phoneController.clear();
                                    setDialogState(() {
                                      editingIndex = null;
                                    });
                                  },
                                  child: const Text('Batal', style: TextStyle(fontSize: 12)),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Daftar Nomor Terdaftar (${contacts.length}):',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                      if (contacts.isNotEmpty && !isMobile)
                        const Text(
                          'Klik ⋮ untuk edit atau hapus',
                          style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Contacts List
                  Expanded(
                    child: contacts.isEmpty
                        ? const Center(
                            child: Text('Belum ada nomor yang didaftarkan ke whitelist.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                          )
                        : ListView.separated(
                            itemCount: contacts.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (cCtx, idx) {
                              final item = contacts[idx];
                              final isCurrentEdit = editingIndex == idx;
                              final isEnabled = item['enabled'] != 'false';
                              final isInteractive = item['interactive'] != 'false';
                              final hasName = item['name'] != null && item['name']!.trim().isNotEmpty;
                              final displayName = hasName ? item['name']!.trim() : 'Kontak #${idx + 1}';

                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isCurrentEdit
                                      ? const Color(0xFF0284C7).withOpacity(0.15)
                                      : (isEnabled ? const Color(0xFF0F172A) : const Color(0xFF1E293B).withOpacity(0.5)),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: isCurrentEdit
                                        ? const Color(0xFF38BDF8)
                                        : (isEnabled ? const Color(0xFF334155) : const Color(0xFF475569).withOpacity(0.3)),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                        color: isEnabled ? const Color(0xFF0284C7).withOpacity(0.15) : const Color(0xFF334155).withOpacity(0.3),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Icons.phone_android_rounded,
                                        color: isEnabled ? const Color(0xFF38BDF8) : const Color(0xFF64748B),
                                        size: 16,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            displayName,
                                            style: TextStyle(
                                              color: isEnabled ? Colors.white : const Color(0xFF94A3B8),
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                              decoration: isEnabled ? TextDecoration.none : TextDecoration.lineThrough,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '+${_maskPhone(item['phone'])}',
                                            style: TextStyle(
                                              color: isEnabled ? const Color(0xFF38BDF8).withOpacity(0.9) : const Color(0xFF64748B),
                                              fontSize: 11,
                                              fontFamily: 'monospace',
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        // 1. PO Auto-Draft ON / OFF Toggle Pill
                                        Tooltip(
                                          message: isEnabled ? 'PO Auto-Draft: AKTIF (Nomor ini ditangkap jadi invoice)' : 'PO Auto-Draft: NONAKTIF',
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(14),
                                            onTap: () async {
                                              try {
                                                final updatedContacts = List<Map<String, String>>.from(
                                                  localSettings.whitelistContacts.map((c) => Map<String, String>.from(c)),
                                                );
                                                updatedContacts[idx]['enabled'] = isEnabled ? 'false' : 'true';

                                                final updated = localSettings.copyWith(whitelistContacts: updatedContacts);
                                                await _firebaseService.saveWaAutoPoSettings(updated);

                                                setDialogState(() {
                                                  localSettings = updated;
                                                });
                                              } catch (e) {
                                                debugPrint('Gagal toggle kontak whitelist: $e');
                                              }
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3.5),
                                              decoration: BoxDecoration(
                                                color: isEnabled
                                                    ? const Color(0xFF065F46).withOpacity(0.4)
                                                    : const Color(0xFF334155).withOpacity(0.5),
                                                borderRadius: BorderRadius.circular(14),
                                                border: Border.all(
                                                  color: isEnabled ? const Color(0xFF10B981) : const Color(0xFF64748B),
                                                  width: 1,
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Container(
                                                    width: 6,
                                                    height: 6,
                                                    decoration: BoxDecoration(
                                                      shape: BoxShape.circle,
                                                      color: isEnabled ? const Color(0xFF34D399) : const Color(0xFF94A3B8),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    isEnabled ? 'PO: ON' : 'PO: OFF',
                                                    style: TextStyle(
                                                      color: isEnabled ? const Color(0xFF34D399) : const Color(0xFF94A3B8),
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.bold,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),

                                        // 2. Interactive (I) ON / OFF Toggle Pill
                                        Tooltip(
                                          message: isInteractive
                                              ? 'Interactive L-W.A.V.I.S: AKTIF (Bisa auto-reply nota & interaksi)'
                                              : 'Interactive L-W.A.V.I.S: NONAKTIF (Mode senyap / silent)',
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(14),
                                            onTap: () async {
                                              try {
                                                final updatedContacts = List<Map<String, String>>.from(
                                                  localSettings.whitelistContacts.map((c) => Map<String, String>.from(c)),
                                                );
                                                updatedContacts[idx]['interactive'] = isInteractive ? 'false' : 'true';

                                                final updated = localSettings.copyWith(whitelistContacts: updatedContacts);
                                                await _firebaseService.saveWaAutoPoSettings(updated);

                                                setDialogState(() {
                                                  localSettings = updated;
                                                });
                                              } catch (e) {
                                                debugPrint('Gagal toggle interactive whitelist: $e');
                                              }
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3.5),
                                              decoration: BoxDecoration(
                                                color: isInteractive
                                                    ? const Color(0xFF0369A1).withOpacity(0.4)
                                                    : const Color(0xFF334155).withOpacity(0.5),
                                                borderRadius: BorderRadius.circular(14),
                                                border: Border.all(
                                                  color: isInteractive ? const Color(0xFF38BDF8) : const Color(0xFF64748B),
                                                  width: 1,
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.bolt_rounded,
                                                    color: isInteractive ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                                    size: 11,
                                                  ),
                                                  const SizedBox(width: 2),
                                                  Text(
                                                    isInteractive ? 'I: ON' : 'I: OFF',
                                                    style: TextStyle(
                                                      color: isInteractive ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.bold,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        // 3. Role: Kantor vs Umum Pill Toggle
                                        Builder(
                                          builder: (ctx) {
                                            final rawRole = (item['role'] ?? 'OFFICE').toUpperCase();
                                            final isOffice = rawRole != 'GENERAL' && rawRole != 'UMUM';
                                            return Tooltip(
                                              message: isOffice
                                                  ? 'Peran: KANTOR (Internal PFS)\nAkses 5 layanan penuh: PO, Piutang, Stok Gudang, Revisi, Faktur'
                                                  : 'Peran: UMUM (Pelanggan / Luar)\nHanya salam ramah saat offline. Stok & Piutang DILINDUNGI (tidak bisa diakses)',
                                              child: InkWell(
                                                borderRadius: BorderRadius.circular(14),
                                                onTap: () async {
                                                  try {
                                                    final updatedContacts = List<Map<String, String>>.from(
                                                      localSettings.whitelistContacts.map((c) => Map<String, String>.from(c)),
                                                    );
                                                    updatedContacts[idx]['role'] = isOffice ? 'GENERAL' : 'OFFICE';

                                                    final updated = localSettings.copyWith(whitelistContacts: updatedContacts);
                                                    await _firebaseService.saveWaAutoPoSettings(updated);

                                                    setDialogState(() {
                                                      localSettings = updated;
                                                    });
                                                  } catch (e) {
                                                    debugPrint('Gagal toggle role whitelist: ');
                                                  }
                                                },
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3.5),
                                                  decoration: BoxDecoration(
                                                    color: isOffice
                                                        ? const Color(0xFF7C3AED).withOpacity(0.35)
                                                        : const Color(0xFFD97706).withOpacity(0.35),
                                                    borderRadius: BorderRadius.circular(14),
                                                    border: Border.all(
                                                      color: isOffice ? const Color(0xFFA78BFA) : const Color(0xFFFBBF24),
                                                      width: 1,
                                                    ),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        isOffice ? Icons.business_rounded : Icons.person_outline_rounded,
                                                        color: isOffice ? const Color(0xFFA78BFA) : const Color(0xFFFBBF24),
                                                        size: 11,
                                                      ),
                                                      const SizedBox(width: 3),
                                                      Text(
                                                        isOffice ? 'Kantor' : 'Umum',
                                                        style: TextStyle(
                                                          color: isOffice ? const Color(0xFFA78BFA) : const Color(0xFFFBBF24),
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
                                        const SizedBox(width: 2),
                                        PopupMenuButton<String>(
                                          padding: EdgeInsets.zero,
                                          icon: const Icon(Icons.more_vert_rounded, color: Color(0xFF94A3B8), size: 18),
                                          tooltip: 'Opsi Kontak',
                                          color: const Color(0xFF1E293B),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(10),
                                            side: const BorderSide(color: Color(0xFF334155)),
                                          ),
                                          onSelected: (action) async {
                                            if (action == 'edit') {
                                              setDialogState(() {
                                                editingIndex = idx;
                                                nameController.text = item['name'] ?? '';
                                                phoneController.text = item['phone'] ?? '';
                                              });
                                            } else if (action == 'delete') {
                                              final confirm = await showDialog<bool>(
                                                context: dialogCtx,
                                                builder: (confCtx) => AlertDialog(
                                                  backgroundColor: const Color(0xFF1E293B),
                                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                                  title: const Text('Hapus Kontak Whitelist?', style: TextStyle(color: Colors.white, fontSize: 15)),
                                                  content: Text(
                                                    'Hapus $displayName (+${item['phone']}) dari daftar whitelist?',
                                                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                                  ),
                                                  actions: [
                                                    TextButton(
                                                      onPressed: () => Navigator.pop(confCtx, false),
                                                      child: const Text('Batal', style: TextStyle(color: Color(0xFF94A3B8))),
                                                    ),
                                                    ElevatedButton(
                                                      style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                                                      onPressed: () => Navigator.pop(confCtx, true),
                                                      child: const Text('Hapus', style: TextStyle(color: Colors.white)),
                                                    ),
                                                  ],
                                                ),
                                              );

                                              if (confirm == true) {
                                                try {
                                                  final updatedContacts = List<Map<String, String>>.from(localSettings.whitelistContacts);
                                                  updatedContacts.removeAt(idx);

                                                  final updated = localSettings.copyWith(whitelistContacts: updatedContacts);
                                                  await _firebaseService.saveWaAutoPoSettings(updated);

                                                  setDialogState(() {
                                                    localSettings = updated;
                                                    if (editingIndex == idx) {
                                                      editingIndex = null;
                                                      nameController.clear();
                                                      phoneController.clear();
                                                    } else if (editingIndex != null && editingIndex! > idx) {
                                                      editingIndex = editingIndex! - 1;
                                                    }
                                                  });
                                                } catch (e) {
                                                  debugPrint('Gagal hapus kontak whitelist: $e');
                                                }
                                              }
                                            }
                                          },
                                          itemBuilder: (_) => const [
                                            PopupMenuItem<String>(
                                              value: 'edit',
                                              height: 36,
                                              child: Row(
                                                children: [
                                                  Icon(Icons.edit_rounded, color: Color(0xFF38BDF8), size: 16),
                                                  SizedBox(width: 8),
                                                  Text('Edit', style: TextStyle(color: Colors.white, fontSize: 12)),
                                                ],
                                              ),
                                            ),
                                            PopupMenuItem<String>(
                                              value: 'delete',
                                              height: 36,
                                              child: Row(
                                                children: [
                                                  Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 16),
                                                  SizedBox(width: 8),
                                                  Text('Hapus', style: TextStyle(color: Colors.redAccent, fontSize: 12)),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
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
                child: const Text('Tutup', style: TextStyle(color: Color(0xFF38BDF8))),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _simulateIncomingChat() async {
    const sampleChat = '''Orderan Lucifax FF Blora
1. Beres sapi 13 : 20 ktn
2. Rolade sp roll : 25 ktn
3. Kornet ayam loyang : 40 ktn
Kirim besok pagi ya pak bc''';

    final textController = TextEditingController(text: sampleChat);
    final senderController = TextEditingController(text: 'Pak BC (Simulasi WhatsApp)');
    final phoneController = TextEditingController(text: '6281234567890');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Row(
          children: [
            Icon(Icons.science_rounded, color: Color(0xFF38BDF8), size: 22),
            SizedBox(width: 8),
            Text('Simulasi Chat WA Masuk (Dev)', style: TextStyle(color: Colors.white, fontSize: 16)),
          ],
        ),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Nama Pengirim:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
              const SizedBox(height: 4),
              TextField(
                controller: senderController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              const SizedBox(height: 10),
              const Text('Nomor WA Pengirim:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
              const SizedBox(height: 4),
              TextField(
                controller: phoneController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
              const SizedBox(height: 10),
              const Text('Teks Pesanan WhatsApp:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
              const SizedBox(height: 4),
              TextField(
                controller: textController,
                maxLines: 5,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
            onPressed: () async {
              Navigator.pop(ctx);
              final chat = IncomingPoChat(
                id: '',
                senderJid: '${phoneController.text.trim()}@s.whatsapp.net',
                senderPhone: phoneController.text.trim(),
                senderName: senderController.text.trim(),
                messageText: textController.text.trim(),
                receivedAt: DateTime.now(),
                isOrderDetected: true,
              );
              await _firebaseService.addIncomingPoChat(chat);

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('✨ Simulasi chat pesanan berhasil masuk ke antrean!'),
                    backgroundColor: Colors.teal,
                  ),
                );
              }
            },
            child: const Text('Kirim Simulasi', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 800;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: StreamBuilder<WaAutoPoSettings>(
        stream: _firebaseService.streamWaAutoPoSettings(),
        builder: (context, settingsSnap) {
          final settings = settingsSnap.data ?? WaAutoPoSettings(strictWhitelistOnly: true, autoPoEnabled: false);

          return Padding(
            padding: EdgeInsets.all(isMobile ? 12.0 : 20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Header Bar
                if (isMobile)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withOpacity(0.15),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.mark_chat_unread_rounded, color: Color(0xFF10B981), size: 24),
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('WhatsApp Auto-Sync Gateway', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
                                SizedBox(height: 2),
                                Text('Tangkap otomatis PO WhatsApp (Khusus Developer)', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF38BDF8),
                                side: const BorderSide(color: Color(0xFF38BDF8)),
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () => _showManageWhitelistDialog(context, settings),
                              icon: const Icon(Icons.contacts_rounded, size: 13),
                              label: Text('Whitelist (${settings.whitelistContacts.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 10.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.tealAccent,
                                side: const BorderSide(color: Colors.teal),
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: _simulateIncomingChat,
                              icon: const Icon(Icons.science_outlined, size: 13),
                              label: const Text('Tes Chat', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 10.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0284C7),
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () => showAiChatOrderDialog(context),
                              icon: const Icon(Icons.auto_awesome, color: Colors.white, size: 13),
                              label: const Text('AI Scanner', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 10.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                          ),
                        ],
                      ),
                    ],
                  )
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withOpacity(0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.mark_chat_unread_rounded, color: Color(0xFF10B981), size: 28),
                          ),
                          const SizedBox(width: 14),
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('WhatsApp Auto-Sync Gateway', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                              SizedBox(height: 3),
                              Text('Tangkap otomatis pesanan WhatsApp dari Pak BC tanpa perlu copy-paste manual (Khusus Developer)', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                            ],
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF38BDF8),
                              side: const BorderSide(color: Color(0xFF38BDF8)),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: () => _showManageWhitelistDialog(context, settings),
                            icon: const Icon(Icons.contacts_rounded, size: 16),
                            label: Text('📋 Kelola Whitelist (${settings.whitelistContacts.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.tealAccent,
                              side: const BorderSide(color: Colors.teal),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: _simulateIncomingChat,
                            icon: const Icon(Icons.science_outlined, size: 16),
                            label: const Text('🧪 Tes Simulasi Chat', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0284C7),
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: () => showAiChatOrderDialog(context),
                            icon: const Icon(Icons.auto_awesome, color: Colors.white, size: 16),
                            label: const Text('Buka AI Scanner', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ],
                  ),
                const SizedBox(height: 12),

                // Control Toggles Banner
                Container(
                  padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 14, vertical: isMobile ? 6 : 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: settings.autoPoEnabled ? Colors.teal.withOpacity(0.4) : const Color(0xFF334155)),
                  ),
                  child: isMobile
                      ? SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () async {
                                  final updated = settings.copyWith(autoPoEnabled: !settings.autoPoEnabled);
                                  await _firebaseService.saveWaAutoPoSettings(updated);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: settings.autoPoEnabled ? Colors.teal.withOpacity(0.18) : const Color(0xFF0F172A),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: settings.autoPoEnabled ? Colors.tealAccent.withOpacity(0.6) : const Color(0xFF334155)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        settings.autoPoEnabled ? Icons.bolt_rounded : Icons.flash_off_rounded,
                                        color: settings.autoPoEnabled ? Colors.tealAccent : const Color(0xFF64748B),
                                        size: 14,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        settings.autoPoEnabled ? 'Auto-PO: ON' : 'Auto-PO: OFF',
                                        style: TextStyle(
                                          color: settings.autoPoEnabled ? Colors.tealAccent : const Color(0xFF94A3B8),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () async {
                                  final updated = settings.copyWith(autoSettleTransferSlips: !settings.autoSettleTransferSlips);
                                  await _firebaseService.saveWaAutoPoSettings(updated);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: settings.autoSettleTransferSlips
                                        ? const Color(0xFF065F46).withOpacity(0.35)
                                        : const Color(0xFF78350F).withOpacity(0.35),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: settings.autoSettleTransferSlips
                                          ? const Color(0xFF34D399).withOpacity(0.6)
                                          : const Color(0xFFFBBF24).withOpacity(0.6),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        settings.autoSettleTransferSlips ? Icons.verified_rounded : Icons.pending_actions_rounded,
                                        color: settings.autoSettleTransferSlips ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                                        size: 14,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        settings.autoSettleTransferSlips ? 'Lunas: Opsi B' : 'Lunas: Opsi A',
                                        style: TextStyle(
                                          color: settings.autoSettleTransferSlips ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: settings.strictWhitelistOnly ? const Color(0xFF065F46).withOpacity(0.35) : const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: settings.strictWhitelistOnly ? const Color(0xFF059669) : const Color(0xFF334155)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.shield_rounded, color: settings.strictWhitelistOnly ? const Color(0xFF34D399) : const Color(0xFF64748B), size: 14),
                                    const SizedBox(width: 4),
                                    Text(
                                      settings.strictWhitelistOnly ? 'Whitelist' : 'Filter: OFF',
                                      style: TextStyle(
                                        color: settings.strictWhitelistOnly ? const Color(0xFF34D399) : const Color(0xFF94A3B8),
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      : Row(
                          children: [
                            // Auto-PO Zero Click Toggle
                            Icon(
                              settings.autoPoEnabled ? Icons.bolt_rounded : Icons.flash_off_rounded,
                              color: settings.autoPoEnabled ? Colors.tealAccent : const Color(0xFF64748B),
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text('Otomatis Buat PO (Zero-Click): ', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                    Text(
                                      settings.autoPoEnabled ? 'AKTIF (PO dibuat seketika)' : 'NONAKTIF (Perlu persetujuan)',
                                      style: TextStyle(
                                        color: settings.autoPoEnabled ? Colors.tealAccent : const Color(0xFF94A3B8),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'PO default: statusDikirim = PENDING, statusTransfer = UNPAID, statusERP = kosong',
                                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                ),
                              ],
                            ),
                            const SizedBox(width: 14),
                            Switch(
                              value: settings.autoPoEnabled,
                              activeColor: Colors.tealAccent,
                              onChanged: (val) async {
                                final updated = settings.copyWith(autoPoEnabled: val);
                                await _firebaseService.saveWaAutoPoSettings(updated);
                              },
                            ),
                            Container(
                              height: 32,
                              width: 1,
                              color: const Color(0xFF334155),
                              margin: const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            // Auto-Settle Transfer Slips Toggle (Opsi B vs Opsi A)
                            Icon(
                              settings.autoSettleTransferSlips ? Icons.verified_rounded : Icons.pending_actions_rounded,
                              color: settings.autoSettleTransferSlips ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text('Pelunasan Struk: ', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                    Text(
                                      settings.autoSettleTransferSlips ? 'OPSI B (Otomatis Penuh)' : 'OPSI A (Konfirmasi Kasir)',
                                      style: TextStyle(
                                        color: settings.autoSettleTransferSlips ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  settings.autoSettleTransferSlips
                                      ? 'Struk cocok langsung lunas seketika di Piutang (Zero-Click)'
                                      : 'Struk menunggu klik konfirmasi tombol hijau kasir',
                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                ),
                              ],
                            ),
                            const SizedBox(width: 10),
                            Switch(
                              value: settings.autoSettleTransferSlips,
                              activeColor: const Color(0xFF34D399),
                              onChanged: (val) async {
                                final updated = settings.copyWith(autoSettleTransferSlips: val);
                                await _firebaseService.saveWaAutoPoSettings(updated);
                              },
                            ),
                            const Spacer(),

                            // Strict Filter Badge/Button
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: settings.strictWhitelistOnly ? const Color(0xFF065F46).withOpacity(0.4) : const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: settings.strictWhitelistOnly ? const Color(0xFF059669) : const Color(0xFF334155)),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.shield_rounded, color: settings.strictWhitelistOnly ? const Color(0xFF34D399) : const Color(0xFF64748B), size: 16),
                                  const SizedBox(width: 6),
                                  Text(
                                    settings.strictWhitelistOnly ? 'Strict Filter: ON (Hanya nomor whitelist)' : 'Strict Filter: OFF',
                                    style: TextStyle(
                                      color: settings.strictWhitelistOnly ? const Color(0xFF34D399) : const Color(0xFF94A3B8),
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: 14),

                // Main Content
                Expanded(
                  child: isMobile
                      ? DefaultTabController(
                          length: 2,
                          child: Column(
                            children: [
                              Container(
                                height: 40,
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1E293B),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: Colors.white.withOpacity(0.08)),
                                ),
                                child: const TabBar(
                                  indicator: BoxDecoration(
                                    color: Color(0xFF0284C7),
                                    borderRadius: BorderRadius.all(Radius.circular(8)),
                                  ),
                                  labelColor: Colors.white,
                                  unselectedLabelColor: Color(0xFF94A3B8),
                                  labelStyle: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                  tabs: [
                                    Tab(
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.inbox_rounded, size: 15),
                                          SizedBox(width: 6),
                                          Text('Kotak Masuk PO'),
                                        ],
                                      ),
                                    ),
                                    Tab(
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.phonelink_ring_rounded, size: 15),
                                          SizedBox(width: 6),
                                          Text('Status Perangkat WA'),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: TabBarView(
                                  children: [
                                    _buildIncomingOrdersPanel(settings, isMobile: true),
                                    _buildGatewayStatusCard(isMobile: true),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Gateway Session Card (Flex 4)
                            Expanded(
                              flex: 4,
                              child: _buildGatewayStatusCard(isMobile: false),
                            ),
                            const SizedBox(width: 18),

                            // Incoming Orders Stream (Flex 7)
                            Expanded(
                              flex: 7,
                              child: _buildIncomingOrdersPanel(settings, isMobile: false),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildGatewayStatusCard({bool isMobile = false}) {
    return StreamBuilder<WaGatewaySession>(
      stream: _firebaseService.streamWaGatewaySession(),
      builder: (context, snapshot) {
        final session = snapshot.data ?? WaGatewaySession(status: 'DISCONNECTED');
        final isConnected = session.isConnected;
        final isQrReady = session.isQrReady;

        Widget content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isMobile)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.phonelink_ring_rounded, color: Color(0xFF38BDF8), size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Status Perangkat WA',
                          style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      _buildStatusBadge(session),
                    ],
                  ),
                  if (session.deviceName != null && session.deviceName!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            session.devicePlatform == 'win32'
                                ? Icons.laptop_mac_rounded
                                : (session.devicePlatform == 'android' ? Icons.smartphone_rounded : Icons.dns_rounded),
                            size: 13,
                            color: const Color(0xFF38BDF8),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            session.formattedDeviceName,
                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              )
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.phonelink_ring_rounded, color: Color(0xFF38BDF8), size: 20),
                      const SizedBox(width: 8),
                      const Text('Status Perangkat WA', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                      if (session.deviceName != null && session.deviceName!.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5)),
                          ),
                          child: Text(
                            session.formattedDeviceName,
                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ],
                  ),
                  _buildStatusBadge(session),
                ],
              ),
            const SizedBox(height: 16),

            if (isConnected) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF064E3B).withOpacity(0.4),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF059669)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.check_circle_rounded, color: Color(0xFF34D399), size: 22),
                        SizedBox(width: 8),
                        Text('WhatsApp Web Aktif', style: TextStyle(color: Color(0xFF34D399), fontWeight: FontWeight.bold, fontSize: 15)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text('Nomor Terhubung: +${_maskPhone(session.phone)}', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                        const SizedBox(width: 8),
                        Tooltip(
                          message: _hidePhoneNumbers ? 'Tampilkan Nomor HP' : 'Sembunyikan Nomor HP',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: _toggleHidePhoneNumbers,
                            child: Padding(
                              padding: const EdgeInsets.all(4.0),
                              child: Icon(
                                _hidePhoneNumbers ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                                color: _hidePhoneNumbers ? const Color(0xFF94A3B8) : const Color(0xFF34D399),
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('Nama Akun: ${session.pushName ?? 'Admin Lucifax'}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                    const SizedBox(height: 10),
                    const Divider(color: Color(0xFF059669), height: 1),
                    const SizedBox(height: 10),
                    // MONITORING PERANGKAT AKTIF & SPESIFIKASI HP LENGKAP
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A).withOpacity(0.75),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                session.devicePlatform == 'win32'
                                    ? Icons.laptop_mac_rounded
                                    : (session.devicePlatform == 'android' ? Icons.smartphone_rounded : Icons.dns_rounded),
                                size: 18,
                                color: const Color(0xFF38BDF8),
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                'Spesifikasi Mesin Gateway Aktif:',
                                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Divider(color: Color(0xFF1E293B), height: 1),
                          const SizedBox(height: 8),

                          // 1. Model & Nama Device
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(
                                width: 85,
                                child: Text('Model HP/PC', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                              ),
                              const Text(': ', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                              Expanded(
                                child: Text(
                                  session.formattedDeviceName,
                                  style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),

                          // Versi Engine Gateway
                          if (session.gatewayVersion != null && session.gatewayVersion!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const SizedBox(
                                  width: 85,
                                  child: Text('Versi Engine', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                ),
                                const Text(': ', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0284C7).withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                                  ),
                                  child: Text(
                                    'v${session.gatewayVersion}',
                                    style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ],

                          // 2. Sistem Operasi (Android / Windows)
                          if (session.osVersion != null && session.osVersion!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const SizedBox(
                                  width: 85,
                                  child: Text('OS / Versi', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                ),
                                const Text(': ', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                Expanded(
                                  child: Text(
                                    session.osVersion!,
                                    style: const TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                ),
                              ],
                            ),
                          ],

                          // 3. Status Baterai HP
                          if (session.batteryInfo != null && session.batteryInfo!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const SizedBox(
                                  width: 85,
                                  child: Text('Baterai HP', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                ),
                                const Text(': ', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                Row(
                                  children: [
                                    const Icon(Icons.battery_charging_full_rounded, size: 14, color: Color(0xFF34D399)),
                                    const SizedBox(width: 4),
                                    Text(
                                      session.batteryInfo!,
                                      style: const TextStyle(color: Color(0xFF34D399), fontSize: 11, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],

                          // 4. Memori RAM
                          if (session.ramInfo != null && session.ramInfo!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const SizedBox(
                                  width: 85,
                                  child: Text('Memori RAM', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                ),
                                const Text(': ', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                                Text(
                                  session.ramInfo!,
                                  style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                                ),
                              ],
                            ),
                          ],

                          // 5. Sinyal Heartbeat
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const SizedBox(
                                width: 85,
                                child: Text('Detak Sinyal', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                              ),
                              const Text(': ', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                              Icon(
                                Icons.wifi_tethering_rounded,
                                size: 13,
                                color: session.isHeartbeatAlive ? const Color(0xFF34D399) : const Color(0xFFF87171),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                session.heartbeatAgo,
                                style: TextStyle(
                                  color: session.isHeartbeatAlive ? const Color(0xFF34D399) : const Color(0xFFF87171),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Gateway aktif mendengarkan chat dari Pak BC dan otomatis menginput ke sistem sebagai antrean PO.',
                      style: TextStyle(color: Color(0xFF6EE7B7), fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (isMobile) const SizedBox(height: 20) else const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF38BDF8),
                        side: const BorderSide(color: Color(0xFF38BDF8)),
                        padding: EdgeInsets.symmetric(vertical: isMobile ? 10 : 12, horizontal: isMobile ? 2 : 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () => _firebaseService.sendWaGatewayCommand('RESTART'),
                      icon: Icon(Icons.refresh_rounded, size: isMobile ? 14 : 16),
                      label: Text('Restart', style: TextStyle(fontSize: isMobile ? 11 : 12)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        padding: EdgeInsets.symmetric(vertical: isMobile ? 10 : 12, horizontal: isMobile ? 2 : 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: _showSwitchDeviceDialog,
                      icon: Icon(Icons.swap_horiz_rounded, color: Colors.white, size: isMobile ? 14 : 16),
                      label: Text('Alihkan HP', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: isMobile ? 11 : 12)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.redAccent.shade700,
                        padding: EdgeInsets.symmetric(vertical: isMobile ? 10 : 12, horizontal: isMobile ? 2 : 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () async {
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: const Color(0xFF1E293B),
                            title: const Text('Putuskan Sesi WhatsApp?', style: TextStyle(color: Colors.white)),
                            content: const Text('Perangkat akan di-logout dan perlu scan QR ulang untuk menghubungkan kembali.', style: TextStyle(color: Color(0xFF94A3B8))),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Putuskan'),
                              ),
                            ],
                          ),
                        );
                        if (confirm == true) {
                          await _firebaseService.sendWaGatewayCommand('LOGOUT');
                        }
                      },
                      icon: Icon(Icons.logout_rounded, color: Colors.white, size: isMobile ? 14 : 16),
                      label: Text('Logout WA', style: TextStyle(color: Colors.white, fontSize: isMobile ? 11 : 12)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Baris Remote Control Termux (Update, Reboot Node.js, Sync Cache)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A).withOpacity(0.55),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.terminal_rounded, size: 13, color: Color(0xFF94A3B8)),
                        const SizedBox(width: 6),
                        const Text(
                          'Remote Control Termux',
                          style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        if (session.updateAvailable && (session.latestVersion ?? '').isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B).withOpacity(0.2),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.6)),
                            ),
                            child: Text(
                              'Update v${session.latestVersion} siap',
                              style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 9.5, fontWeight: FontWeight.bold),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: session.updateAvailable ? const Color(0xFFFBBF24) : const Color(0xFF34D399),
                              side: BorderSide(color: session.updateAvailable ? const Color(0xFFF59E0B) : const Color(0xFF10B981).withOpacity(0.7)),
                              padding: EdgeInsets.symmetric(vertical: isMobile ? 8 : 10, horizontal: 4),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () async {
                              await _firebaseService.sendWaGatewayCommand('CHECK_UPDATE');
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Perintah Cek & Update GitHub dikirim ke Termux.'),
                                  duration: Duration(seconds: 3),
                                ),
                              );
                            },
                            icon: Icon(Icons.system_update_alt_rounded, size: isMobile ? 13 : 15),
                            label: Text(
                              session.updateAvailable ? 'Update Now' : 'Cek Update',
                              style: TextStyle(fontSize: isMobile ? 10.5 : 11.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFA78BFA),
                              side: BorderSide(color: const Color(0xFF8B5CF6).withOpacity(0.7)),
                              padding: EdgeInsets.symmetric(vertical: isMobile ? 8 : 10, horizontal: 4),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () async {
                              await _firebaseService.sendWaGatewayCommand('REFRESH_CACHE');
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Perintah Sync Stok & Data dikirim ke Termux.'),
                                  duration: Duration(seconds: 3),
                                ),
                              );
                            },
                            icon: Icon(Icons.sync_rounded, size: isMobile ? 13 : 15),
                            label: Text(
                              'Sync Data',
                              style: TextStyle(fontSize: isMobile ? 10.5 : 11.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFFCA5A5),
                              side: BorderSide(color: Colors.redAccent.withOpacity(0.65)),
                              padding: EdgeInsets.symmetric(vertical: isMobile ? 8 : 10, horizontal: 4),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () async {
                              final confirm = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  backgroundColor: const Color(0xFF1E293B),
                                  title: const Text('Reboot Proses Termux?', style: TextStyle(color: Colors.white)),
                                  content: const Text(
                                    'Gateway Termux akan melakukan restart ulang penuh lewat start.sh (tanpa memutus login WhatsApp). Lanjutkan?',
                                    style: TextStyle(color: Color(0xFF94A3B8)),
                                  ),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
                                    ElevatedButton(
                                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEA580C)),
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text('Reboot', style: TextStyle(color: Colors.white)),
                                    ),
                                  ],
                                ),
                              );
                              if (confirm == true) {
                                await _firebaseService.sendWaGatewayCommand('REBOOT_GATEWAY');
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Perintah Reboot Gateway dikirim ke Termux.'),
                                    duration: Duration(seconds: 3),
                                  ),
                                );
                              }
                            },
                            icon: Icon(Icons.power_settings_new_rounded, size: isMobile ? 13 : 15),
                            label: Text(
                              'Reboot',
                              style: TextStyle(fontSize: isMobile ? 10.5 : 11.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (session.lastRemoteCommandResult != null && session.lastRemoteCommandResult!.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'ℹ️ ${session.lastRemoteCommandResult}',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ] else if (isQrReady) ...[
              if (isMobile)
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(color: Colors.black.withOpacity(0.3), blurRadius: 10, spreadRadius: 2),
                          ],
                        ),
                        child: _buildQrImage(session.qrCode!),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.amber.withOpacity(0.3)),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('📱 Petunjuk Scan QR:', style: TextStyle(color: Colors.amber, fontWeight: FontWeight.bold, fontSize: 12)),
                            SizedBox(height: 6),
                            Text('1. Buka WhatsApp di HP Anda', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                            Text('2. Tekan menu (⋮) > Perangkat Tertaut', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                            Text('3. Pilih "Tautkan Perangkat" dan arahkan kamera ke QR ini.', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF38BDF8),
                          side: const BorderSide(color: Color(0xFF38BDF8)),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () => _firebaseService.sendWaGatewayCommand('RESTART'),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Muat Ulang QR', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                )
              else
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: [
                                BoxShadow(color: Colors.black.withOpacity(0.3), blurRadius: 10, spreadRadius: 2),
                              ],
                            ),
                            child: _buildQrImage(session.qrCode!),
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber.withOpacity(0.3)),
                            ),
                            child: const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('📱 Petunjuk Scan QR:', style: TextStyle(color: Colors.amber, fontWeight: FontWeight.bold, fontSize: 12)),
                                SizedBox(height: 6),
                                Text('1. Buka WhatsApp di HP Anda', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                                Text('2. Tekan menu (⋮) > Perangkat Tertaut', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                                Text('3. Pilih "Tautkan Perangkat" dan arahkan kamera ke QR ini.', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF38BDF8),
                              side: const BorderSide(color: Color(0xFF38BDF8)),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => _firebaseService.sendWaGatewayCommand('RESTART'),
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Muat Ulang QR', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ] else ...[
              if (isMobile)
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(height: 24),
                      Icon(Icons.wifi_off_rounded, color: const Color(0xFF64748B).withOpacity(0.6), size: 48),
                      const SizedBox(height: 12),
                      const Text('Gateway Offline / Belum Berjalan', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                      const SizedBox(height: 8),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Jalankan microservice gateway di server atau lokal dengan perintah:\ncd wa-gateway; node server.js',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, height: 1.4),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () => _firebaseService.sendWaGatewayCommand('RESTART'),
                        icon: const Icon(Icons.refresh_rounded, color: Colors.white, size: 16),
                        label: const Text('Coba Sambungkan', style: TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                    ],
                  ),
                )
              else
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.wifi_off_rounded, color: const Color(0xFF64748B).withOpacity(0.6), size: 54),
                        const SizedBox(height: 14),
                        const Text('Gateway Offline / Belum Berjalan', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                        const SizedBox(height: 8),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            'Jalankan microservice gateway di server atau lokal dengan perintah:\ncd wa-gateway; node server.js',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, height: 1.4),
                          ),
                        ),
                        const SizedBox(height: 18),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _firebaseService.sendWaGatewayCommand('RESTART'),
                          icon: const Icon(Icons.refresh_rounded, color: Colors.white, size: 16),
                          label: const Text('Coba Sambungkan', style: TextStyle(color: Colors.white, fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        );

        if (isMobile) {
          content = SingleChildScrollView(
            child: content,
          );
        }

        return Container(
          padding: EdgeInsets.all(isMobile ? 14 : 20),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isConnected
                  ? Colors.teal.withOpacity(0.4)
                  : (isQrReady ? Colors.amber.withOpacity(0.4) : Colors.white.withOpacity(0.08)),
            ),
          ),
          child: content,
        );
      },
    );
  }

  Future<void> _showSwitchDeviceDialog() async {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.swap_horiz_rounded, color: Color(0xFF2DD4BF), size: 24),
            SizedBox(width: 10),
            Text(
              'Pilih Perangkat Gateway Pengganti',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pilih perangkat yang sedang siaga (STANDBY) untuk mengambil alih tugas Gateway WhatsApp:',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 16),
              StreamBuilder<List<WaGatewayNode>>(
                stream: _firebaseService.streamWaGatewayNodes(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: CircularProgressIndicator(color: Color(0xFF0D9488), strokeWidth: 2),
                      ),
                    );
                  }

                  if (snapshot.hasError) {
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade900.withOpacity(0.3),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.redAccent.withOpacity(0.5)),
                      ),
                      child: Text(
                        'Gagal memuat status cluster: ${sanitizeErrorMessage(snapshot.error)}',
                        style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                      ),
                    );
                  }

                  final nodes = snapshot.data ?? [];
                  // Saring node yang sedang STANDBY / bukan yang sedang aktif CONNECTED
                  final standbyNodes = nodes.where((n) => n.status != 'CONNECTED' && n.status != 'DISCONNECTED').toList();

                  if (standbyNodes.isEmpty) {
                    return Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.amber.withOpacity(0.3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.info_outline_rounded, color: Colors.amber, size: 18),
                              SizedBox(width: 8),
                              Text(
                                'Belum Ada HP Siaga Terdeteksi',
                                style: TextStyle(color: Colors.amber, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Pastikan Termux di HP Asus atau HP Redmi Anda sudah dibuka dan sedang menjalankan perintah:\nnode server.js',
                            style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 12, height: 1.4),
                          ),
                          const SizedBox(height: 14),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF38BDF8),
                              side: const BorderSide(color: Color(0xFF38BDF8)),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              Navigator.pop(ctx);
                              await _firebaseService.sendWaGatewayCommand('SWITCH_DEVICE');
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text('Sinyal siaga umum terkirim ke seluruh perangkat!'),
                                  backgroundColor: Color(0xFF0D9488),
                                ),
                              );
                            },
                            icon: const Icon(Icons.broadcast_on_personal_rounded, size: 16),
                            label: const Text('Tetap Kirim Sinyal Siaga Umum', style: TextStyle(fontSize: 11)),
                          ),
                        ],
                      ),
                    );
                  }

                  return Column(
                    children: standbyNodes.map((node) {
                      final isAndroid = node.devicePlatform == 'android';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                isAndroid ? Icons.smartphone_rounded : Icons.laptop_mac_rounded,
                                color: const Color(0xFF38BDF8),
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    node.fullModelName,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      if (node.batteryInfo != null && node.batteryInfo!.isNotEmpty) ...[
                                        const Icon(Icons.battery_charging_full_rounded, size: 13, color: Color(0xFF34D399)),
                                        const SizedBox(width: 3),
                                        Text(
                                          node.batteryInfo!,
                                          style: const TextStyle(color: Color(0xFF34D399), fontSize: 11, fontWeight: FontWeight.w600),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Text(
                                        'Detak: ${node.heartbeatAgo}',
                                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0D9488),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () async {
                                final messenger = ScaffoldMessenger.of(context);
                                Navigator.pop(ctx);
                                await _firebaseService.sendWaGatewaySwitchTarget(
                                  targetInstanceId: node.instanceId,
                                  targetDeviceName: node.deviceName,
                                );
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text('Mengalihkan Gateway ke ${node.fullModelName}...'),
                                    backgroundColor: const Color(0xFF0D9488),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.power_settings_new_rounded, size: 16, color: Colors.white),
                              label: const Text('Aktifkan', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
              const SizedBox(height: 12),
              const Text(
                '💡 Tips: Anda juga bisa langsung membuka Termux di HP tujuan lalu menekan tombol [ENTER] untuk mengaktifkan.',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 11, fontStyle: FontStyle.italic),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
        ],
      ),
    );
  }

  Widget _buildQrImage(String qrDataUrl) {
    try {
      final base64String = qrDataUrl.contains(',') ? qrDataUrl.split(',')[1] : qrDataUrl;
      final bytes = base64Decode(base64String);
      return Image.memory(bytes, width: 220, height: 220, fit: BoxFit.contain);
    } catch (e) {
      return const SizedBox(
        width: 220,
        height: 220,
        child: Center(child: Text('Gagal memuat QR', style: TextStyle(color: Colors.redAccent))),
      );
    }
  }

  Widget _buildStatusBadge(WaGatewaySession session) {
    Color bg;
    Color fg;
    String label;
    IconData? icon;

    final status = session.status;
    final isAlive = session.isHeartbeatAlive;

    switch (status) {
      case 'CONNECTED':
        if (isAlive) {
          bg = const Color(0xFF065F46);
          fg = const Color(0xFF34D399);
          label = 'TERHUBUNG';
          icon = Icons.check_circle_rounded;
        } else {
          bg = const Color(0xFF78350F);
          fg = const Color(0xFFFBBF24);
          label = 'TIDAK MERESPONS';
          icon = Icons.warning_amber_rounded;
        }
        break;
      case 'STANDBY':
        bg = const Color(0xFF334155);
        fg = const Color(0xFF94A3B8);
        label = 'STANDBY (SIAGA)';
        icon = Icons.pause_circle_outline_rounded;
        break;
      case 'QR_READY':
        bg = const Color(0xFF78350F);
        fg = const Color(0xFFFBBF24);
        label = 'SCAN QR';
        icon = Icons.qr_code_scanner_rounded;
        break;
      case 'CONNECTING':
        bg = const Color(0xFF1E3A8A);
        fg = const Color(0xFF60A5FA);
        label = 'MENGHUBUNGKAN';
        icon = Icons.sync_rounded;
        break;
      default:
        bg = const Color(0xFF7F1D1D);
        fg = const Color(0xFFF87171);
        label = 'OFFLINE';
        icon = Icons.wifi_off_rounded;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: fg, size: 12),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildIncomingOrdersPanel(WaAutoPoSettings settings, {bool isMobile = false}) {
    return Container(
      padding: EdgeInsets.all(isMobile ? 12 : 20),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isMobile) ...[
            Row(
              children: [
                const Icon(Icons.inbox_rounded, color: Color(0xFF38BDF8), size: 18),
                const SizedBox(width: 8),
                const Text('Kotak Masuk Pesanan WA', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
                const Spacer(),
                Tooltip(
                  message: _hidePhoneNumbers ? 'Tampilkan Nomor HP' : 'Sembunyikan Nomor HP',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: _toggleHidePhoneNumbers,
                    child: Padding(
                      padding: const EdgeInsets.all(4.0),
                      child: Icon(
                        _hidePhoneNumbers ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                        color: _hidePhoneNumbers ? const Color(0xFF94A3B8) : const Color(0xFF38BDF8),
                        size: 18,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 36,
              child: TextField(
                controller: _searchController,
                style: const TextStyle(color: Colors.white, fontSize: 12),
                decoration: InputDecoration(
                  hintText: 'Cari pesan / pengirim...',
                  hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                  prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 16),
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  contentPadding: EdgeInsets.zero,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ] else ...[
            Row(
              children: [
                const Icon(Icons.inbox_rounded, color: Color(0xFF38BDF8), size: 20),
                const SizedBox(width: 8),
                const Text('Kotak Masuk Pesanan WhatsApp', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                const Spacer(),
                Tooltip(
                  message: _hidePhoneNumbers ? 'Tampilkan Nomor HP' : 'Sembunyikan Nomor HP',
                  child: IconButton(
                    icon: Icon(
                      _hidePhoneNumbers ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                      color: _hidePhoneNumbers ? const Color(0xFF94A3B8) : const Color(0xFF38BDF8),
                      size: 20,
                    ),
                    tooltip: _hidePhoneNumbers ? 'Tampilkan Nomor HP' : 'Sembunyikan Nomor HP',
                    onPressed: _toggleHidePhoneNumbers,
                  ),
                ),
                const SizedBox(width: 6),
                SizedBox(
                  width: 220,
                  height: 36,
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: InputDecoration(
                      hintText: 'Cari pesan / pengirim...',
                      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 16),
                      filled: true,
                      fillColor: const Color(0xFF0F172A),
                      contentPadding: EdgeInsets.zero,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),

          // Filter chips wrapped in SingleChildScrollView for mobile responsiveness
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildFilterChip('all', 'Semua'),
                const SizedBox(width: 8),
                _buildFilterChip('pending', 'Menunggu Diproses'),
                const SizedBox(width: 8),
                _buildFilterChip('processed', 'Sudah Jadi PO'),
                const SizedBox(width: 8),
                _buildFilterChip('expense', 'Pengeluaran / Biaya'),
                const SizedBox(width: 8),
                _buildFilterChip('dismissed', 'Diabaikan / Bukan Order'),
              ],
            ),
          ),
          if (settings.whitelistContacts.isNotEmpty) ...[
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildContactFilterChip(null, 'Semua Kontak'),
                  ...settings.whitelistContacts.map((c) {
                    final phone = (c['phone'] ?? '').trim();
                    final name = (c['name'] ?? '').trim();
                    final label = name.isNotEmpty ? name : '+$phone';
                    return Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: _buildContactFilterChip(phone, label, role: c['role']),
                    );
                  }),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),

          // List of incoming chats
          Expanded(
            child: StreamBuilder<List<IncomingPoChat>>(
              stream: (_selectedContactPhone != null && _selectedContactPhone!.isNotEmpty)
                  ? _firebaseService.streamIncomingPoChatsByPhone(_selectedContactPhone!)
                  : _firebaseService.streamIncomingPoChats(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)));
                }

                final allChats = snapshot.data ?? [];

                // Trigger Auto-PO processing if toggle is ON
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _checkAndAutoProcess(allChats, settings);
                });

                final query = _searchController.text.trim().toLowerCase();
                final filteredChats = allChats.where((chat) {
                  if (_selectedStatusFilter != 'all') {
                    if (_selectedStatusFilter == 'transfer') {
                      if (!chat.isTransferSlip && chat.messageType != 'TRANSFER_SLIP') return false;
                    } else if (_selectedStatusFilter == 'expense') {
                      if (!chat.isExpense) return false;
                    } else if (_selectedStatusFilter == 'processed') {
                      // Tab "Sudah Jadi PO" HANYA untuk pesanan order yang selesai diproses jadi Faktur
                      if (chat.isExpense) return false;
                      if (chat.isTransferSlip && !chat.isOrderDetected) return false;
                      if (chat.status != 'processed') return false;
                    } else if (_selectedStatusFilter == 'pending') {
                      // Tab "Menunggu Diproses" untuk order & transfer pending (termasuk menunggu klarifikasi WA, bukan pengeluaran)
                      if (chat.isExpense) return false;
                      if (chat.status != 'pending' && chat.status != 'awaiting_clarification') return false;
                    } else if (_selectedStatusFilter == 'dismissed') {
                      if (chat.isExpense) return false;
                      if (chat.status != 'dismissed') return false;
                    } else if (chat.status != _selectedStatusFilter) {
                      return false;
                    }
                  }
                  if (query.isNotEmpty) {
                    return chat.senderName.toLowerCase().contains(query) ||
                        chat.senderPhone.contains(query) ||
                        chat.messageText.toLowerCase().contains(query);
                  }
                  return true;
                }).toList();

                if (filteredChats.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _selectedStatusFilter == 'expense' ? Icons.outbox_rounded : Icons.chat_bubble_outline_rounded,
                          color: const Color(0xFF64748B).withOpacity(0.5),
                          size: 48,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _selectedStatusFilter == 'expense'
                              ? 'Belum ada bukti pengeluaran operasional.'
                              : 'Belum ada chat pesanan masuk.',
                          style: const TextStyle(color: Color(0xFF94A3B8)),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _selectedStatusFilter == 'expense'
                              ? 'Bukti transfer biaya operasional (bongkar muat, bensin, solar) akan tampil di sini.'
                              : 'Chat WhatsApp yang masuk dari nomor terdaftar akan tampil di sini secara real-time.',
                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                        ),
                        if (_selectedStatusFilter != 'expense') ...[
                          const SizedBox(height: 14),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF38BDF8),
                              side: const BorderSide(color: Color(0xFF38BDF8)),
                            ),
                            onPressed: _simulateIncomingChat,
                            icon: const Icon(Icons.science_outlined, size: 16),
                            label: const Text('Buat Simulasi Pesanan', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ],
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: filteredChats.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final chat = filteredChats[idx];
                    return _buildChatItemCard(chat, isMobile: isMobile);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  DateTime _extractTransferDateTime(IncomingPoChat chat) {
    final rawDate = (chat.transferInfo?['rawDate'] ?? '').toString().trim();
    final rawOcr = (chat.transferInfo?['rawOcrText'] ?? chat.quotedOcrText ?? '').toString();
    final combined = '$rawDate\n$rawOcr\n${chat.messageText}\n${chat.caption ?? ""}'.trim();

    // 0. Prioritaskan rawDate yang sudah diekstrak parser struk jika valid (e.g. "24/11/2026")
    if (rawDate.isNotEmpty) {
      final rawDmy = RegExp(r'([0-3]?[0-9])[\/\-\.]([0-1]?[0-9])[\/\-\.]([0-9]{2,4})').firstMatch(rawDate);
      if (rawDmy != null) {
        final d = int.tryParse(rawDmy.group(1)!) ?? 1;
        final m = int.tryParse(rawDmy.group(2)!) ?? 1;
        var y = int.tryParse(rawDmy.group(3)!) ?? DateTime.now().year;
        if (y < 100) y += 2000;
        return DateTime(y, m, d, 12, 0, 0);
      }
    }

    // 1. Time matcher: "18:05:55" or "15:50:16" or "18:05"
    int hr = 12, min = 0, sec = 0;
    final timeMatch = RegExp(
            r'(?:Jam|Pukul|Waktu|Time)?\s*[:=]?\s*([0-2]?[0-9])[:.]([0-5][0-9])(?:[:.]([0-5][0-9]))?',
            caseSensitive: false)
        .firstMatch(combined);
    if (timeMatch != null) {
      hr = int.tryParse(timeMatch.group(1)!) ?? 12;
      min = int.tryParse(timeMatch.group(2)!) ?? 0;
      if (timeMatch.group(3) != null) {
        sec = int.tryParse(timeMatch.group(3)!) ?? 0;
      }
    }

    // 2. Format DD/MM/YYYY or DD-MM-YYYY (e.g. "03/11/2026")
    final dmyMatch = RegExp(
            r'(?:Tanggal|Tgl|Date)?\s*[:=]?\s*([0-3]?[0-9])[\/\-\.]([0-1]?[0-9])[\/\-\.]([0-9]{2,4})',
            caseSensitive: false)
        .firstMatch(combined);
    if (dmyMatch != null) {
      final d = int.tryParse(dmyMatch.group(1)!) ?? 1;
      final m = int.tryParse(dmyMatch.group(2)!) ?? 1;
      var y = int.tryParse(dmyMatch.group(3)!) ?? DateTime.now().year;
      if (y < 100) y += 2000;
      return DateTime(y, m, d, hr, min, sec);
    }

    // 3. Format "30 Okt 2026" or "3 November 2026"
    final months = {
      'jan': 1, 'januari': 1, 'january': 1,
      'feb': 2, 'februari': 2, 'february': 2,
      'mar': 3, 'maret': 3, 'march': 3,
      'apr': 4, 'april': 4,
      'mei': 5, 'may': 5,
      'jun': 6, 'juni': 6, 'june': 6,
      'jul': 7, 'juli': 7, 'july': 7,
      'agu': 8, 'agust': 8, 'agustus': 8, 'aug': 8, 'august': 8,
      'sep': 9, 'september': 9,
      'okt': 10, 'oktober': 10, 'oct': 10, 'october': 10,
      'nop': 11, 'nov': 11, 'november': 11,
      'des': 12, 'desember': 12, 'dec': 12, 'december': 12,
    };

    final textMonthMatch = RegExp(r'([0-3]?[0-9])\s+([A-Za-z]{3,9})\s+([0-9]{2,4})').firstMatch(combined);
    if (textMonthMatch != null) {
      final d = int.tryParse(textMonthMatch.group(1)!) ?? 1;
      final mStr = textMonthMatch.group(2)!.toLowerCase();
      final m = months[mStr] ?? (mStr.length >= 3 ? months[mStr.substring(0, 3)] : null) ?? 1;
      var y = int.tryParse(textMonthMatch.group(3)!) ?? DateTime.now().year;
      if (y < 100) y += 2000;
      return DateTime(y, m, d, hr, min, sec);
    }

    return chat.receivedAt;
  }

  static const List<String> _bankTermsBlacklist = [
    'CREDIT', 'DEBIT', 'BANK', 'ACCOUNT', 'REKENING', 'CENTRAL', 'ASIA',
    'ADMIN', 'FEE', 'TOTAL', 'AMOUNT', 'TRANSFER', 'TRSF', 'BI-FAST', 'BCA',
    'BRI', 'MANDIRI', 'BNI', 'SEABANK', 'SWITCHING', 'SUCCESS', 'RECEIPT',
    'TELLER', 'PENYETOR', 'SALDO', 'BIAYA', 'BUKTI', 'KLIKBCA', 'LIVIN',
    'BRIMO', 'WONDR', 'TRANSACTION', 'FUND', 'TYPE', 'DATE', 'NOW', 'PLEASE',
    'KEEP', 'THANK', 'INTERNET', 'BANKING', 'CONTACT', 'PUTRA', 'FIVA', 'SEJAHTERA',
    '2306039099', 'SUBTOTAL', 'SUBT', 'DISKON', 'PPN', 'INVOICE', 'FAKTUR', 'ON SUBT', 'PT ON'
  ];

  static bool _isBankBlacklisted(String text) {
    final clean = text.toUpperCase().trim();
    if (clean.length < 3) return true;
    for (final term in _bankTermsBlacklist) {
      if (clean == term || clean.startsWith('$term ') || clean.endsWith(' $term') || clean.contains(' $term ')) {
        return true;
      }
    }
    if (RegExp(r'eree|anee|oops|[.\-_]{2,}').hasMatch(clean.toLowerCase())) return true;
    return false;
  }

  Future<void> _confirmTransferPayment(IncomingPoChat chat, String invoiceNo) async {
    await _confirmTransferPayments(chat, [invoiceNo]);
  }

  Future<void> _confirmTransferPayments(IncomingPoChat chat, List<String> invoiceNos) async {
    final invList = invoiceNos
        .map((e) => e.replaceAll('#', '').trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (invList.isEmpty) return;

    try {
      final transferDateTime = _extractTransferDateTime(chat);
      final double totalPayFromSlip = ((chat.transferInfo?['amount'] as num?) ?? 0).toDouble();
      final bankName = (chat.transferInfo?['bank'] ?? 'Transfer').toString();
      final currencyFormatter = NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

      double remainingPool = totalPayFromSlip;
      double totalAppliedPay = 0.0;
      double excessBalance = 0.0;
      final List<String> settledInvs = [];
      final List<Map<String, dynamic>> newAllocations = [];
      final List<String> learnedClues = [];
      final Set<String> learnedKeys = {};

      String primaryCustName = '';
      String primaryCustomerId = '';
      bool lastWillBeLunas = true;
      double lastRemainingAfter = 0.0;

      for (int idx = 0; idx < invList.length; idx++) {
        final invClean = invList[idx];
        final isLast = idx == invList.length - 1;

        final trDoc = await FirebaseFirestore.instance.collection('transactions').doc(invClean).get();
        final recSnap = await FirebaseFirestore.instance.collection('receivables').where('noInvoice', isEqualTo: invClean).get();

        if (!trDoc.exists && recSnap.docs.isEmpty) {
          if (invList.length == 1 && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Faktur #$invClean tidak ditemukan di database transaksi maupun piutang.'),
                backgroundColor: Colors.redAccent,
              ),
            );
            return;
          }
          continue;
        }

        final trData = trDoc.exists ? (trDoc.data() ?? {}) : <String, dynamic>{};
        String custName = '';
        if (trDoc.exists) {
          custName = (trData['aliasName'] != null && trData['aliasName'].toString().isNotEmpty)
              ? trData['aliasName'].toString()
              : (trData['customerName'] ?? 'Pelanggan').toString();
        }
        if (custName.isEmpty && recSnap.docs.isNotEmpty) {
          custName = (recSnap.docs.first.data()['toko'] ?? 'Pelanggan').toString();
        }
        if (primaryCustName.isEmpty && custName.isNotEmpty) primaryCustName = custName;
        if (primaryCustomerId.isEmpty && (trData['customerId'] ?? '').toString().isNotEmpty) {
          primaryCustomerId = trData['customerId'].toString();
        }

        // 1. Ambil data piutang untuk perhitungan cicilan vs lunas
        double effectiveNominal = ((trData['grandTotal'] ?? 0) as num).toDouble();
        final double returnAmt = ((trData['returnAmount'] ?? 0) as num).toDouble();
        if (returnAmt > 0 && effectiveNominal > returnAmt) {
          effectiveNominal = effectiveNominal - returnAmt;
        }
        double currentPaid = 0.0;
        DocumentReference? targetRecRef;

        if (recSnap.docs.isNotEmpty) {
          final recDoc = recSnap.docs.first;
          targetRecRef = recDoc.reference;
          final recData = recDoc.data();
          effectiveNominal = ((recData['nominal'] ?? recData['totalTagihan'] ?? effectiveNominal) as num).toDouble();
          if (recData['paidAmount'] != null) {
            currentPaid = ((recData['paidAmount']) as num).toDouble();
          } else if (recData['payments'] is List) {
            final list = recData['payments'] as List;
            currentPaid = list.fold<double>(0.0, (acc, p) => acc + (((p as Map)['amount'] as num?)?.toDouble() ?? 0.0));
          }
        }

        final double unpaidOnThisInv = (effectiveNominal - currentPaid).clamp(0.0, double.infinity);
        double effectivePay = 0.0;

        if (totalPayFromSlip > 0) {
          if (invList.length == 1) {
            if (totalPayFromSlip >= unpaidOnThisInv && unpaidOnThisInv > 0) {
              effectivePay = unpaidOnThisInv;
              excessBalance = totalPayFromSlip - unpaidOnThisInv;
            } else {
              effectivePay = totalPayFromSlip;
              excessBalance = 0.0;
            }
          } else {
            if (remainingPool <= 0 && idx > 0) break;
            if (!isLast) {
              effectivePay = (remainingPool >= unpaidOnThisInv && unpaidOnThisInv > 0)
                  ? unpaidOnThisInv
                  : remainingPool;
            } else {
              if (remainingPool >= unpaidOnThisInv && unpaidOnThisInv > 0) {
                effectivePay = unpaidOnThisInv;
                final double rawExcess = remainingPool - unpaidOnThisInv;
                excessBalance = rawExcess > 150 ? rawExcess : 0.0;
              } else {
                // Jika selisih pembulatan <= Rp 150 pada faktur terakhir batch gabungan, anggap klop lunas
                effectivePay = (unpaidOnThisInv - remainingPool).abs() <= 150 ? unpaidOnThisInv : remainingPool;
                excessBalance = 0.0;
              }
            }
            remainingPool = (remainingPool - effectivePay).clamp(0.0, double.infinity);
          }
        } else {
          effectivePay = unpaidOnThisInv;
          excessBalance = 0.0;
        }

        final double newPaidAmount = currentPaid + effectivePay;
        final bool willBeLunas = newPaidAmount >= (effectiveNominal - 1.0);
        final double remainingAfter = willBeLunas ? 0.0 : (effectiveNominal - newPaidAmount);
        lastWillBeLunas = willBeLunas;
        lastRemainingAfter = remainingAfter;
        totalAppliedPay += effectivePay;

        final paymentItem = {
          'id': 'pay_${DateTime.now().millisecondsSinceEpoch}_$idx',
          'amount': effectivePay,
          'date': Timestamp.fromDate(transferDateTime),
          'note': willBeLunas
              ? 'Pelunasan manual via WA Gateway ($bankName)'
              : 'Cicilan manual via WA Gateway ($bankName) - Sisa ${currencyFormatter.format(remainingAfter)}',
          'paymentMethod': 'Transfer $bankName',
          'receiptUrl': chat.imageUrl ?? '',
          'createdAt': Timestamp.now(),
        };

        // 2. Sinkronisasi ke koleksi receivables
        if (targetRecRef != null) {
          await targetRecRef.update({
            'isLunas': willBeLunas,
            'paidAmount': newPaidAmount,
            'payments': FieldValue.arrayUnion([paymentItem]),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }

        // 3. Update koleksi transactions jika dokumen transaksi ada
        if (trDoc.exists) {
          await FirebaseFirestore.instance.collection('transactions').doc(invClean).update({
            'statusTransfer': willBeLunas ? 'PAID' : 'PARTIAL',
            if (willBeLunas) 'transferDate': Timestamp.fromDate(transferDateTime),
            if (chat.imageUrl != null) 'transferReceiptUrl': chat.imageUrl,
            'transferBankDetails': {
              if (chat.transferInfo != null) ...chat.transferInfo!,
              'amount': effectivePay,
              'isPartial': !willBeLunas,
              'remaining': remainingAfter,
              'totalPaid': newPaidAmount,
              'totalTagihan': effectiveNominal,
              'transferDate': transferDateTime.toIso8601String(),
              'settledAt': DateTime.now().toIso8601String(),
              'settleSource': invList.length > 1 ? 'WA_GATEWAY_MULTI_LINK' : 'WA_GATEWAY_MANUAL_LINK',
            },
          });
        }

        settledInvs.add(invClean);
        newAllocations.add({
          'invoiceNo': invClean,
          'amount': effectivePay,
          'settledAt': DateTime.now().toIso8601String(),
        });

        // 5. 🧠 ENGINE SELF-LEARNING (ESL): Pelajari identitas perbankan pengirim secara terstruktur & aman
        try {
          final info = chat.transferInfo ?? {};
          final senderSlip = (info['senderNameFromSlip'] ?? '').toString().trim();
          final senderAcc = (info['senderAccount'] ?? info['penyetorId'] ?? '').toString().trim();
          final bankNameFromSlip = (info['bank'] ?? 'TRANSFER').toString().trim();

          final bool isSenderValid = senderSlip.isNotEmpty &&
              senderSlip.length >= 3 &&
              !_isBankBlacklisted(senderSlip) &&
              !RegExp(r'^\d+$').hasMatch(senderSlip) &&
              senderSlip.toUpperCase() != custName.toUpperCase();

          final String cleanAccDigits = senderAcc.replaceAll(RegExp(r'\D'), '');
          final bool isAccValid = cleanAccDigits.length >= 3 && !cleanAccDigits.contains('2306039099');

          if (isSenderValid || isAccValid) {
            final String ruleKeyword = isSenderValid ? senderSlip.toUpperCase() : cleanAccDigits;
            final String dedupKey = '$custName|$ruleKeyword';
            if (!learnedKeys.contains(dedupKey)) {
              learnedKeys.add(dedupKey);
              final rulesCol = FirebaseFirestore.instance.collection('ai_knowledge_rules');
              final existingSnap = await rulesCol
                  .where('mappedValue', isEqualTo: custName)
                  .where('keyword', isEqualTo: ruleKeyword)
                  .limit(1)
                  .get();

              if (existingSnap.docs.isEmpty) {
                await rulesCol.add({
                  'type': 'bank_transfer_profile',
                  'keyword': ruleKeyword,
                  'mappedValue': custName,
                  'targetId': trData['customerId'] ?? '',
                  'bankName': bankNameFromSlip,
                  'accountNumber': isAccValid ? cleanAccDigits : null,
                  'status': 'approved',
                  'createdAt': FieldValue.serverTimestamp(),
                  'updatedBy': 'ESL_LEARNER_CONFIRMED',
                  'metadata': {
                    'sourceSlip': bankNameFromSlip,
                    'sourceInvoice': invClean,
                    'learnedAt': DateTime.now().toIso8601String(),
                  }
                });
                learnedClues.add(ruleKeyword);
                debugPrint('[ESL BANK PROFILE] 🏛️ Profil transfer dipelajari: "$ruleKeyword" (${isAccValid ? cleanAccDigits : "-"}) -> "$custName"');
              }
            }
          }
        } catch (eslErr) {
          debugPrint('[ESL LEARNER WARNING] $eslErr');
        }
      }

      if (settledInvs.isEmpty) return;

      // 4. Update koleksi incoming_po_chats ONCE
      final updatedTransferInfo = Map<String, dynamic>.from(chat.transferInfo ?? {});
      if (excessBalance > 0) {
        updatedTransferInfo['amount'] = excessBalance;
        updatedTransferInfo['originalAmount'] = totalPayFromSlip;
        updatedTransferInfo['allocatedInvoices'] = [
          ...((chat.transferInfo?['allocatedInvoices'] as List?) ?? []),
          ...newAllocations,
        ];
      }
      final bool isSlipFullyUsed = excessBalance <= 0;
      final String matchedDisplay = settledInvs.join(', #');
      await FirebaseFirestore.instance.collection('incoming_po_chats').doc(chat.id).update({
        'status': isSlipFullyUsed ? 'processed' : 'pending',
        'isPaymentApplied': isSlipFullyUsed,
        'messageType': 'TRANSFER_SLIP',
        'matchedInvoiceNo': isSlipFullyUsed ? matchedDisplay : null,
        if (settledInvs.length > 1) 'matchedInvoiceNos': settledInvs,
        'isPartialPayment': !lastWillBeLunas,
        'remainingAmount': isSlipFullyUsed ? lastRemainingAfter : excessBalance,
        if (excessBalance > 0 || settledInvs.length > 1) 'transferInfo': updatedTransferInfo,
        'processedAt': FieldValue.serverTimestamp(),
      });

      // 4b. Kirim 1 konfirmasi WA gabungan + info sisa piutang customer ke pengirim (jika OFFICE)
      if (chat.senderPhone.isNotEmpty || chat.senderJid.isNotEmpty) {
        try {
          final slipBank = (chat.transferInfo?['bank'] ?? 'TRANSFER').toString();
          await FirebaseFirestore.instance.collection('wa_bot_session').doc('gateway_command').set({
            'command': 'SEND_PAYMENT_CONFIRMATION',
            'invoiceNo': settledInvs.first,
            'invoiceNos': settledInvs,
            'amount': totalAppliedPay > 0 ? totalAppliedPay : totalPayFromSlip,
            'bank': slipBank,
            'isPartial': !lastWillBeLunas,
            'remaining': lastRemainingAfter,
            'senderJid': chat.senderJid,
            'senderPhone': chat.senderPhone,
            'senderName': chat.senderName,
            'imageUrl': chat.imageUrl ?? chat.quotedImageUrl ?? '',
            'customerId': primaryCustomerId,
            'customerName': primaryCustName,
            'executed': false,
            'createdAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {}
      }

      if (excessBalance > 0 && mounted) {
        final nextChat = chat.copyWith(
          transferInfo: updatedTransferInfo,
          remainingAmount: excessBalance,
        );
        _showExcessBalanceDialog(
          context,
          nextChat,
          settledInvs.last,
          totalAppliedPay,
          excessBalance,
          primaryCustName,
        );
      }

      if (mounted) {
        final eslMsg = learnedClues.isNotEmpty
            ? '\n🧠 [ESL] ${learnedClues.length} pola transfer (${learnedClues.take(3).join(', ')}${learnedClues.length > 3 ? '...' : ''}) otomatis disimpan ke memori AI.'
            : '';
        if (settledInvs.length > 1) {
          final invTags = settledInvs.map((e) => '#$e').join(' + ');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('🎉 ${settledInvs.length} Faktur ($invTags) milik $primaryCustName berhasil dilunasi! Total: ${currencyFormatter.format(totalAppliedPay)}.$eslMsg'),
              backgroundColor: const Color(0xFF059669),
              duration: const Duration(seconds: 4),
            ),
          );
        } else if (lastWillBeLunas) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('🎉 Pembayaran Faktur #${settledInvs.first} ($primaryCustName) LUNAS PENUH! Bukti transfer tersimpan.$eslMsg'),
              backgroundColor: const Color(0xFF059669),
              duration: const Duration(seconds: 4),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('💳 Pembayaran Cicilan ${currencyFormatter.format(totalAppliedPay)} dicatat ke Faktur #${settledInvs.first} ($primaryCustName). Sisa Tagihan: ${currencyFormatter.format(lastRemainingAfter)}$eslMsg'),
              backgroundColor: const Color(0xFF0284C7),
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal verifikasi pembayaran: ${sanitizeErrorMessage(e)}'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  void _showReceiptImageDialog(BuildContext context, String imageUrl, String title) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 600, maxHeight: 750),
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                      overflow: TextOverflow.ellipsis,
                    ),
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
                    minScale: 0.5,
                    maxScale: 4.0,
                    child: Builder(
                      builder: (context) {
                        final memBytes = KtpCacheManager.peekMemoryCache(imageUrl);
                        if (memBytes != null) {
                          return Image.memory(memBytes, fit: BoxFit.contain);
                        }
                        return Image.network(
                          imageUrl,
                          fit: BoxFit.contain,
                          loadingBuilder: (context, child, loadingProgress) {
                            if (loadingProgress == null) {
                              KtpCacheManager.getOrFetchKtpImage(customerId: 'receipt', imageUrl: imageUrl).catchError((_) {});
                              return child;
                            }
                            return const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)));
                          },
                          errorBuilder: (_, __, ___) => const Center(
                            child: Text('Gagal memuat gambar.', style: TextStyle(color: Colors.redAccent)),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCachedThumbnail({
    required String imageUrl,
    required double width,
    required double height,
    BoxFit fit = BoxFit.cover,
    double iconSize = 24,
  }) {
    final mem = KtpCacheManager.peekMemoryCache(imageUrl);
    if (mem != null) {
      return Image.memory(mem, width: width, height: height, fit: fit);
    }
    return FutureBuilder<KtpCacheResult?>(
      future: KtpCacheManager.getOrFetchKtpImage(customerId: 'receipt', imageUrl: imageUrl),
      builder: (context, snapshot) {
        if (snapshot.hasData && snapshot.data != null) {
          return Image.memory(snapshot.data!.bytes, width: width, height: height, fit: fit);
        }
        return Image.network(
          imageUrl,
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (_, __, ___) => Container(
            width: width,
            height: height,
            color: const Color(0xFF334155),
            child: Icon(Icons.broken_image_rounded, color: const Color(0xFF64748B), size: iconSize),
          ),
        );
      },
    );
  }

  Future<void> _showLinkToInvoiceDialog(BuildContext context, IncomingPoChat chat) async {
    String detectedHint = (chat.transferInfo?['customerHint'] ?? '').toString().trim();
    if (detectedHint.isEmpty || RegExp(r'^\d+$').hasMatch(detectedHint)) {
      final senderSlip = (chat.transferInfo?['senderNameFromSlip'] ?? '').toString().trim();
      if (senderSlip.isNotEmpty && !RegExp(r'^\d+$').hasMatch(senderSlip)) {
        detectedHint = senderSlip;
      }
    }

    final allText = '${chat.messageText} ${chat.caption ?? ''} ${chat.rawOcrText ?? ''} ${chat.transferInfo?['rawOcrText'] ?? ''}';
    if (detectedHint.isEmpty || RegExp(r'^\d+$').hasMatch(detectedHint)) {
      // Coba cari suffix nama perusahaan: e.g. "GRIYA FROZEN FOOD CV"
      final coSuffix = RegExp(r"\b([A-Za-z0-9 &.,'-]{3,35})[ \t]+(CV|PT|UD|TOKO)\b", caseSensitive: false).firstMatch(allText);
      if (coSuffix != null) {
        final co = coSuffix.group(0)!.trim();
        final up = co.toUpperCase();
        if (!up.contains('FIVA') && !up.contains('SEJAHTERA') && !up.contains('PUTRA')) {
          detectedHint = co;
        }
      }
    }

    if (detectedHint.isEmpty || RegExp(r'^\d+$').hasMatch(detectedHint)) {
      // Coba cari prefix nama perusahaan: e.g. "CV GRIYA MAKMUR"
      final coMatch = RegExp(r"\b(CV|PT|UD|TOKO)[ \t]+([A-Za-z0-9 &.,'-]{3,35})\b", caseSensitive: false).firstMatch(allText);
      if (coMatch != null) {
        final co = coMatch.group(0)!.trim();
        final up = co.toUpperCase();
        if (!up.contains('FIVA') && !up.contains('SEJAHTERA') && !up.contains('PUTRA')) {
          detectedHint = co;
        }
      }
    }

    if (detectedHint.isEmpty || RegExp(r'^\d+$').hasMatch(detectedHint)) {
      final berita = (chat.transferInfo?['berita'] ?? '').toString().trim();
      if (berita.isNotEmpty && berita.length >= 4) {
        final cleanB = berita.replaceAll(RegExp(r'\b(dari|ke|transfer|pembayaran|byr|bi-fast|an)\b', caseSensitive: false), '').trim();
        if (cleanB.length >= 3) detectedHint = cleanB;
      }
    }

    if (detectedHint.isEmpty && (chat.messageType == 'TRANSFER_SLIP_REPLY' || chat.isQuotedReply || chat.messageText.length <= 40)) {
      final mt = chat.messageText.trim();
      final up = mt.toUpperCase();
      if (!up.contains('FIVA') && !up.contains('SEJAHTERA') && !up.contains('BUKTI') && !up.contains('TRANSFER')) {
        detectedHint = mt;
      }
    }

    final initialQuery = (chat.matchedInvoiceNo != null && chat.matchedInvoiceNo!.isNotEmpty)
        ? chat.matchedInvoiceNo!
        : detectedHint;
    final searchCtrl = TextEditingController(text: initialQuery);
    final Set<String> selectedInvs = {};
    if (chat.matchedInvoiceNo != null && chat.matchedInvoiceNo!.isNotEmpty) {
      for (final part in chat.matchedInvoiceNo!.split(RegExp(r'[,+\s]+'))) {
        final clean = part.replaceAll('#', '').trim();
        if (clean.isNotEmpty) selectedInvs.add(clean);
      }
    }

    final List<Map<String, dynamic>> wavisMultiMatches = [];
    final rawSuggestedMulti = chat.transferInfo?['suggestedMultiMatches'];
    if (rawSuggestedMulti is List) {
      for (final item in rawSuggestedMulti) {
        if (item is Map) {
          wavisMultiMatches.add(Map<String, dynamic>.from(item));
        }
      }
    }
    if (selectedInvs.isEmpty && wavisMultiMatches.isNotEmpty) {
      final firstNos = wavisMultiMatches.first['invoiceNos'];
      if (firstNos is List) {
        for (final no in firstNos) {
          final clean = no.toString().replaceAll('#', '').trim();
          if (clean.isNotEmpty) selectedInvs.add(clean);
        }
      }
    }
    bool hasAppliedInitialAutoSelect = selectedInvs.isNotEmpty;

    double targetAmount = ((chat.transferInfo?['amount'] as num?) ?? 0).toDouble();
    if (targetAmount <= 0 && chat.quotedOcrText != null && chat.quotedOcrText!.isNotEmpty) {
      final amtMatch = RegExp(r'Rp\s*([0-9.,]+)', caseSensitive: false).firstMatch(chat.quotedOcrText!);
      if (amtMatch != null) {
        final rawNum = amtMatch.group(1)!.replaceAll('.', '').replaceAll(',', '.');
        targetAmount = double.tryParse(rawNum) ?? 0;
      }
    }

    // Trigger sinkronisasi piutang agar data selalu terbaru
    final recProvider = Provider.of<ReceivableProvider>(context, listen: false);
    recProvider.fetchReceivables();

    final currencyFormatter = NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

    await showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return Dialog(
            backgroundColor: const Color(0xFF0F172A),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 580, maxHeight: 650),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.link_rounded, color: Color(0xFF38BDF8), size: 22),
                          SizedBox(width: 8),
                          Text('Tautkan Bukti Transfer ke Faktur', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white70),
                        onPressed: () => Navigator.pop(dialogCtx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (chat.transferInfo != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF064E3B).withOpacity(0.3),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF059669)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.account_balance_rounded, color: Color(0xFF34D399), size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Bank: ${chat.transferInfo?['bank'] ?? '-'} | Nominal: ${currencyFormatter.format(targetAmount)}',
                                  style: const TextStyle(color: Color(0xFF6EE7B7), fontWeight: FontWeight.bold, fontSize: 12),
                                ),
                                if ((chat.transferInfo?['berita'] ?? '').toString().isNotEmpty)
                                  Text(
                                    'Berita: "${chat.transferInfo?['berita']}"',
                                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  TextField(
                    controller: searchCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Cari Nomor Faktur / Nama Toko',
                      hintText: 'e.g. 638 atau AW FF',
                      labelStyle: const TextStyle(color: Color(0xFF38BDF8)),
                      hintStyle: const TextStyle(color: Color(0xFF64748B)),
                      prefixIcon: const Icon(Icons.search, color: Color(0xFF38BDF8)),
                      suffixIcon: searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, color: Colors.white60, size: 18),
                              onPressed: () {
                                searchCtrl.clear();
                                setDialogState(() {});
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 12),
                  const Text('Pilih 1 atau beberapa faktur tertunggak untuk dilunasi:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Consumer2<ReceivableProvider, TransactionProvider>(
                      builder: (context, recProv, trProv, _) {
                        final Map<String, _InvoiceLinkCandidate> candidateMap = {};

                        // 1. Ambil data Kartu Piutang (HANYA faktur yang BELUM lunas & TIDAK di-lock)
                        for (final r in recProv.receivables) {
                          final cleanNo = r.noInvoice.replaceAll('#', '').trim();
                          if (cleanNo.isEmpty || r.isLunas || r.isLocked) continue;
                          final rem = r.remainingAmount;
                          final isExact = targetAmount > 0 &&
                              (((r.nominal - targetAmount).abs() <= 100) || ((rem - targetAmount).abs() <= 100));
                          candidateMap[cleanNo] = _InvoiceLinkCandidate(
                            invoiceNo: cleanNo,
                            customerName: r.toko,
                            city: r.kota,
                            totalAmount: r.nominal,
                            remainingAmount: rem,
                            isUnpaid: true,
                            date: r.tglKirim,
                            isExactMatch: isExact,
                          );
                        }

                        // 2. Lengkapi dari daftar transaksi (faktur baru atau belum ada di piutang, HANYA yang UNPAID, tidak di-lock, & bukan DIPINDAH)
                        for (final t in trProv.transactions) {
                          final cleanNo = t.invoiceNo.replaceAll('#', '').trim();
                          if (cleanNo.isEmpty ||
                              t.isLocked ||
                              t.status == 'DIPINDAH' ||
                              t.grandTotal <= 0 ||
                              t.statusTransfer.toUpperCase() == 'PAID') continue;
                          if (!candidateMap.containsKey(cleanNo)) {
                            final netTotal = (t.grandTotal - t.returnAmount).clamp(0.0, double.infinity);
                            final isExact = targetAmount > 0 && ((netTotal - targetAmount).abs() <= 100);
                            candidateMap[cleanNo] = _InvoiceLinkCandidate(
                              invoiceNo: cleanNo,
                              customerName: (t.aliasName.isNotEmpty ? t.aliasName : t.customerName).trim(),
                              city: t.city,
                              totalAmount: netTotal,
                              remainingAmount: netTotal,
                              isUnpaid: true,
                              date: t.deliveryDate ?? t.date,
                              isExactMatch: isExact,
                            );
                          }
                        }

                        if (recProv.isLoading && candidateMap.isEmpty) {
                          return const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)));
                        }

                        // Hitung fallback rekomendasi gabungan live di Flutter jika struk lama belum membawa suggestedMultiMatches dari W.A.V.I.S
                        final List<Map<String, dynamic>> activeMultiMatches = List<Map<String, dynamic>>.from(wavisMultiMatches);
                        if (activeMultiMatches.isEmpty && targetAmount > 0 && !candidateMap.values.any((c) => c.isExactMatch)) {
                          final Map<String, List<_InvoiceLinkCandidate>> byCustomer = {};
                          for (final c in candidateMap.values) {
                            final key = c.customerName.toUpperCase().replaceAll(RegExp(r'\([^)]*\)'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
                            if (key.isEmpty) continue;
                            byCustomer.putIfAbsent(key, () => []).add(c);
                          }
                          for (final entry in byCustomer.entries) {
                            final list = entry.value;
                            if (list.length < 2) continue;
                            list.sort((a, b) => (a.date ?? DateTime(2000)).compareTo(b.date ?? DateTime(2000)));
                            final pool = list.take(20).toList();
                            // Cari pasangan 2 faktur terlebih dahulu, lalu 3 faktur
                            bool found2 = false;
                            for (int i = 0; i < pool.length && activeMultiMatches.length < 3; i++) {
                              for (int j = i + 1; j < pool.length; j++) {
                                final sum2 = pool[i].remainingAmount + pool[j].remainingAmount;
                                if ((sum2 - targetAmount).abs() <= 150) {
                                  activeMultiMatches.add({
                                    'toko': pool[i].customerName,
                                    'invoiceNos': [pool[i].invoiceNo, pool[j].invoiceNo],
                                    'totalNominal': sum2,
                                  });
                                  found2 = true;
                                  break;
                                }
                              }
                            }
                            if (!found2 && pool.length >= 3 && activeMultiMatches.length < 3) {
                              for (int i = 0; i < pool.length && activeMultiMatches.length < 3; i++) {
                                for (int j = i + 1; j < pool.length && activeMultiMatches.length < 3; j++) {
                                  for (int k = j + 1; k < pool.length; k++) {
                                    final sum3 = pool[i].remainingAmount + pool[j].remainingAmount + pool[k].remainingAmount;
                                    if ((sum3 - targetAmount).abs() <= 150) {
                                      activeMultiMatches.add({
                                        'toko': pool[i].customerName,
                                        'invoiceNos': [pool[i].invoiceNo, pool[j].invoiceNo, pool[k].invoiceNo],
                                        'totalNominal': sum3,
                                      });
                                      break;
                                    }
                                  }
                                }
                              }
                            }
                          }
                        }

                        final Set<String> topRecommendedSet = {};
                        if (activeMultiMatches.isNotEmpty) {
                          final nos = activeMultiMatches.first['invoiceNos'];
                          if (nos is List) {
                            for (final n in nos) {
                              final clean = n.toString().replaceAll('#', '').trim();
                              if (clean.isNotEmpty) topRecommendedSet.add(clean);
                            }
                          }
                        }

                        final q = searchCtrl.text.trim().toLowerCase();
                        final filtered = candidateMap.values.where((c) {
                          if (q.isEmpty) return true;
                          return c.invoiceNo.toLowerCase().contains(q) ||
                              c.customerName.toLowerCase().contains(q) ||
                              (c.city != null && c.city!.toLowerCase().contains(q));
                        }).toList();

                        // Urutkan:
                        // 1. Faktur yang sedang tercentang / masuk rekomendasi gabungan paling atas
                        // 2. Nominal Cocok Tepat (Exact Match)
                        // 3. Faktur Belum Lunas (Unpaid)
                        // 4. Tanggal / Nomor Faktur terbaru
                        filtered.sort((a, b) {
                          final aRec = topRecommendedSet.contains(a.invoiceNo) || selectedInvs.contains(a.invoiceNo);
                          final bRec = topRecommendedSet.contains(b.invoiceNo) || selectedInvs.contains(b.invoiceNo);
                          if (aRec && !bRec) return -1;
                          if (!aRec && bRec) return 1;

                          if (a.isExactMatch && !b.isExactMatch) return -1;
                          if (!a.isExactMatch && b.isExactMatch) return 1;

                          if (a.isUnpaid && !b.isUnpaid) return -1;
                          if (!a.isUnpaid && b.isUnpaid) return 1;

                          if (a.date != null && b.date != null) {
                            final cmp = b.date!.compareTo(a.date!);
                            if (cmp != 0) return cmp;
                          }
                          final intNoA = int.tryParse(a.invoiceNo) ?? 0;
                          final intNoB = int.tryParse(b.invoiceNo) ?? 0;
                          if (intNoA != intNoB) {
                            return intNoB.compareTo(intNoA);
                          }
                          return b.invoiceNo.compareTo(a.invoiceNo);
                        });

                        // Opsi A: Auto-select HANYA 1x di awal dan HANYA jika ada tepat 1 faktur unik dengan nominal cocok.
                        // Jika ada >= 2 faktur bernominal kembar (atau setelah user melepas centang), jangan paksa mencentang!
                        final allExactMatches = candidateMap.values.where((c) => c.isExactMatch).toList();
                        final filteredExactMatches = filtered.where((c) => c.isExactMatch).toList();
                        if (!hasAppliedInitialAutoSelect &&
                            selectedInvs.isEmpty &&
                            allExactMatches.length == 1 &&
                            filteredExactMatches.length == 1) {
                          hasAppliedInitialAutoSelect = true;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (selectedInvs.isEmpty && dialogCtx.mounted) {
                              setDialogState(() {
                                selectedInvs.add(filteredExactMatches.first.invoiceNo);
                              });
                            }
                          });
                        } else if (!hasAppliedInitialAutoSelect && allExactMatches.length > 1) {
                          hasAppliedInitialAutoSelect = true;
                        }

                        final double selectedTotal = selectedInvs.fold<double>(
                          0.0,
                          (acc, no) => acc + (candidateMap[no]?.remainingAmount ?? 0.0),
                        );
                        final double diffAmt = targetAmount > 0 ? (targetAmount - selectedTotal) : 0.0;
                        final bool isKlop = targetAmount > 0 && selectedInvs.isNotEmpty && diffAmt.abs() <= 150;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (activeMultiMatches.isNotEmpty) ...[
                              Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF064E3B).withOpacity(0.35),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFF10B981).withOpacity(0.7)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Row(
                                      children: [
                                        Icon(Icons.auto_awesome_rounded, color: Color(0xFF34D399), size: 14),
                                        SizedBox(width: 6),
                                        Text(
                                          'Rekomendasi Gabungan Faktur (KLOP):',
                                          style: TextStyle(color: Color(0xFF6EE7B7), fontWeight: FontWeight.bold, fontSize: 11),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: activeMultiMatches.map((m) {
                                        final List<String> nos = ((m['invoiceNos'] as List?) ?? [])
                                            .map((e) => e.toString().replaceAll('#', '').trim())
                                            .where((e) => e.isNotEmpty)
                                            .toList();
                                        final toko = (m['toko'] ?? '').toString();
                                        final tot = ((m['totalNominal'] as num?) ?? 0).toDouble();
                                        final bool isCurrentlyApplied = nos.isNotEmpty &&
                                            nos.every((n) => selectedInvs.contains(n)) &&
                                            selectedInvs.length == nos.length;
                                        return InkWell(
                                          onTap: () {
                                            setDialogState(() {
                                              hasAppliedInitialAutoSelect = true;
                                              selectedInvs
                                                ..clear()
                                                ..addAll(nos);
                                            });
                                          },
                                          borderRadius: BorderRadius.circular(6),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                            decoration: BoxDecoration(
                                              color: isCurrentlyApplied ? const Color(0xFF059669) : const Color(0xFF0F172A),
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(color: const Color(0xFF34D399)),
                                            ),
                                            child: Text(
                                              '$toko: ${nos.map((n) => '#$n').join(' + ')} (${currencyFormatter.format(tot)})',
                                              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (filteredExactMatches.length > 1 && selectedInvs.isEmpty) ...[
                              Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF78350F).withOpacity(0.35),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.7)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.info_outline_rounded, color: Color(0xFFFBBF24), size: 15),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Ditemukan ${filteredExactMatches.length} faktur dengan nominal identik. Silakan centang nomor faktur yang dimaksud.',
                                        style: const TextStyle(color: Color(0xFFFDE68A), fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            Expanded(
                              child: filtered.isEmpty
                                  ? Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.search_off_rounded, color: Color(0xFF64748B), size: 40),
                                            const SizedBox(height: 8),
                                            Text(
                                              q.isNotEmpty
                                                  ? 'Tidak ada faktur yang cocok dengan "$q".'
                                                  : 'Tidak ada faktur piutang yang ditemukan.',
                                              style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                                              textAlign: TextAlign.center,
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  : ListView.separated(
                                      itemCount: filtered.length,
                                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                                      itemBuilder: (ctx, i) {
                                        final cand = filtered[i];
                                        final isSel = selectedInvs.contains(cand.invoiceNo);
                                        final isExact = cand.isExactMatch;
                                        final isMultiRec = topRecommendedSet.contains(cand.invoiceNo);

                                        return InkWell(
                                          onTap: () => setDialogState(() {
                                            hasAppliedInitialAutoSelect = true;
                                            if (isSel) {
                                              selectedInvs.remove(cand.invoiceNo);
                                            } else {
                                              selectedInvs.add(cand.invoiceNo);
                                            }
                                          }),
                                          borderRadius: BorderRadius.circular(8),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                            decoration: BoxDecoration(
                                              color: isSel
                                                  ? const Color(0xFF0284C7).withOpacity(0.25)
                                                  : ((isExact || isMultiRec) ? const Color(0xFF064E3B).withOpacity(0.35) : const Color(0xFF1E293B)),
                                              borderRadius: BorderRadius.circular(8),
                                              border: Border.all(
                                                color: isSel
                                                    ? const Color(0xFF38BDF8)
                                                    : ((isExact || isMultiRec)
                                                        ? const Color(0xFF10B981)
                                                        : (cand.isUnpaid ? Colors.amber.withOpacity(0.3) : const Color(0xFF334155))),
                                                width: (isExact || isMultiRec) ? 1.5 : 1.0,
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  isSel ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                                  color: isSel
                                                      ? const Color(0xFF38BDF8)
                                                      : ((isExact || isMultiRec) ? const Color(0xFF10B981) : const Color(0xFF64748B)),
                                                  size: 20,
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Expanded(
                                                            child: Text(
                                                              'Faktur #${cand.invoiceNo} - ${cand.customerName}${cand.city != null && cand.city!.isNotEmpty ? " (${cand.city})" : ""}',
                                                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                                              overflow: TextOverflow.ellipsis,
                                                            ),
                                                          ),
                                                          if (isExact || isMultiRec)
                                                            Container(
                                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                              decoration: BoxDecoration(
                                                                color: const Color(0xFF059669),
                                                                borderRadius: BorderRadius.circular(4),
                                                              ),
                                                              child: Row(
                                                                mainAxisSize: MainAxisSize.min,
                                                                children: [
                                                                  const Icon(Icons.stars_rounded, color: Colors.white, size: 12),
                                                                  const SizedBox(width: 4),
                                                                  Text(
                                                                    isExact ? 'NOMINAL COCOK' : 'SARAN GABUNGAN',
                                                                    style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        'Total: ${currencyFormatter.format(cand.totalAmount)}'
                                                        '${cand.remainingAmount > 0 && cand.remainingAmount < cand.totalAmount ? " (Sisa: ${currencyFormatter.format(cand.remainingAmount)})" : ""}'
                                                        '${cand.date != null ? " • Tgl: ${DateFormat('dd-MM-yyyy').format(cand.date!)}" : ""}'
                                                        ' | Status: ${cand.isUnpaid ? "Belum Lunas (UNPAID)" : "Lunas (PAID)"}',
                                                        style: TextStyle(
                                                          color: (isExact || isMultiRec)
                                                              ? const Color(0xFF6EE7B7)
                                                              : (cand.isUnpaid ? Colors.amber : const Color(0xFF34D399)),
                                                          fontSize: 11,
                                                        ),
                                                      ),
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
                            if (selectedInvs.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isKlop ? const Color(0xFF064E3B).withOpacity(0.4) : const Color(0xFF1E293B),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: isKlop ? const Color(0xFF10B981) : const Color(0xFF38BDF8).withOpacity(0.5),
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Terpilih (${selectedInvs.length} Faktur): ${currencyFormatter.format(selectedTotal)}',
                                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (targetAmount > 0)
                                      Text(
                                        isKlop
                                            ? '✅ KLOP (Selisih Rp 0)'
                                            : (diffAmt > 0
                                                ? 'Sisa: ${currencyFormatter.format(diffAmt)}'
                                                : 'Kurang: ${currencyFormatter.format(diffAmt.abs())}'),
                                        style: TextStyle(
                                          color: isKlop ? const Color(0xFF34D399) : (diffAmt > 0 ? Colors.amberAccent : const Color(0xFF38BDF8)),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              height: 44,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: selectedInvs.isNotEmpty ? const Color(0xFF10B981) : const Color(0xFF334155),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                onPressed: selectedInvs.isNotEmpty
                                    ? () {
                                        final chosen = selectedInvs.toList()
                                          ..sort((a, b) => (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0));
                                        Navigator.pop(dialogCtx);
                                        _confirmTransferPayments(chat, chosen);
                                      }
                                    : null,
                                icon: const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
                                label: Text(
                                  selectedInvs.isEmpty
                                      ? 'Pilih Faktur Dahulu'
                                      : (selectedInvs.length == 1
                                          ? 'Konfirmasi Pembayaran Faktur #${selectedInvs.first}'
                                          : 'Konfirmasi ${selectedInvs.length} Faktur (${selectedInvs.map((e) => "#$e").join(" + ")})'),
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFilterChip(String key, String label) {
    final isSelected = _selectedStatusFilter == key;
    Color activeBg = const Color(0xFF0284C7);
    Color activeBorder = const Color(0xFF38BDF8);
    if (key == 'expense') {
      activeBg = const Color(0xFFC2410C);
      activeBorder = const Color(0xFFFB923C);
    }
    return InkWell(
      onTap: () => setState(() => _selectedStatusFilter = key),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? activeBg : const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: isSelected ? activeBorder : const Color(0xFF334155)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : const Color(0xFF94A3B8),
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildContactFilterChip(String? phone, String label, {String? role}) {
    final isSelected = (_selectedContactPhone ?? '') == (phone ?? '');
    final isOffice = (role ?? '').toUpperCase() == 'OFFICE';
    final Color activeBg = phone == null
        ? const Color(0xFF0F766E)
        : (isOffice ? const Color(0xFF6D28D9) : const Color(0xFF0369A1));
    final Color activeBorder = phone == null
        ? const Color(0xFF2DD4BF)
        : (isOffice ? const Color(0xFFA78BFA) : const Color(0xFF38BDF8));

    return InkWell(
      onTap: () => setState(() => _selectedContactPhone = (phone == null || phone.isEmpty) ? null : phone),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? activeBg : const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: isSelected ? activeBorder : const Color(0xFF334155)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              phone == null
                  ? Icons.groups_rounded
                  : (isOffice ? Icons.business_rounded : Icons.person_outline_rounded),
              color: isSelected ? Colors.white : const Color(0xFF94A3B8),
              size: 13,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFFCBD5E1),
                fontSize: 11.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransferSlipCard(IncomingPoChat chat, {bool isMobile = false}) {
    final isProcessed = chat.status == 'processed' || chat.isPaymentApplied;
    final dateStr = DateFormat('dd MMM yyyy, HH:mm').format(chat.receivedAt);
    final bank = (chat.transferInfo?['bank'] ?? 'BANK').toString();
    final double amount = ((chat.transferInfo?['amount'] as num?) ?? 0).toDouble();
    final String berita = (chat.transferInfo?['berita'] ?? '').toString();
    final String customerHint = (chat.transferInfo?['customerHint'] ?? '').toString();
    final String refNumber = (chat.transferInfo?['refNumber'] ?? '').toString();
    final String recipient = (chat.recipientName ?? chat.transferInfo?['recipient'] ?? '').toString();
    final bool isExpense = chat.isExpense;

    final currencyFormatter = NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
    final formattedAmount = currencyFormatter.format(amount);

    // Ekstraksi data lengkap dari struk transfer / OCR
    final String rawDate = (chat.transferInfo?['rawDate'] ?? '').toString().trim();
    final DateTime transferDt = _extractTransferDateTime(chat);
    final String formattedTransferDate = DateFormat('dd-MM-yyyy').format(transferDt);
    final String rawOcr = (chat.transferInfo?['rawOcrText'] ?? chat.quotedOcrText ?? '').toString();

    // Ekstrak jam transaksi dari OCR jika ada
    final timeMatch = RegExp(
      r'(?:Jam|Pukul|Waktu|Time)?\s*[:=]?\s*([0-2]?[0-9][:.][0-5][0-9](?:[:.][0-5][0-9])?)\s*(?:WIB|WITA|WIT)?',
      caseSensitive: false,
    ).firstMatch(rawOcr);
    final String timeStr = timeMatch != null ? timeMatch.group(1)! : '';

    final String displayTransferDate = rawDate.isNotEmpty
        ? (timeStr.isNotEmpty ? '$rawDate • Jam $timeStr WIB' : rawDate)
        : (timeStr.isNotEmpty ? '$formattedTransferDate • Jam $timeStr WIB' : formattedTransferDate);

    // Ekstrak rekening tujuan dari OCR jika ada
    final targetAccMatch = RegExp(
      r'(?:Tujuan Transfer|Rekening Tujuan|Ke Rekening)\s*[:=]?\s*([0-9]{8,16})',
      caseSensitive: false,
    ).firstMatch(rawOcr);
    final String targetAcc = targetAccMatch != null ? targetAccMatch.group(1)! : '';

    // Ekstrak pengirim & rekening struk jika ada
    final senderAccFromInfo = (chat.transferInfo?['senderAccount'] ?? chat.transferInfo?['penyetorId'] ?? '').toString().trim();
    final senderNameInfo = (chat.transferInfo?['senderNameFromSlip'] ?? '').toString().trim();

    String senderFromSlip = senderNameInfo;
    if (senderFromSlip.isEmpty || RegExp(r'^\d+$').hasMatch(senderFromSlip)) {
      final senderMatch = RegExp(
        r'(?:Dari\s*Rekening|Rekening\s*Asal|Nama\s*Pengirim|Pengirim)\s*[:=»\-–—\s]+([^\r\n@]+)',
        caseSensitive: false,
      ).firstMatch(rawOcr);
      if (senderMatch != null) {
        String s = senderMatch.group(1)!.trim();
        if (s.contains('/') || s.contains('\\')) {
          final parts = s.split(RegExp(r'[\/\\]+')).map((p) => p.trim()).toList();
          if (parts.length >= 2) {
            final p1 = parts[1].replaceAll(RegExp(r'\(Rp\)', caseSensitive: false), '').trim();
            if (p1.length >= 3) s = p1;
          }
        }
        if (!s.toUpperCase().contains('DETAIL') && !s.toUpperCase().contains('TRANSAKSI') && s.length <= 50) {
          senderFromSlip = s;
        }
      }
    }

    final bool isSuccessInSlip = rawOcr.toUpperCase().contains('BERHASIL') || rawOcr.toUpperCase().contains('SUCCESS');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isProcessed
              ? const Color(0xFF059669).withOpacity(0.5)
              : const Color(0xFF38BDF8).withOpacity(0.4),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── SENDER HEADER ──
          if (isMobile)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 13,
                      backgroundColor: const Color(0xFF059669).withOpacity(0.2),
                      child: const Icon(Icons.account_balance_rounded, color: Color(0xFF34D399), size: 15),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  chat.senderName,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (chat.isForwarded) ...[
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF6366F1).withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFF818CF8).withOpacity(0.5)),
                                  ),
                                  child: const Text('Diteruskan', style: TextStyle(color: Color(0xFFA5B4FC), fontSize: 8.5, fontWeight: FontWeight.bold)),
                                ),
                              ],
                              if (chat.isQuotedReply) ...[
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFD97706).withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFFFBBF24).withOpacity(0.5)),
                                  ),
                                  child: const Text('Reply', style: TextStyle(color: Color(0xFFFDE68A), fontSize: 8.5, fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ],
                          ),
                          Text('(+${_maskPhone(chat.senderPhone)})', style: const TextStyle(color: Color(0xFF64748B), fontSize: 10)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _buildChatStatusBadge(chat),
                  ],
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(dateStr, style: const TextStyle(color: Color(0xFF64748B), fontSize: 10)),
                ),
              ],
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 14,
                        backgroundColor: const Color(0xFF059669).withOpacity(0.2),
                        child: const Icon(Icons.account_balance_rounded, color: Color(0xFF34D399), size: 16),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          chat.senderName,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text('(+${_maskPhone(chat.senderPhone)})', style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                      if (chat.isForwarded) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF6366F1).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFF818CF8).withOpacity(0.5)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.forward_rounded, color: Color(0xFFA5B4FC), size: 10),
                              SizedBox(width: 3),
                              Text('Diteruskan', style: TextStyle(color: Color(0xFFA5B4FC), fontSize: 9, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ],
                      if (chat.isQuotedReply) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFD97706).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFFFBBF24).withOpacity(0.5)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.reply_rounded, color: Color(0xFFFDE68A), size: 10),
                              SizedBox(width: 3),
                              Text('Reply', style: TextStyle(color: Color(0xFFFDE68A), fontSize: 9, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(dateStr, style: const TextStyle(color: Color(0xFF64748B), fontSize: 10)),
                    const SizedBox(width: 6),
                    _buildChatStatusBadge(chat),
                  ],
                ),
              ],
            ),
          const SizedBox(height: 12),

          // ── TRANSFER SLIP CONTENT BOX ──
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF059669).withOpacity(0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Top Section: Thumbnail + Bank + Nominal + Target Faktur
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (chat.hasImage && chat.imageUrl != null && chat.imageUrl!.isNotEmpty) ...[
                      InkWell(
                        onTap: () => _showReceiptImageDialog(context, chat.imageUrl!, 'Bukti Transfer $bank ($formattedAmount)'),
                        borderRadius: BorderRadius.circular(6),
                        child: Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: _buildCachedThumbnail(
                                imageUrl: chat.imageUrl!,
                                width: isMobile ? 68 : 80,
                                height: isMobile ? 68 : 80,
                              ),
                            ),
                            Positioned.fill(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.black.withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Center(
                                  child: Icon(Icons.zoom_in_rounded, color: Colors.white, size: 22),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0284C7).withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.4)),
                                ),
                                child: Text(
                                  bank,
                                  style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.bold),
                                ),
                              ),
                              Text(
                                formattedAmount,
                                style: const TextStyle(
                                  color: Color(0xFF34D399),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              if (isSuccessInSlip)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF064E3B).withOpacity(0.5),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFF059669).withOpacity(0.5)),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.check_circle_rounded, color: Color(0xFF34D399), size: 10),
                                      SizedBox(width: 3),
                                      Text(
                                        'BERHASIL',
                                        style: TextStyle(color: Color(0xFF6EE7B7), fontSize: 9, fontWeight: FontWeight.bold),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (isExpense) ...[
                            Row(
                              children: [
                                const Icon(Icons.outbox_rounded, color: Color(0xFFFB923C), size: 14),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Pengeluaran Operasional (${chat.expenseCategory?.replaceAll('_', ' ') ?? 'BIAYA'})',
                                    style: const TextStyle(color: Color(0xFFFB923C), fontSize: 11, fontWeight: FontWeight.bold),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ] else if (chat.matchedInvoiceNo != null && chat.matchedInvoiceNo!.isNotEmpty) ...[
                            Row(
                              children: [
                                const Icon(Icons.receipt_long_rounded, color: Color(0xFFF59E0B), size: 14),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    'Target Faktur: #${chat.matchedInvoiceNo}',
                                    style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12, fontWeight: FontWeight.bold),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (chat.transferInfo?['alreadyPaid'] == true) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.withOpacity(0.2),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: Colors.amber.withOpacity(0.5)),
                                    ),
                                    child: const Text(
                                      'SUDAH PERNAH LUNAS',
                                      style: TextStyle(color: Colors.amber, fontSize: 9, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ] else ...[
                            const Row(
                              children: [
                                Icon(Icons.help_outline_rounded, color: Color(0xFF38BDF8), size: 14),
                                SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Target Belum Ditentukan (Perlu Tautkan)',
                                    style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontStyle: FontStyle.italic),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            if (chat.transferInfo?['suggestedMultiMatches'] is List &&
                                (chat.transferInfo!['suggestedMultiMatches'] as List).isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Builder(builder: (_) {
                                final firstMatch = Map<String, dynamic>.from((chat.transferInfo!['suggestedMultiMatches'] as List).first as Map);
                                final tokoName = (firstMatch['toko'] ?? '').toString();
                                final nos = ((firstMatch['invoiceNos'] as List?) ?? []).map((e) => '#$e').join(' + ');
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF064E3B).withOpacity(0.45),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFF10B981).withOpacity(0.6)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.auto_awesome_rounded, color: Color(0xFF34D399), size: 11),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          'Saran Gabungan: $tokoName ($nos)',
                                          style: const TextStyle(color: Color(0xFF6EE7B7), fontSize: 10, fontWeight: FontWeight.bold),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ],
                ),

                // 2. Full Width Tanggal & Jam Transfer Box
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.35)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.event_available_rounded, color: Color(0xFF38BDF8), size: 14),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Tanggal Transfer: $displayTransferDate',
                          style: const TextStyle(color: Color(0xFF7DD3FC), fontSize: 11, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),

                // 3. Full Width Slip Details (Pengirim, Tujuan, Berita, No Ref)
                const SizedBox(height: 6),
                if (customerHint.isNotEmpty || senderFromSlip.isNotEmpty || senderAccFromInfo.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      'Pengirim: ${customerHint.isNotEmpty ? customerHint : (senderFromSlip.isNotEmpty ? senderFromSlip : "-")}${senderAccFromInfo.isNotEmpty && !customerHint.contains(senderAccFromInfo) && !senderFromSlip.contains(senderAccFromInfo) ? " ($senderAccFromInfo)" : ""}',
                      style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 11, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
                if (targetAcc.isNotEmpty || recipient.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      'Tujuan: ${targetAcc.isNotEmpty ? "$targetAcc " : ""}(${recipient.isNotEmpty ? recipient : "PUTRA FIVA SEJAHTERA PT"})',
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                    ),
                  ),
                ],
                if (berita.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text('Berita Transfer: "$berita"', style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                  ),
                ],
                if (refNumber.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text('No. Ref: $refNumber', style: const TextStyle(color: Color(0xFF64748B), fontSize: 10)),
                  ),
                ],
                if (chat.caption != null && chat.caption!.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text('Catatan Pengirim: "${chat.caption}"', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 11, fontStyle: FontStyle.italic)),
                  ),
                ],

                // 4. Full Width Kotak Hasil Scan Struk (OCR Reader)
                if (rawOcr.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.document_scanner_rounded, color: Color(0xFF38BDF8), size: 13),
                            const SizedBox(width: 5),
                            const Expanded(
                              child: Text(
                                'Teks Terbaca dari Scan Struk (OCR):',
                                style: TextStyle(color: Color(0xFF38BDF8), fontSize: 10.5, fontWeight: FontWeight.bold),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: const Color(0xFF334155)),
                              ),
                              child: const Text(
                                'AI Vision OCR',
                                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 9, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        SelectableText(
                          rawOcr.trim(),
                          style: const TextStyle(
                            color: Color(0xFFCBD5E1),
                            fontSize: 10,
                            fontFamily: 'monospace',
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── ACTION BUTTONS ──
          if (isProcessed) ...[
            if (isExpense) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFC2410C).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFFB923C).withOpacity(0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.outbox_rounded, color: Color(0xFFFB923C), size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Bukti Pengeluaran Diarsipkan (${chat.expenseCategory?.replaceAll('_', ' ') ?? 'BIAYA'} - $formattedAmount)',
                        style: const TextStyle(color: Color(0xFFFDBA74), fontSize: 11.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF64748B), size: 18),
                      tooltip: 'Hapus Bukti',
                      onPressed: () => _firebaseService.deleteIncomingPoChat(chat.id),
                    ),
                  ],
                ),
              ),
            ] else if (chat.isPartialPayment) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0369A1).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF0284C7)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.pie_chart_outline_rounded, color: Color(0xFF38BDF8), size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Builder(
                        builder: (ctx) {
                          final invClean = (chat.matchedInvoiceNo ?? '').replaceAll('#', '').trim();
                          double displayRemaining = chat.remainingAmount;
                          if (invClean.isNotEmpty) {
                            final recList = Provider.of<ReceivableProvider>(ctx).receivables;
                            final matchIdx = recList.indexWhere(
                              (r) => r.noInvoice.replaceAll('#', '').trim() == invClean,
                            );
                            if (matchIdx != -1) {
                              displayRemaining = recList[matchIdx].remainingAmount;
                            }
                          }
                          return Text(
                            'Pembayaran Cicilan Diterapkan (Faktur #${chat.matchedInvoiceNo ?? '-'}) - Sisa Piutang: ${currencyFormatter.format(displayRemaining)}',
                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11.5, fontWeight: FontWeight.bold),
                          );
                        },
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF64748B), size: 18),
                      tooltip: 'Hapus Bukti',
                      onPressed: () => _firebaseService.deleteIncomingPoChat(chat.id),
                    ),
                  ],
                ),
              ),
            ] else ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF064E3B).withOpacity(0.4),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF059669)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_rounded, color: Color(0xFF34D399), size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Pembayaran Telah Diterapkan (Faktur #${chat.matchedInvoiceNo ?? '-'}) - STATUS: LUNAS',
                        style: const TextStyle(color: Color(0xFF6EE7B7), fontSize: 11.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF64748B), size: 18),
                      tooltip: 'Hapus Bukti',
                      onPressed: () => _firebaseService.deleteIncomingPoChat(chat.id),
                    ),
                  ],
                ),
              ),
            ],
          ] else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (isExpense) ...[
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFC2410C),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: () => FirebaseFirestore.instance.collection('incoming_po_chats').doc(chat.id).update({
                      'status': 'processed',
                      'processedAt': FieldValue.serverTimestamp(),
                    }),
                    icon: const Icon(Icons.archive_outlined, color: Colors.white, size: 15),
                    label: const Text(
                      'Arsipkan Pengeluaran',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11.5),
                    ),
                  ),
                ] else if (chat.matchedInvoiceNo != null && chat.matchedInvoiceNo!.isNotEmpty && chat.transferInfo?['alreadyPaid'] != true) ...[
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: () => _confirmTransferPayment(chat, chat.matchedInvoiceNo!),
                    icon: const Icon(Icons.check_circle_rounded, color: Colors.white, size: 15),
                    label: Text(
                      'Tandai Faktur #${chat.matchedInvoiceNo} Lunas',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11.5),
                    ),
                  ),
                ],
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF38BDF8),
                    side: const BorderSide(color: Color(0xFF38BDF8)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _showLinkToInvoiceDialog(context, chat),
                  icon: const Icon(Icons.link_rounded, size: 15),
                  label: Text(
                    chat.matchedInvoiceNo != null ? 'Tautkan ke Faktur Lain' : 'Tautkan ke Faktur',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF64748B),
                    side: const BorderSide(color: Color(0xFF334155)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _firebaseService.updateIncomingPoChatStatus(chat.id, 'dismissed'),
                  icon: const Icon(Icons.close_rounded, size: 14),
                  label: const Text('Abaikan', style: TextStyle(fontSize: 11)),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF64748B), size: 18),
                  tooltip: 'Hapus Pesan',
                  onPressed: () => _firebaseService.deleteIncomingPoChat(chat.id),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }


  Widget _buildChatItemCard(IncomingPoChat chat, {bool isMobile = false}) {
    if (chat.isTransferSlip) {
      return _buildTransferSlipCard(chat, isMobile: isMobile);
    }

    final isPending = chat.status == 'pending';
    final isAwaitingClarification = chat.status == 'awaiting_clarification';
    final isProcessed = chat.status == 'processed';
    final dateStr = DateFormat('dd MMM yyyy, HH:mm').format(chat.receivedAt);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isAwaitingClarification
              ? const Color(0xFFF59E0B).withOpacity(0.55)
              : (isPending ? Colors.amber.withOpacity(0.3) : (isProcessed ? Colors.teal.withOpacity(0.4) : const Color(0xFF334155))),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isMobile)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 13,
                      backgroundColor: const Color(0xFF0284C7).withOpacity(0.2),
                      child: const Icon(Icons.person, color: Color(0xFF38BDF8), size: 15),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  chat.senderName,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (chat.isForwarded) ...[
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF6366F1).withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFF818CF8).withOpacity(0.5)),
                                  ),
                                  child: const Text('Diteruskan', style: TextStyle(color: Color(0xFFA5B4FC), fontSize: 8.5, fontWeight: FontWeight.bold)),
                                ),
                              ],
                              if (chat.isQuotedReply) ...[
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFD97706).withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFFFBBF24).withOpacity(0.5)),
                                  ),
                                  child: const Text('Reply', style: TextStyle(color: Color(0xFFFDE68A), fontSize: 8.5, fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ],
                          ),
                          Text('(+${_maskPhone(chat.senderPhone)})', style: const TextStyle(color: Color(0xFF64748B), fontSize: 10)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _buildChatStatusBadge(chat),
                  ],
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(dateStr, style: const TextStyle(color: Color(0xFF64748B), fontSize: 10)),
                ),
              ],
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 14,
                        backgroundColor: const Color(0xFF0284C7).withOpacity(0.2),
                        child: const Icon(Icons.person, color: Color(0xFF38BDF8), size: 16),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          chat.senderName,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text('(+${_maskPhone(chat.senderPhone)})', style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                      if (chat.isForwarded) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF6366F1).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFF818CF8).withOpacity(0.5)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.forward_rounded, color: Color(0xFFA5B4FC), size: 10),
                              SizedBox(width: 3),
                              Text('Diteruskan', style: TextStyle(color: Color(0xFFA5B4FC), fontSize: 9, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ],
                      if (chat.isQuotedReply) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFD97706).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFFFBBF24).withOpacity(0.5)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.reply_rounded, color: Color(0xFFFDE68A), size: 10),
                              SizedBox(width: 3),
                              Text('Reply', style: TextStyle(color: Color(0xFFFDE68A), fontSize: 9, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(dateStr, style: const TextStyle(color: Color(0xFF64748B), fontSize: 10)),
                    const SizedBox(width: 6),
                    _buildChatStatusBadge(chat),
                  ],
                ),
              ],
            ),
          const SizedBox(height: 10),

          // Message snippet
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white.withOpacity(0.04)),
            ),
            child: Text(
              chat.messageText,
              style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 12, height: 1.4, fontFamily: 'monospace'),
            ),
          ),
          const SizedBox(height: 10),

          // Clarification Waiting Banner
          if (isAwaitingClarification) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFF78350F).withOpacity(0.35),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.7)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.help_outline_rounded, color: Color(0xFFFBBF24), size: 15),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      () {
                        final amb = chat.clarificationData?['ambiguousItems'];
                        final count = amb is List ? amb.length : 0;
                        return count > 0
                            ? '🤖 W.A.V.I.S telah mengirim pertanyaan klarifikasi ($count item ambigu) ke pengirim. Menunggu balasan WA atau proses manual via AI Scanner.'
                            : '🤖 W.A.V.I.S sedang menunggu balasan klarifikasi varian barang dari pengirim.';
                      }(),
                      style: const TextStyle(color: Color(0xFFFDE68A), fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],

          // AI Vision Quoted Invoice Banner
          if (chat.quotedInvoiceNo != null && chat.quotedInvoiceNo!.isNotEmpty && chat.status == 'pending') ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF059669).withOpacity(0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF10B981)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome, color: Color(0xFF34D399), size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '🔎 AI Vision: Foto yang di-reply terdeteksi Invoice #${chat.quotedInvoiceNo}',
                      style: const TextStyle(color: Color(0xFF6EE7B7), fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
          ],

          // Direct Image & OCR Preview (Foto Dokumen / Lampiran Asli Chat)
          if (!chat.isQuotedReply &&
              ((chat.hasImage && chat.imageUrl != null && chat.imageUrl!.isNotEmpty) ||
                  (chat.rawOcrText != null && chat.rawOcrText!.trim().isNotEmpty))) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Thumbnail foto (dengan zoom modal interactive viewer)
                      if (chat.imageUrl != null && chat.imageUrl!.isNotEmpty) ...[
                        InkWell(
                          onTap: () => _showReceiptImageDialog(
                            context,
                            chat.imageUrl!,
                            'Foto Lampiran Dokumen',
                          ),
                          borderRadius: BorderRadius.circular(6),
                          child: Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: _buildCachedThumbnail(
                                  imageUrl: chat.imageUrl!,
                                  width: 80,
                                  height: 80,
                                  iconSize: 28,
                                ),
                              ),
                              Positioned.fill(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.25),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Center(
                                    child: Icon(Icons.zoom_in_rounded, color: Colors.white, size: 24),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      // Label & info lampiran
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.image_outlined, color: Color(0xFF38BDF8), size: 14),
                                    SizedBox(width: 5),
                                    Text(
                                      'Foto Dokumen',
                                      style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                                if (chat.imageUrl != null && chat.imageUrl!.isNotEmpty)
                                  const Text(
                                    '🔍 Klik foto untuk zoom',
                                    style: TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.w600),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              chat.caption != null && chat.caption!.isNotEmpty
                                  ? 'Caption: "${chat.caption}"'
                                  : 'Foto berhasil dipindai oleh AI Vision OCR',
                              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Kotak Hasil Scan OCR Lengkap
                  if (chat.rawOcrText != null && chat.rawOcrText!.trim().isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.document_scanner_rounded, size: 12, color: Color(0xFF38BDF8)),
                              const SizedBox(width: 5),
                              const Expanded(
                                child: Text(
                                  'Teks Terbaca dari Scan Foto (OCR):',
                                  style: TextStyle(color: Color(0xFF38BDF8), fontSize: 10.5, fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1E293B),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: const Color(0xFF334155)),
                                ),
                                child: const Text('AI Vision OCR', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 9, fontWeight: FontWeight.w600)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            chat.rawOcrText!.trim(),
                            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontFamily: 'monospace', height: 1.35),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],

          // Quoted Image & OCR Preview (foto yang di-reply/tag)
          if ((chat.quotedImageUrl != null && chat.quotedImageUrl!.isNotEmpty) ||
              (chat.quotedOcrText != null && chat.quotedOcrText!.trim().isNotEmpty)) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF475569).withOpacity(0.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Thumbnail foto (dengan zoom modal interactive viewer)
                      if (chat.quotedImageUrl != null && chat.quotedImageUrl!.isNotEmpty) ...[
                        InkWell(
                          onTap: () => _showReceiptImageDialog(
                            context,
                            chat.quotedImageUrl!,
                            chat.quotedInvoiceNo != null
                                ? 'Foto yang Di-reply (Invoice #${chat.quotedInvoiceNo})'
                                : 'Foto yang Di-reply',
                          ),
                          borderRadius: BorderRadius.circular(6),
                          child: Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: _buildCachedThumbnail(
                                  imageUrl: chat.quotedImageUrl!,
                                  width: 75,
                                  height: 75,
                                  iconSize: 28,
                                ),
                              ),
                              Positioned.fill(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.25),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Center(
                                    child: Icon(Icons.zoom_in_rounded, color: Colors.white, size: 24),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      // Label & info invoice
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.reply_rounded, color: Color(0xFF94A3B8), size: 13),
                                    SizedBox(width: 4),
                                    Text('Foto di-reply', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                                  ],
                                ),
                                if (chat.quotedImageUrl != null && chat.quotedImageUrl!.isNotEmpty)
                                  const Text('🔍 Klik foto untuk zoom', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.w600)),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              chat.quotedInvoiceNo != null
                                  ? 'Invoice #${chat.quotedInvoiceNo}'
                                  : 'Foto lampiran (tanpa nomor invoice)',
                              style: TextStyle(
                                color: chat.quotedInvoiceNo != null ? const Color(0xFFFDE68A) : const Color(0xFFCBD5E1),
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (chat.quotedInvoiceNo != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                'Terdeteksi dari OCR gambar di samping',
                                style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 10),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Data teks / kalimat hasil scan foto (OCR)
                  if (chat.quotedOcrText != null && chat.quotedOcrText!.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.white.withOpacity(0.08)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.document_scanner_rounded, color: Color(0xFF38BDF8), size: 13),
                              const SizedBox(width: 6),
                              const Text(
                                'Teks Terbaca dari Scan Foto (OCR):',
                                style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0284C7).withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                                ),
                                child: const Text(
                                  'AI Vision OCR',
                                  style: TextStyle(color: Color(0xFF7DD3FC), fontSize: 9, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            chat.quotedOcrText!.trim(),
                            style: const TextStyle(
                              color: Color(0xFFE2E8F0),
                              fontSize: 11,
                              fontFamily: 'monospace',
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
          ],

          // Action Row / Wrap
          if (isMobile) ...[
            if (isProcessed && chat.createdInvoiceNo != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF064E3B).withOpacity(0.4),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF059669)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_rounded, color: Color(0xFF34D399), size: 15),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Invoice #${chat.createdInvoiceNo} (PENDING, UNPAID)',
                        style: const TextStyle(color: Color(0xFF6EE7B7), fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ] else if (chat.status == 'dismissed') ...[
              Text(
                chat.dismissReason == 'LAPORAN_MASUK_ERP'
                    ? '📄 Laporan / Instruksi Masuk ERP'
                    : (chat.dismissReason == 'BUKAN_ORDER'
                        ? '⚠️ Bukan format pesanan barang'
                        : 'Diabaikan secara manual'),
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontStyle: FontStyle.italic),
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (isPending) ...[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF64748B),
                      side: const BorderSide(color: Color(0xFF334155)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onPressed: () => _firebaseService.updateIncomingPoChatStatus(chat.id, 'dismissed'),
                    icon: const Icon(Icons.close_rounded, size: 14),
                    label: const Text('Abaikan', style: TextStyle(fontSize: 11)),
                  ),
                  if (_isRevisionChat(chat.messageText) || (chat.caption != null && _isRevisionChat(chat.caption!))) ...[
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFD97706),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () => _showProcessRevisionDialog(chat),
                      icon: const Icon(Icons.edit_note_rounded, color: Colors.white, size: 16),
                      label: const Text('✏️ Proses Revisi', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                    ),
                  ] else ...[
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () => _processSingleChatToPo(chat, isAuto: false),
                      icon: const Icon(Icons.bolt_rounded, color: Colors.white, size: 15),
                      label: const Text('⚡ Buat PO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                    ),
                  ],
                ],
                if (chat.status == 'dismissed') ...[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF38BDF8),
                      side: const BorderSide(color: Color(0xFF38BDF8)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onPressed: () => _firebaseService.updateIncomingPoChatStatus(chat.id, 'pending'),
                    icon: const Icon(Icons.undo_rounded, size: 14),
                    label: const Text('Ke Pending', style: TextStyle(fontSize: 11)),
                  ),
                ],
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _openInAiScanner(chat),
                  icon: const Icon(Icons.auto_awesome, color: Colors.white, size: 14),
                  label: const Text('AI Scanner', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF64748B), size: 18),
                  tooltip: 'Hapus Pesan',
                  onPressed: () => _firebaseService.deleteIncomingPoChat(chat.id),
                ),
              ],
            ),
          ] else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (isProcessed && chat.createdInvoiceNo != null) ...[
                  () {
                    final bool isRevision = _isRevisionChat(chat.messageText) || (chat.caption != null && _isRevisionChat(chat.caption!));
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: isRevision ? const Color(0xFF78350F).withOpacity(0.4) : const Color(0xFF064E3B).withOpacity(0.4),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: isRevision ? const Color(0xFFD97706) : const Color(0xFF059669)),
                      ),
                      child: Row(
                        children: [
                          Icon(isRevision ? Icons.edit_note_rounded : Icons.check_circle_rounded, color: isRevision ? const Color(0xFFFBBF24) : const Color(0xFF34D399), size: 15),
                          const SizedBox(width: 6),
                          Text(
                            isRevision
                                ? 'Invoice #${chat.createdInvoiceNo} [PO REVISI / SUSULAN] (status: PENDING)'
                                : 'Invoice #${chat.createdInvoiceNo} (statusDikirim: PENDING, statusTransfer: UNPAID, ERP: kosong)',
                            style: TextStyle(color: isRevision ? const Color(0xFFFDE68A) : const Color(0xFF6EE7B7), fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    );
                  }(),
                ] else if (chat.status == 'dismissed') ...[
                  Text(
                    chat.dismissReason == 'LAPORAN_MASUK_ERP'
                        ? '📄 Laporan / Instruksi Masuk ERP'
                        : (chat.dismissReason == 'BUKAN_ORDER'
                            ? '⚠️ Bukan format pesanan barang'
                            : 'Diabaikan secara manual'),
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontStyle: FontStyle.italic),
                  ),
                ] else ...[
                  const SizedBox(),
                ],

                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isPending || isAwaitingClarification) ...[
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF64748B),
                          side: const BorderSide(color: Color(0xFF334155)),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        onPressed: () => _firebaseService.updateIncomingPoChatStatus(chat.id, 'dismissed'),
                        icon: const Icon(Icons.close_rounded, size: 14),
                        label: const Text('Abaikan', style: TextStyle(fontSize: 11)),
                      ),
                      const SizedBox(width: 8),
                      if (_isBankSlipLike(chat) || chat.messageType == 'TRANSFER_SLIP_REPLY') ...[
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _showLinkToInvoiceDialog(context, chat),
                          icon: const Icon(Icons.link_rounded, color: Colors.white, size: 16),
                          label: const Text('🔗 Tautkan ke Faktur', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                        ),
                      ] else if (_isRevisionChat(chat.messageText) || (chat.caption != null && _isRevisionChat(chat.caption!))) ...[
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFD97706),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _showProcessRevisionDialog(chat),
                          icon: const Icon(Icons.edit_note_rounded, color: Colors.white, size: 16),
                          label: const Text('✏️ Proses Revisi', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                        ),
                      ] else ...[
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _processSingleChatToPo(chat, isAuto: false),
                          icon: const Icon(Icons.bolt_rounded, color: Colors.white, size: 15),
                          label: const Text('⚡ Langsung Buat PO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                        ),
                      ],
                      const SizedBox(width: 8),
                    ],
                    if (chat.status == 'dismissed') ...[
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF38BDF8),
                          side: const BorderSide(color: Color(0xFF38BDF8)),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        onPressed: () => _firebaseService.updateIncomingPoChatStatus(chat.id, 'pending'),
                        icon: const Icon(Icons.undo_rounded, size: 14),
                        label: const Text('Kembalikan ke Pending', style: TextStyle(fontSize: 11)),
                      ),
                      const SizedBox(width: 8),
                    ],
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0284C7),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () => _openInAiScanner(chat),
                      icon: const Icon(Icons.auto_awesome, color: Colors.white, size: 14),
                      label: const Text('Buka di AI Scanner', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF64748B), size: 18),
                      tooltip: 'Hapus Pesan',
                      onPressed: () => _firebaseService.deleteIncomingPoChat(chat.id),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChatStatusBadge(IncomingPoChat chat) {
    Color bg;
    Color fg;
    String label;

    if (chat.isTransferSlip || chat.messageType == 'TRANSFER_SLIP') {
      if (chat.isExpense) {
        if (chat.status == 'processed') {
          bg = const Color(0xFF78350F);
          fg = const Color(0xFFFBBF24);
          label = 'PENGELUARAN (DIARSIPKAN)';
        } else if (chat.status == 'dismissed') {
          bg = const Color(0xFF334155);
          fg = const Color(0xFF94A3B8);
          label = 'PENGELUARAN DIABAIKAN';
        } else {
          bg = const Color(0xFF7C2D12);
          fg = const Color(0xFFFB923C);
          final cat = chat.expenseCategory != null ? chat.expenseCategory!.replaceAll('_', ' ') : 'PENGELUARAN';
          label = 'BIAYA ($cat)';
        }
      } else if (chat.status == 'processed' || chat.isPaymentApplied) {
        if (chat.isPartialPayment) {
          bg = const Color(0xFF0C4A6E);
          fg = const Color(0xFF38BDF8);
          label = chat.matchedInvoiceNo != null
              ? 'CICILAN (Faktur #${chat.matchedInvoiceNo})'
              : 'CICILAN DITERAPKAN';
        } else {
          bg = const Color(0xFF065F46);
          fg = const Color(0xFF34D399);
          label = chat.matchedInvoiceNo != null
              ? 'LUNAS (Faktur #${chat.matchedInvoiceNo})'
              : 'LUNAS (TERVERIFIKASI)';
        }
      } else if (chat.status == 'dismissed') {
        bg = const Color(0xFF334155);
        fg = const Color(0xFF94A3B8);
        label = 'STRUK DIABAIKAN';
      } else {
        if (chat.matchedInvoiceNo != null && chat.matchedInvoiceNo!.isNotEmpty) {
          bg = const Color(0xFF78350F);
          fg = const Color(0xFFFBBF24);
          label = 'TARGET #${chat.matchedInvoiceNo}';
        } else {
          bg = const Color(0xFF075985);
          fg = const Color(0xFF38BDF8);
          label = 'PERLU TAUTKAN';
        }
      }
    } else {
      switch (chat.status) {
        case 'processed':
          final bool isRevision = _isRevisionChat(chat.messageText) || (chat.caption != null && _isRevisionChat(chat.caption!));
          if (isRevision) {
            bg = const Color(0xFF78350F);
            fg = const Color(0xFFFBBF24);
            label = chat.createdInvoiceNo != null ? 'PO #${chat.createdInvoiceNo} (REVISI)' : 'REVISI SELESAI';
          } else {
            bg = const Color(0xFF065F46);
            fg = const Color(0xFF34D399);
            label = chat.createdInvoiceNo != null ? 'PO #${chat.createdInvoiceNo} SELESAI' : 'SELESAI PO';
          }
          break;
        case 'dismissed':
          if (chat.messageType == 'BARANG_DATANG' || chat.dismissReason == 'BARANG_DATANG') {
            bg = const Color(0xFF0F766E);
            fg = const Color(0xFF5EEAD4);
            label = 'BARANG DATANG (PABRIK)';
          } else if (chat.messageType == 'ERP_REPORT' || chat.dismissReason == 'LAPORAN_MASUK_ERP') {
            bg = const Color(0xFF581C87); // Ungu Tua
            fg = const Color(0xFFD8B4FE); // Ungu Muda
            label = 'LAPORAN MASUK ERP';
          } else {
            bg = const Color(0xFF334155);
            fg = const Color(0xFF94A3B8);
            label = chat.dismissReason == 'BUKAN_ORDER' ? 'BUKAN ORDER' : 'DIABAIKAN';
          }
          break;
        case 'awaiting_clarification':
          bg = const Color(0xFF78350F);
          fg = const Color(0xFFFBBF24);
          label = 'PERLU KLARIFIKASI';
          break;
        default:
          final bool isRev = _isRevisionChat(chat.messageText) || (chat.caption != null && _isRevisionChat(chat.caption!));
          if (isRev) {
            bg = const Color(0xFF78350F);
            fg = const Color(0xFFFBBF24);
            label = 'MENUNGGU KONFIRMASI REVISI';
          } else {
            bg = const Color(0xFF1E3A8A);
            fg = const Color(0xFF93C5FD);
            label = 'PENDING';
          }
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(label, style: TextStyle(color: fg, fontSize: 10, fontWeight: FontWeight.bold)),
    );
  }

  void _showExcessBalanceDialog(
    BuildContext context,
    IncomingPoChat chat,
    String prevInvoiceNo,
    double paidAmount,
    double excessBalance,
    String customerName,
  ) {
    final currencyFormatter = NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return Dialog(
          backgroundColor: const Color(0xFF0F172A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 550, maxHeight: 600),
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF059669).withOpacity(0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.check_circle_rounded, color: Color(0xFF34D399), size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Faktur #$prevInvoiceNo Berhasil Lunas!', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                          Text('Pelunasan: ${currencyFormatter.format(paidAmount)}', style: const TextStyle(color: Color(0xFF34D399), fontSize: 12, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                      onPressed: () => Navigator.pop(dialogCtx),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.savings_rounded, color: Color(0xFF38BDF8), size: 24),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Sisa Saldo Transfer Tersedia:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                            Text(
                              currencyFormatter.format(excessBalance),
                              style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 16),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Tautkan sisa saldo ke faktur tertunggak $customerName lainnya:',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Consumer<ReceivableProvider>(
                    builder: (ctx, recProv, _) {
                      final candidates = recProv.receivables.where((r) {
                        return !r.isLunas &&
                               !r.isLocked &&
                               r.noInvoice.replaceAll('#', '').trim() != prevInvoiceNo &&
                               (r.toko.toLowerCase().contains(customerName.toLowerCase()) || customerName.toLowerCase().contains(r.toko.toLowerCase()));
                      }).toList();

                      if (candidates.isEmpty) {
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text(
                              'Tidak ada faktur tertunggak lainnya untuk pelanggan ini.\nSisa saldo disimpan pada struk di WA Gateway.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                            ),
                          ),
                        );
                      }

                      return ListView.separated(
                        itemCount: candidates.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (c, idx) {
                          final cand = candidates[idx];
                          final isExact = (cand.nominal - excessBalance).abs() <= 100 || (cand.remainingAmount - excessBalance).abs() <= 100;

                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isExact ? const Color(0xFF064E3B).withOpacity(0.4) : const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isExact ? const Color(0xFF10B981) : const Color(0xFF334155),
                                width: isExact ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text('Faktur #${cand.noInvoice}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                                          if (isExact) ...[
                                            const SizedBox(width: 8),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF059669),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: const Text('COCOK PERSIS DENGAN SISA', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold)),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        'Tagihan: ${currencyFormatter.format(cand.nominal)}'
                                        '${cand.remainingAmount > 0 && cand.remainingAmount < cand.nominal ? " (Sisa: " + currencyFormatter.format(cand.remainingAmount) + ")" : ""}',
                                        style: TextStyle(
                                          color: isExact ? const Color(0xFF6EE7B7) : Colors.amberAccent,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: isExact ? const Color(0xFF10B981) : const Color(0xFF0284C7),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                  ),
                                  onPressed: () {
                                    Navigator.pop(dialogCtx);
                                    _confirmTransferPayment(chat, cand.noInvoice);
                                  },
                                  icon: const Icon(Icons.link_rounded, size: 14, color: Colors.white),
                                  label: const Text('Tautkan Sisa', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(dialogCtx),
                    child: const Text('Tutup (Tautkan Nanti)', style: TextStyle(color: Color(0xFF94A3B8))),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
