import 'package:intl/intl.dart';

class ParsedBankReceipt {
  final bool isBankSlip;
  final String slipType; // 'TRANSFER_SLIP', 'TELLER_DEPOSIT_SLIP'
  final String bank; // 'BCA', 'BRI', 'MANDIRI', 'BNI', etc.
  final double amount;
  final DateTime? date;
  final String rawDate;
  final String refNumber;
  final String sender;
  final String recipient;
  final String berita;
  final String rawOcrText;

  ParsedBankReceipt({
    this.isBankSlip = false,
    this.slipType = 'TRANSFER_SLIP',
    this.bank = '',
    this.amount = 0.0,
    this.date,
    this.rawDate = '',
    this.refNumber = '',
    this.sender = '',
    this.recipient = '',
    this.berita = '',
    this.rawOcrText = '',
  });

  String get mappedPaymentMethod {
    final b = bank.toUpperCase();
    if (b.contains('BCA')) return 'Transfer BCA';
    if (b.contains('BRI')) return 'Transfer BRI';
    if (b.contains('MANDIRI')) return 'Transfer Mandiri';
    if (b.contains('BNI')) return 'Transfer BNI';
    if (slipType == 'TELLER_DEPOSIT_SLIP') return 'Transfer BCA';
    return 'Lainnya';
  }

  factory ParsedBankReceipt.fromMap(Map<String, dynamic> map, [String rawText = '']) {
    DateTime? parsedDate;
    final rDate = (map['rawDate'] ?? '').toString();
    if (rDate.isNotEmpty) {
      parsedDate = BankSlipParser.parseDateString(rDate);
    }
    if (parsedDate == null && map['date'] != null) {
      if (map['date'] is String) {
        parsedDate = DateTime.tryParse(map['date']);
      }
    }

    double parsedAmount = 0.0;
    if (map['amount'] is num) {
      parsedAmount = (map['amount'] as num).toDouble();
    } else if (map['amount'] is String) {
      parsedAmount = BankSlipParser.parseCurrencyString(map['amount']);
    }

    return ParsedBankReceipt(
      isBankSlip: map['isBankSlip'] == true,
      slipType: (map['slipType'] ?? 'TRANSFER_SLIP').toString(),
      bank: (map['bank'] ?? '').toString(),
      amount: parsedAmount,
      date: parsedDate,
      rawDate: rDate,
      refNumber: (map['refNumber'] ?? map['refNo'] ?? '').toString(),
      sender: (map['sender'] ?? map['penyetor'] ?? map['senderNameFromSlip'] ?? '').toString(),
      recipient: (map['recipient'] ?? '').toString(),
      berita: (map['berita'] ?? '').toString(),
      rawOcrText: (map['rawOcrText'] ?? rawText).toString(),
    );
  }
}

class BankSlipParser {
  static const List<String> bankKeywords = [
    'BCA', 'KLIKBCA', 'MYBCA', 'SETORAN TUNAI', 'BUKTI SETORAN',
    'BRI', 'BRIMO', 'QLOLA', 'BANK RAKYAT INDONESIA',
    'MANDIRI', 'LIVIN', 'BANK MANDIRI',
    'BNI', 'WONDR', 'BANK NEGARA INDONESIA',
    'BSI', 'SEABANK', 'DANAMON', 'PERMATA', 'BANK JATENG'
  ];

  static double parseCurrencyString(String rawStr) {
    if (rawStr.trim().isEmpty) return 0.0;
    String s = rawStr.trim();

    if (s.contains('.') && s.contains(',')) {
      final lastDot = s.lastIndexOf('.');
      final lastComma = s.lastIndexOf(',');
      if (lastComma > lastDot) {
        // Format Indo: 11.750.000,00
        final intPart = s.substring(0, lastComma).replaceAll('.', '');
        final decPart = s.substring(lastComma + 1);
        s = '$intPart.$decPart';
      } else {
        // Format US: 11,750,000.00
        final intPart = s.substring(0, lastDot).replaceAll(',', '');
        final decPart = s.substring(lastDot + 1);
        s = '$intPart.$decPart';
      }
    } else if (s.contains('.')) {
      final parts = s.split('.');
      if (parts.length > 1) {
        final lastPart = parts.last;
        if (lastPart.length <= 2) {
          // Desimal sen: 11.750.000.00 -> 11750000.00
          final intPart = parts.sublist(0, parts.length - 1).join('');
          s = '$intPart.$lastPart';
        } else {
          // Ribuan: 11.750.000
          s = parts.join('');
        }
      }
    } else if (s.contains(',')) {
      final parts = s.split(',');
      if (parts.length > 1) {
        final lastPart = parts.last;
        if (lastPart.length <= 2) {
          final intPart = parts.sublist(0, parts.length - 1).join('');
          s = '$intPart.$lastPart';
        } else {
          s = parts.join('');
        }
      }
    }

    s = s.replaceAll(RegExp(r'[^0-9.]'), '');
    return double.tryParse(s) ?? 0.0;
  }

