import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import '../models/receivable.dart';
import '../providers/receivable_provider.dart';
import '../providers/customer_provider.dart';
import '../services/firebase_service.dart';
import '../services/bank_receipt_scanner_service.dart';
import '../services/bank_slip_parser.dart';

Future<void> showReceivablePaymentDialog(
  BuildContext context, {
  required Receivable item,
  String? customerId,
  double depositBalance = 0.0,
}) async {
  final currencyFormatter = NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
  final dateFormatter = DateFormat('dd-MM-yyyy');

  DateTime chosenDate = DateTime.now();
  Receivable currentItem = item;
  final amountController = TextEditingController();
  final noteController = TextEditingController();
  String selectedMethod = 'Transfer BCA';
  bool useDeposit = false;
  double depositAmountToUse = 0.0;
  Uint8List? selectedReceiptBytes;
  String? selectedReceiptFileName;
  bool isUploadingReceipt = false;
  bool isScanningReceipt = false;
  ParsedBankReceipt? scannedReceipt;

  Future<void> doUploadReceiptForPayment(BuildContext dialogCtx, PaymentRecord p, StateSetter setDlgState) async {
    final source = await showModalBottomSheet<int>(
      context: dialogCtx,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Unggah Bukti Transfer (${currencyFormatter.format(p.amount)})',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.camera_alt_rounded, color: Color(0xFF38BDF8), size: 20),
                ),
                title: const Text('Ambil dari Kamera', style: TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () => Navigator.pop(c, 1),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.photo_library_rounded, color: Color(0xFF38BDF8), size: 20),
                ),
                title: const Text('Pilih dari Galeri / File', style: TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () => Navigator.pop(c, 2),
              ),
            ],
          ),
        ),
      ),
    );

    if (source == null) return;

    Uint8List? fileBytes;
    if (source == 1) {
      final picker = ImagePicker();
      final photo = await picker.pickImage(source: ImageSource.camera, imageQuality: 85);
      if (photo != null) fileBytes = await photo.readAsBytes();
    } else {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
        withData: true,
      );
      if (result != null && result.files.single.bytes != null) {
        fileBytes = result.files.single.bytes;
      }
    }

    if (fileBytes == null) return;

    setDlgState(() => isUploadingReceipt = true);
    final String? oldReceiptUrl = p.receiptUrl;
    try {
      final receiptUrl = await FirebaseService().uploadPaymentReceiptImage(
        invoiceNo: currentItem.noInvoice,
        imageBytes: fileBytes,
      );

      final provider = Provider.of<ReceivableProvider>(context, listen: false);
      final ok = await provider.attachReceiptToReceivable(
        receivableId: currentItem.id,
        noInvoice: currentItem.noInvoice,
        receiptUrl: receiptUrl,
        paymentId: p.id,
      );

      if (ok) {
        if (oldReceiptUrl != null && oldReceiptUrl.isNotEmpty && oldReceiptUrl != receiptUrl) {
          await FirebaseService().deleteStorageUrlIfUnused(oldReceiptUrl);
        }
        final updatedList = currentItem.payments.map((existing) {
          if (existing.id == p.id) {
            return PaymentRecord(
              id: existing.id,
              amount: existing.amount,
              date: existing.date,
              note: existing.note,
              paymentMethod: existing.paymentMethod,
              receiptUrl: receiptUrl,
              createdAt: existing.createdAt,
            );
          }
          return existing;
        }).toList();

        setDlgState(() {
          currentItem = currentItem.copyWith(payments: updatedList);
        });

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Foto bukti transfer berhasil ditautkan ke cicilan!'),
              backgroundColor: Colors.green,
            ),
          );
        }
      }
    } catch (err) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal mengunggah foto: $err'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      setDlgState(() => isUploadingReceipt = false);
    }
  }

  Future<void> doRemoveReceiptFromPayment(BuildContext dialogCtx, PaymentRecord p, StateSetter setDlgState) async {
    final confirm = await showDialog<bool>(
      context: dialogCtx,
      builder: (c) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Hapus Foto Bukti Transfer?', style: TextStyle(color: Colors.white, fontSize: 14)),
        content: const Text(
          'Foto bukti transfer akan dicopot dari cicilan ini. Catatan pembayaran tetap aman.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus Foto', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    final provider = Provider.of<ReceivableProvider>(context, listen: false);
    final ok = await provider.removeReceiptFromPayment(
      receivableId: currentItem.id,
      noInvoice: currentItem.noInvoice,
      paymentId: p.id,
    );

    if (ok) {
      final updatedList = currentItem.payments.map((existing) {
        if (existing.id == p.id) {
          return PaymentRecord(
            id: existing.id,
            amount: existing.amount,
            date: existing.date,
            note: existing.note,
            paymentMethod: existing.paymentMethod,
            receiptUrl: null,
            createdAt: existing.createdAt,
          );
        }
        return existing;
      }).toList();

      setDlgState(() {
        currentItem = currentItem.copyWith(payments: updatedList);
      });

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Foto bukti transfer berhasil dicopot.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    }
  }

  Future<void> doScanReceipt(Uint8List bytes, StateSetter setDlgState) async {
    setDlgState(() => isScanningReceipt = true);
    try {
      final parsed = await BankReceiptScannerService.scanReceipt(bytes);
      if (parsed != null && (parsed.isBankSlip || parsed.amount > 0 || parsed.date != null)) {
        scannedReceipt = parsed;
        if (parsed.date != null) {
          chosenDate = parsed.date!;
        }
        if (parsed.mappedPaymentMethod.isNotEmpty && parsed.mappedPaymentMethod != 'Lainnya') {
          selectedMethod = parsed.mappedPaymentMethod;
        }
        if (parsed.amount > 0) {
          final rem = item.remainingAmount;
          if (useDeposit && depositAmountToUse >= rem) {
            // Tagihan sudah 100% tertutup oleh Saldo Deposit, nominal pembayaran baru tetap 0
            amountController.text = '0';
          } else if (useDeposit) {
            final leftover = rem - depositAmountToUse;
            amountController.text = leftover > 0 ? leftover.toStringAsFixed(0) : '0';
          } else {
            amountController.text = parsed.amount.toStringAsFixed(0);
          }
        }
        final noteParts = <String>[];
        if (parsed.refNumber.isNotEmpty) noteParts.add('Ref: ${parsed.refNumber}');
        if (parsed.sender.isNotEmpty) noteParts.add('Penyetor: ${parsed.sender}');
        if (parsed.berita.isNotEmpty) noteParts.add('Berita: ${parsed.berita}');
        if (noteParts.isNotEmpty) {
          noteController.text = noteParts.join(' | ');
        }
      } else {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('⚠️ AI belum mendeteksi teks struk. Silakan atur tanggal & nominal secara manual.'),
              backgroundColor: Colors.orangeAccent,
              duration: Duration(seconds: 4),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Scan error: $e');
    } finally {
      setDlgState(() => isScanningReceipt = false);
    }
  }

  if (item.remainingAmount > 0) {
    amountController.text = item.remainingAmount.toStringAsFixed(0);
  }

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlgState) {
        final currentRemaining = item.remainingAmount;
        final double inputNominal = double.tryParse(amountController.text.replaceAll('.', '').replaceAll(',', '')) ?? 0.0;
        final double effectiveDepositDeduction = useDeposit ? depositAmountToUse : 0.0;
        final double totalPaymentEntered = inputNominal + effectiveDepositDeduction;
        final double overpayment = totalPaymentEntered > currentRemaining ? (totalPaymentEntered - currentRemaining) : 0.0;

        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF38BDF8).withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.payments_rounded, color: Color(0xFF38BDF8), size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pembayaran #${item.noInvoice}',
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      item.toko,
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (item.isLunas)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.green.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.greenAccent),
                  ),
                  child: const Text('LUNAS ✅', style: TextStyle(color: Colors.greenAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                ),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Summary Box: Total, Paid, Sisa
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
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Total Tagihan:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                            Text(currencyFormatter.format(item.effectiveNominal), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Sudah Terbayar:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                            Text(currencyFormatter.format(item.effectivePaidAmount), style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 13)),
                          ],
                        ),
                        const Divider(color: Color(0xFF334155), height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Sisa Tagihan:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                            Text(
                              currencyFormatter.format(currentRemaining),
                              style: TextStyle(
                                color: currentRemaining <= 0 ? Colors.greenAccent : Colors.amberAccent,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Deposit Balance Banner (if customer has deposit)
                  if (depositBalance > 0 && customerId != null) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.purple.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.purpleAccent.withOpacity(0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.account_balance_wallet, color: Colors.purpleAccent, size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Customer memiliki Saldo Deposit: ${currencyFormatter.format(depositBalance)}',
                                  style: const TextStyle(color: Colors.purpleAccent, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          InkWell(
                            onTap: () {
                              setDlgState(() {
                                useDeposit = !useDeposit;
                                if (useDeposit) {
                                  depositAmountToUse = depositBalance > currentRemaining ? currentRemaining : depositBalance;
                                  final leftover = currentRemaining - depositAmountToUse;
                                  amountController.text = leftover > 0 ? leftover.toStringAsFixed(0) : '0';
                                } else {
                                  depositAmountToUse = 0.0;
                                  amountController.text = currentRemaining.toStringAsFixed(0);
                                }
                              });
                            },
                            child: Row(
                              children: [
                                Checkbox(
                                  value: useDeposit,
                                  activeColor: Colors.purpleAccent,
                                  onChanged: (val) {
                                    setDlgState(() {
                                      useDeposit = val ?? false;
                                      if (useDeposit) {
                                        depositAmountToUse = depositBalance > currentRemaining ? currentRemaining : depositBalance;
                                        final leftover = currentRemaining - depositAmountToUse;
                                        amountController.text = leftover > 0 ? leftover.toStringAsFixed(0) : '0';
                                      } else {
                                        depositAmountToUse = 0.0;
                                        amountController.text = currentRemaining.toStringAsFixed(0);
                                      }
                                    });
                                  },
                                ),
                                Expanded(
                                  child: Text(
                                    'Gunakan Saldo Deposit (${currencyFormatter.format(useDeposit ? depositAmountToUse : (depositBalance > currentRemaining ? currentRemaining : depositBalance))})',
                                    style: const TextStyle(color: Colors.white, fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Input Form (Only if not fully paid OR if user wants to add payment)
                  if (currentRemaining > 0 || totalPaymentEntered > 0) ...[
                    const Text('Pencatatan Pembayaran Baru', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 10),

                    // Tanggal Pembayaran
                    const Text('Tanggal Pembayaran / Transfer:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: chosenDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2030),
                        );
                        if (picked != null) {
                          setDlgState(() => chosenDate = picked);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              dateFormatter.format(chosenDate),
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            const Icon(Icons.calendar_today_rounded, color: Color(0xFF38BDF8), size: 16),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Metode Bayar
                    const Text('Metode Pembayaran:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedMethod,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF1E293B),
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                          items: const [
                            DropdownMenuItem(value: 'Transfer BCA', child: Text('Transfer BCA')),
                            DropdownMenuItem(value: 'Transfer Mandiri', child: Text('Transfer Mandiri')),
                            DropdownMenuItem(value: 'Transfer BRI', child: Text('Transfer BRI')),
                            DropdownMenuItem(value: 'Tunai / Cash', child: Text('Tunai / Cash')),
                            DropdownMenuItem(value: 'Giro / Cek', child: Text('Giro / Cek')),
                            DropdownMenuItem(value: 'Lainnya', child: Text('Lainnya')),
                          ],
                          onChanged: (val) {
                            if (val != null) setDlgState(() => selectedMethod = val);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Nominal Bayar Input & Quick Buttons
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Nominal Pembayaran:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                        if (currentRemaining > 0)
                          InkWell(
                            onTap: () {
                              setDlgState(() {
                                final needed = useDeposit ? (currentRemaining - depositAmountToUse) : currentRemaining;
                                amountController.text = needed > 0 ? needed.toStringAsFixed(0) : '0';
                              });
                            },
                            child: Text(
                              'Isi Sisa Tagihan (${currencyFormatter.format(useDeposit ? (currentRemaining - depositAmountToUse) : currentRemaining)})',
                              style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      controller: amountController,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      decoration: InputDecoration(
                        prefixText: 'Rp ',
                        prefixStyle: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.3))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                      ),
                      onChanged: (_) => setDlgState(() {}),
                    ),

                    // Overpayment Alert
                    if (overpayment > 0) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.teal.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.tealAccent.withOpacity(0.4)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline, color: Colors.tealAccent, size: 16),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Kelebihan ${currencyFormatter.format(overpayment)} akan otomatis ditambahkan ke Saldo Deposit customer!',
                                style: const TextStyle(color: Colors.tealAccent, fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),

                    // Catatan
                    const Text('Catatan / Keterangan (Opsional):', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                    const SizedBox(height: 4),
                    TextField(
                      controller: noteController,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Misal: Cicilan ke-1, transfer Bpk Budi...',
                        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.3))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38BDF8))),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Foto Bukti Transfer (Input Manual)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Foto Bukti Transfer (Opsional):', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold)),
                        if (selectedReceiptBytes != null)
                          TextButton(
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(50, 20),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () {
                              setDlgState(() {
                                selectedReceiptBytes = null;
                                selectedReceiptFileName = null;
                              });
                            },
                            child: const Text('Hapus Foto', style: TextStyle(color: Colors.redAccent, fontSize: 11)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (selectedReceiptBytes != null) ...[
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.tealAccent.withOpacity(0.5)),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.memory(
                                selectedReceiptBytes!,
                                width: 56,
                                height: 56,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    selectedReceiptFileName ?? 'bukti_transfer.jpg',
                                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      const Icon(Icons.check_circle_rounded, color: Colors.tealAccent, size: 14),
                                      const SizedBox(width: 4),
                                      Text(
                                        scannedReceipt != null ? 'Data struk terbaca AI' : 'Foto siap diarsipkan',
                                        style: const TextStyle(color: Colors.tealAccent, fontSize: 11),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isScanningReceipt) ...[
                        Container(
                          margin: const EdgeInsets.only(top: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0369A1).withOpacity(0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                          ),
                          child: const Row(
                            children: [
                              SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8))),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text('🔍 Sedang memindai struk dengan AI Vision (Auto-Fill)...', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11)),
                              ),
                            ],
                          ),
                        ),
                      ] else if (scannedReceipt != null) ...[
                        Container(
                          margin: const EdgeInsets.only(top: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF065F46).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.greenAccent.withOpacity(0.5)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Row(
                                    children: [
                                      Icon(Icons.auto_awesome, color: Colors.greenAccent, size: 14),
                                      SizedBox(width: 6),
                                      Text('Terisi Otomatis via AI Vision', style: TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 11)),
                                    ],
                                  ),
                                  InkWell(
                                    onTap: () {
                                      if (selectedReceiptBytes != null) {
                                        doScanReceipt(selectedReceiptBytes!, setDlgState);
                                      }
                                    },
                                    child: const Text('Scan Ulang', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, decoration: TextDecoration.underline)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Bank: ${scannedReceipt!.bank.isNotEmpty ? scannedReceipt!.bank : "-"} | Nominal: ${currencyFormatter.format(scannedReceipt!.amount)} | Tgl: ${scannedReceipt!.rawDate.isNotEmpty ? scannedReceipt!.rawDate : dateFormatter.format(chosenDate)}',
                                style: const TextStyle(color: Colors.white, fontSize: 11),
                              ),
                              if (scannedReceipt!.refNumber.isNotEmpty || scannedReceipt!.sender.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    '${scannedReceipt!.refNumber.isNotEmpty ? "Ref: ${scannedReceipt!.refNumber} " : ""}${scannedReceipt!.sender.isNotEmpty ? "• Penyetor: ${scannedReceipt!.sender}" : ""}',
                                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ] else ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF38BDF8),
                                side: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                padding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                              icon: const Icon(Icons.auto_awesome, size: 14),
                              label: const Text('✨ Pindai Struk dengan AI Vision (Auto-Fill Form)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                              onPressed: () => doScanReceipt(selectedReceiptBytes!, setDlgState),
                            ),
                          ),
                        ),
                      ],
                    ] else ...[
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF38BDF8),
                                side: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                padding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                              icon: const Icon(Icons.camera_alt_rounded, size: 16),
                              label: const Text('Kamera', style: TextStyle(fontSize: 12)),
                              onPressed: () async {
                                final picker = ImagePicker();
                                final photo = await picker.pickImage(source: ImageSource.camera, imageQuality: 85);
                                if (photo != null) {
                                  final bytes = await photo.readAsBytes();
                                  setDlgState(() {
                                    selectedReceiptBytes = bytes;
                                    selectedReceiptFileName = photo.name;
                                  });
                                  doScanReceipt(bytes, setDlgState);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF38BDF8),
                                side: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.4)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                padding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                              icon: const Icon(Icons.photo_library_rounded, size: 16),
                              label: const Text('Pilih File / Galeri', style: TextStyle(fontSize: 12)),
                              onPressed: () async {
                                try {
                                  final picker = ImagePicker();
                                  final photo = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
                                  if (photo != null) {
                                    final bytes = await photo.readAsBytes();
                                    setDlgState(() {
                                      selectedReceiptBytes = bytes;
                                      selectedReceiptFileName = photo.name;
                                    });
                                    doScanReceipt(bytes, setDlgState);
                                    return;
                                  }
                                } catch (_) {}

                                try {
                                  final result = await FilePicker.platform.pickFiles(
                                    type: FileType.custom,
                                    allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
                                    withData: true,
                                  );
                                  if (result != null && result.files.isNotEmpty) {
                                    final f = result.files.first;
                                    if (f.bytes != null) {
                                      setDlgState(() {
                                        selectedReceiptBytes = f.bytes;
                                        selectedReceiptFileName = f.name;
                                      });
                                      doScanReceipt(f.bytes!, setDlgState);
                                    }
                                  }
                                } catch (e) {
                                  debugPrint('File picker error: $e');
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],

                  // Riwayat Pembayaran (jika ada)
                  if (currentItem.payments.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text('Riwayat Pembayaran / Cicilan:', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: currentItem.payments.length,
                        separatorBuilder: (_, __) => const Divider(color: Color(0xFF334155), height: 1),
                        itemBuilder: (context, pIdx) {
                          final p = currentItem.payments[pIdx];
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            title: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${dateFormatter.format(p.date)} (${p.paymentMethod})',
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  currencyFormatter.format(p.amount),
                                  style: const TextStyle(color: Colors.greenAccent, fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (p.note.isNotEmpty)
                                  Text(p.note, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                                if (p.receiptUrl != null && p.receiptUrl!.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      InkWell(
                                        onTap: () => _showReceiptImageDialog(ctx, p.receiptUrl!),
                                        borderRadius: BorderRadius.circular(6),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0284C7).withOpacity(0.2),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.6)),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.photo_camera_rounded, color: Color(0xFF38BDF8), size: 13),
                                              SizedBox(width: 5),
                                              Text('📷 Lihat Foto Bukti', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold)),
                                            ],
                                          ),
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () => doUploadReceiptForPayment(ctx, p, setDlgState),
                                        borderRadius: BorderRadius.circular(6),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF1E293B),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: const Color(0xFF64748B).withOpacity(0.5)),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.edit_outlined, color: Color(0xFF94A3B8), size: 12),
                                              SizedBox(width: 4),
                                              Text('Ganti', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                                            ],
                                          ),
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () => doRemoveReceiptFromPayment(ctx, p, setDlgState),
                                        borderRadius: BorderRadius.circular(6),
                                        child: Container(
                                          padding: const EdgeInsets.all(4),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF1E293B),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: Colors.redAccent.withOpacity(0.4)),
                                          ),
                                          child: const Icon(Icons.close_rounded, color: Colors.redAccent, size: 12),
                                        ),
                                      ),
                                    ],
                                  ),
                                ] else ...[
                                  const SizedBox(height: 6),
                                  InkWell(
                                    onTap: () => doUploadReceiptForPayment(ctx, p, setDlgState),
                                    borderRadius: BorderRadius.circular(6),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1E293B),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5)),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.add_a_photo_outlined, color: Color(0xFF38BDF8), size: 13),
                                          SizedBox(width: 5),
                                          Text('+ Tambah Bukti Transfer', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                              tooltip: 'Hapus Catatan Pembayaran Ini',
                              onPressed: () async {
                                final confirm = await showDialog<bool>(
                                  context: ctx,
                                  builder: (c) => AlertDialog(
                                    backgroundColor: const Color(0xFF1E293B),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    title: const Text('Hapus Catatan Pembayaran?', style: TextStyle(color: Colors.white, fontSize: 14)),
                                    content: Text(
                                      'Nominal ${currencyFormatter.format(p.amount)} akan ditarik kembali dari status terbayar.',
                                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                    ),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
                                      ElevatedButton(
                                        style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                                        onPressed: () => Navigator.pop(c, true),
                                        child: const Text('Hapus', style: TextStyle(color: Colors.white)),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirm == true) {
                                  final provider = Provider.of<ReceivableProvider>(context, listen: false);
                                  final ok = await provider.deletePaymentRecord(
                                    receivableId: currentItem.id,
                                    noInvoice: currentItem.noInvoice,
                                    paymentId: p.id,
                                  );
                                  if (ok) {
                                    setDlgState(() {
                                      final updatedList = currentItem.payments.where((x) => x.id != p.id).toList();
                                      final newPaid = updatedList.fold(0.0, (acc, x) => acc + x.amount);
                                      final isLun = newPaid >= (currentItem.effectiveNominal - 1.0) && newPaid > 0;
                                      currentItem = currentItem.copyWith(
                                        payments: updatedList,
                                        paidAmount: newPaid,
                                        isLunas: isLun,
                                      );
                                      amountController.text = (currentItem.remainingAmount).toStringAsFixed(0);
                                    });
                                  }
                                }
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            // Tombol Reset ke Belum Lunas jika sudah lunas atau ada cicilan
            if (item.isLunas || item.payments.isNotEmpty)
              TextButton.icon(
                icon: const Icon(Icons.replay_rounded, size: 16, color: Colors.orangeAccent),
                label: const Text('Reset ke Belum Lunas', style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
                onPressed: () async {
                  final confirm = await showDialog<bool>(
                    context: ctx,
                    builder: (c) => AlertDialog(
                      backgroundColor: const Color(0xFF1E293B),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      title: const Text('Reset ke Belum Lunas?', style: TextStyle(color: Colors.white, fontSize: 14)),
                      content: Text(
                        'Seluruh riwayat pembayaran invoice #${item.noInvoice} akan di-reset dan status menjadi BELUM LUNAS.',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.orange[800]),
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('Reset Sekarang', style: TextStyle(color: Colors.white)),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    final provider = Provider.of<ReceivableProvider>(context, listen: false);
                    await provider.markLunasWithDate(item.id, item.noInvoice, false, null);
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Invoice #${item.noInvoice} berhasil di-reset ke BELUM LUNAS.'),
                        backgroundColor: Colors.orange[800],
                      ),
                    );
                  }
                },
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Tutup', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            if (currentRemaining > 0 || totalPaymentEntered > 0)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green[700],
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                icon: isUploadingReceipt
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.check_rounded, color: Colors.white, size: 18),
                label: Text(
                  isUploadingReceipt ? 'Mengunggah Foto...' : 'Simpan Pembayaran',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                ),
                onPressed: isUploadingReceipt
                    ? null
                    : () async {
                  if (totalPaymentEntered <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Nominal pembayaran belum diisi!'), backgroundColor: Colors.redAccent),
                    );
                    return;
                  }

                  final provider = Provider.of<ReceivableProvider>(context, listen: false);

                  // Upload foto bukti transfer jika ada
                  String? uploadedReceiptUrl;
                  if (selectedReceiptBytes != null) {
                    setDlgState(() => isUploadingReceipt = true);
                    try {
                      uploadedReceiptUrl = await FirebaseService().uploadPaymentReceiptImage(
                        invoiceNo: item.noInvoice,
                        imageBytes: selectedReceiptBytes!,
                      );
                    } catch (uploadErr) {
                      debugPrint('Upload bukti transfer warning: $uploadErr');
                    } finally {
                      setDlgState(() => isUploadingReceipt = false);
                    }
                  }

                  // 1. Process deposit payment if selected
                  if (useDeposit && depositAmountToUse > 0 && customerId != null) {
                    await provider.recordPayment(
                      receivableId: item.id,
                      noInvoice: item.noInvoice,
                      paymentAmount: depositAmountToUse,
                      paymentDate: chosenDate,
                      note: 'Potong Saldo Deposit: ${noteController.text.trim()}',
                      paymentMethod: 'Saldo Deposit',
                      customerId: customerId,
                      receiptUrl: uploadedReceiptUrl,
                    );
                    final custProv = Provider.of<CustomerProvider>(context, listen: false);
                    await custProv.updateCustomerDeposit(customerId, depositBalance - depositAmountToUse);
                  }

                  // 2. Process cash/transfer payment
                  if (inputNominal > 0) {
                    final double remainingAfterDeposit = currentRemaining - (useDeposit ? depositAmountToUse : 0.0);
                    final double payForReceivable = inputNominal > remainingAfterDeposit ? (remainingAfterDeposit > 0 ? remainingAfterDeposit : 0.0) : inputNominal;
                    final double overpaymentAmount = inputNominal > remainingAfterDeposit ? (inputNominal - (remainingAfterDeposit > 0 ? remainingAfterDeposit : 0.0)) : 0.0;

                    await provider.recordPayment(
                      receivableId: item.id,
                      noInvoice: item.noInvoice,
                      paymentAmount: payForReceivable,
                      paymentDate: chosenDate,
                      note: noteController.text.trim(),
                      paymentMethod: selectedMethod,
                      receiptUrl: uploadedReceiptUrl,
                      overpaymentToDeposit: overpaymentAmount,
                      customerId: customerId,
                    );

                    if (overpaymentAmount > 0 && customerId != null) {
                      final custProv = Provider.of<CustomerProvider>(context, listen: false);
                      final currentDep = (useDeposit ? (depositBalance - depositAmountToUse) : depositBalance);
                      await custProv.updateCustomerDeposit(customerId, currentDep + overpaymentAmount);
                    }
                  }

                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Pembayaran invoice #${item.noInvoice} berhasil dicatat.'),
                      backgroundColor: Colors.teal,
                    ),
                  );
                },
              ),
          ],
        );
      },
    ),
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