  static DateTime? parseDateString(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return null;

    // 1. dd/MM/yyyy atau dd-MM-yyyy atau dd.MM.yyyy
    final dmyMatch = RegExp(r'\b(\d{1,2})[\/\.\-](\d{1,2})[\/\.\-](\d{2,4})\b').firstMatch(clean);
    if (dmyMatch != null) {
      final day = int.tryParse(dmyMatch.group(1)!) ?? 1;
      final month = int.tryParse(dmyMatch.group(2)!) ?? 1;
      int year = int.tryParse(dmyMatch.group(3)!) ?? DateTime.now().year;
      if (year < 100) year += 2000;
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return DateTime(year, month, day);
      }
    }

    // 2. yyyy-MM-dd atau yyyy/MM/dd atau yyyy.MM.dd
    final ymdMatch = RegExp(r'\b(\d{4})[\/\.\-](\d{1,2})[\/\.\-](\d{1,2})\b').firstMatch(clean);
    if (ymdMatch != null) {
      final year = int.tryParse(ymdMatch.group(1)!) ?? DateTime.now().year;
      final month = int.tryParse(ymdMatch.group(2)!) ?? 1;
      final day = int.tryParse(ymdMatch.group(3)!) ?? 1;
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return DateTime(year, month, day);
      }
    }

    // 3. dd MMM yyyy (e.g. 26 Nov 2026 atau 01 Oktober 2026)
    final textMatch = RegExp(r'(\d{1,2})\s+([A-Za-z]{3,9})\s+(\d{2,4})').firstMatch(clean);
    if (textMatch != null) {
      final day = int.tryParse(textMatch.group(1)!) ?? 1;
      final monthStr = textMatch.group(2)!.toLowerCase();
      int year = int.tryParse(textMatch.group(3)!) ?? DateTime.now().year;
      if (year < 100) year += 2000;

      int month = 1;
      if (monthStr.startsWith('jan')) month = 1;
      else if (monthStr.startsWith('feb')) month = 2;
      else if (monthStr.startsWith('mar')) month = 3;
      else if (monthStr.startsWith('apr')) month = 4;
      else if (monthStr.startsWith('mei') || monthStr.startsWith('may')) month = 5;
      else if (monthStr.startsWith('jun')) month = 6;
      else if (monthStr.startsWith('jul')) month = 7;
      else if (monthStr.startsWith('agu') || monthStr.startsWith('aug')) month = 8;
      else if (monthStr.startsWith('sep')) month = 9;
      else if (monthStr.startsWith('okt') || monthStr.startsWith('oct')) month = 10;
      else if (monthStr.startsWith('nov')) month = 11;
      else if (monthStr.startsWith('des') || monthStr.startsWith('dec')) month = 12;

      return DateTime(year, month, day);
    }

    return null;
  }

  static ParsedBankReceipt parse(String ocrText) {
    if (ocrText.trim().isEmpty) return ParsedBankReceipt();

    final upper = ocrText.toUpperCase();
    final clean = ocrText.replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '').trim();

    // 1. Deteksi Bank & Tipe Slip
    String bankName = '';
    bool isTellerSlip = false;

    if (upper.contains('SETORAN TUNAI') || upper.contains('BUKTI SETORAN') || upper.contains('PENYETOR') || upper.contains('TELLER')) {
      isTellerSlip = true;
    }

    if (upper.contains('BCA') || upper.contains('KLIKBCA') || upper.contains('MYBCA') || isTellerSlip) {
      bankName = 'BCA';
    } else if (upper.contains('BRI') || upper.contains('BRIMO') || upper.contains('QLOLA')) {
      bankName = 'BRI';
    } else if (upper.contains('MANDIRI') || upper.contains('LIVIN')) {
      bankName = 'MANDIRI';
    } else if (upper.contains('BNI') || upper.contains('WONDR')) {
      bankName = 'BNI';
    } else if (upper.contains('BSI')) {
      bankName = 'BSI';
    }

    // 2. Deteksi Tanggal
    String rawDate = '';
    DateTime? parsedDate;
    final dateMatch = RegExp(r'(?:Tanggal|Tanggal Efektif|Tgl|Waktu|Date)\s*[:=]?\s*([0-9]{1,2}[\/\.\-\s][0-9A-Za-z]{2,8}[\/\.\-\s][0-9]{2,4})', caseSensitive: false).firstMatch(clean) ??
        RegExp(r'(\d{1,2}\s+[A-Za-z]{3,9}\s+\d{2,4})').firstMatch(clean) ??
        RegExp(r'\b(\d{1,2}[\/\.\-]\d{1,2}[\/\.\-]\d{2,4})\b').firstMatch(clean) ??
        RegExp(r'\b(\d{4}[\/\.\-]\d{1,2}[\/\.\-]\d{1,2})\b').firstMatch(clean);

    if (dateMatch != null) {
      rawDate = dateMatch.group(1)!.trim();
      parsedDate = parseDateString(rawDate);
    }

    if (dateMatch != null) {
      rawDate = dateMatch.group(1)!.trim();
      parsedDate = parseDateString(rawDate);
    }

    // 3. Deteksi Nominal (Split Line Recovery + Normal)
    double amount = 0.0;

    // A. Teller BCA Split Line: "Rp 74,844" + "4.844, 962.00" -> 74844962
    final splitLineMatch = RegExp(r'Rp\s*([0-9]{1,3})[,.]([0-9]{3})\s*[\r\n]+(?:[^\r\n]*?[,. ]*)?([0-9]{3})[,.]\s*([0-9]{2,3})(?:[,.][0-9]{2})?', caseSensitive: false).firstMatch(clean);
    if (splitLineMatch != null) {
      final millions = splitLineMatch.group(1)!;
      final thousands = splitLineMatch.group(2)!;
      final remainder = splitLineMatch.group(4)!;
      amount = double.tryParse('$millions$thousands$remainder') ?? 0.0;
    }

    // B. Header IDR amount: "IDR 74,844,962.00"
    if (amount <= 0) {
      final idrMatch = RegExp(r'IDR\s*([0-9.,]+)', caseSensitive: false).firstMatch(clean);
      if (idrMatch != null) {
        amount = parseCurrencyString(idrMatch.group(1)!);
      }
    }

    // C. "Nominal : Rp 13.166.840" / "Jumlah : Rp 22.070.725"
    if (amount <= 0) {
      final nominalMatch = RegExp(r'(?:Nominal|Jumlah|Total|Amount|Nilai)\s*[:=]?\s*Rp\.?\s*([0-9.,]+)', caseSensitive: false).firstMatch(clean) ??
          RegExp(r'Rp\.?\s*([0-9]{1,3}(?:[.,][0-9]{3})+(?:[.,][0-9]{2})?)', caseSensitive: false).firstMatch(clean);
      if (nominalMatch != null) {
        amount = parseCurrencyString(nominalMatch.group(1)!);
      }
    }

    // D. Mutasi rekening / CR line: e.g. "32.900.000,00 CR"
    if (amount <= 0) {
      final crMatch = RegExp(r'([0-9]{1,3}(?:[.,][0-9]{3})+(?:[.,][0-9]{2})?)\s*CR\b', caseSensitive: false).firstMatch(clean);
      if (crMatch != null) {
        amount = parseCurrencyString(crMatch.group(1)!);
      }
    }

    // 4. Deteksi No. Referensi
    String refNumber = '';
    final refMatch = RegExp(r'(?:Nomor Referensi|No\.?\s*Ref(?:erensi)?|Ref(?:erensi)?\s*No|No\.?\s*Transaksi)\s*[:=]?\s*([A-Za-z0-9\-_]+)', caseSensitive: false).firstMatch(clean) ??
        RegExp(r'\b(MLT[0-9]{6,12}|WS[0-9]{6,12}|[0-9]{16,24})\b', caseSensitive: false).firstMatch(clean);
    if (refMatch != null) {
      refNumber = refMatch.group(1)!.trim();
    }

    // 5. Deteksi Pengirim / Penyetor
    String sender = '';
    final penyetorMatch = RegExp(r'(?:Nama Penyetor|Penyetor|Pengirim|Dari Rekening|Nama Pengirim)\s*[:=]?\s*([^\r\n]+)', caseSensitive: false).firstMatch(clean);
    if (penyetorMatch != null) {
      final rawSender = penyetorMatch.group(1)!.trim();
      // Bersihkan jika ada noise OCR
      sender = rawSender.replaceAll(RegExp(r'^[&:\- ]+'), '').trim();
    }

    // 6. Deteksi Penerima (utamakan Nama Penerima jika ada)
    String recipient = '';
    final namaPenerimaMatch = RegExp(r'Nama\s+Penerima\s*[:=]?\s*([^\r\n]+)', caseSensitive: false).firstMatch(clean);
    if (namaPenerimaMatch != null) {
      recipient = namaPenerimaMatch.group(1)!.trim().replaceAll(RegExp(r'^[&:\- ]+'), '');
    } else {
      final recipientMatch = RegExp(r'(?:Penerima|Tujuan Transfer|Ke Rekening)\s*[:=]?\s*([^\r\n]+)', caseSensitive: false).firstMatch(clean);
      if (recipientMatch != null) {
        recipient = recipientMatch.group(1)!.trim().replaceAll(RegExp(r'^[&:\- ]+'), '');
      }
    }

    // 7. Deteksi Berita
    String berita = '';
    final beritaMatch = RegExp(r'Berita\s*[:=]?\s*([^\r\n]+)', caseSensitive: false).firstMatch(clean);
    if (beritaMatch != null) {
      final b = beritaMatch.group(1)!.trim();
      if (b != '-' && !b.startsWith('08') && !b.toLowerCase().contains('handphone')) {
        berita = b;
      }
    }

    final isSlip = bankName.isNotEmpty || amount > 0 || isTellerSlip || refNumber.isNotEmpty;

    return ParsedBankReceipt(
      isBankSlip: isSlip,
      slipType: isTellerSlip ? 'TELLER_DEPOSIT_SLIP' : 'TRANSFER_SLIP',
      bank: bankName,
      amount: amount,
      date: parsedDate,
      rawDate: rawDate,
      refNumber: refNumber,
      sender: sender,
      recipient: recipient,
      berita: berita,
      rawOcrText: clean,
    );
  }
}
