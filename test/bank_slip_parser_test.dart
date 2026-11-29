import 'package:flutter_test/flutter_test.dart';
import 'package:cashier_app/services/bank_slip_parser.dart';

void main() {
  group('BankSlipParser Unit Tests', () {
    test('Slip BCA Teller (Cash Deposit)', () {
      const ocrText = '''
BCA BUKTI SETORAN
IDR 74,844,962.00
Waktu : 26/11/2026 - 14:15:59
Cabang : BCA PURBALINGGA
Jenis Transaksi : SETORAN TUNAI
No. Rekening Penerima : 2306039099
Nama Penerima : PUTRA FIVA SEJAHTERA PT
Nominal : RP 74,844,962.00
Nomor Handphone : 088228961453
Nama Penyetor : CV HANA MAKMUR
No. Rek/No. ID Penyetor : 0979022222
No. Referensi : MLT9772846
''';

      final parsed = BankSlipParser.parse(ocrText);
      expect(parsed.isBankSlip, isTrue);
      expect(parsed.bank, 'BCA');
      expect(parsed.mappedPaymentMethod, 'Transfer BCA');
      expect(parsed.amount, 74844962.0);
      expect(parsed.date, DateTime(2026, 11, 26));
      expect(parsed.refNumber, 'MLT9772846');
      expect(parsed.sender, contains('HANA MAKMUR'));
    });

    test('KlikBCA Transfer Dana Internet Banking', () {
      const ocrText = '''
KlikBCA INTERNET BANKING
BUKTI TRANSAKSI TRANSFER DANA
Tanggal : 03/11/2026
Jam : 18:05:55
Nomor Referensi : 9501120261103180555353571A2FF0012D9
Tujuan Transfer : 2306039099
Nama Penerima : PUTRA FIVA SEJAHTERA PT
Jumlah : Rp. 22.070.725,00
Berita : -
Status : TRANSAKSI BERHASIL
''';

      final parsed = BankSlipParser.parse(ocrText);
      expect(parsed.isBankSlip, isTrue);
      expect(parsed.bank, 'BCA');
      expect(parsed.mappedPaymentMethod, 'Transfer BCA');
      expect(parsed.amount, 22070725.0);
      expect(parsed.date, DateTime(2026, 11, 3));
      expect(parsed.refNumber, '9501120261103180555353571A2FF0012D9');
      expect(parsed.recipient, contains('PUTRA FIVA'));
    });

    test('BRImo / Bank Jateng Mutation Line', () {
      const ocrText = '''
24/11/2026 SWITCHING CR TRF ZULIANA 002 NEW BRI MOB 0908 32.900.000,00 CR
''';

      final parsed = BankSlipParser.parse(ocrText);
      expect(parsed.isBankSlip, isTrue);
      expect(parsed.bank, 'BRI');
      expect(parsed.mappedPaymentMethod, 'Transfer BRI');
      expect(parsed.amount, 32900000.0);
      expect(parsed.date, DateTime(2026, 11, 24));
    });

    test('Date with dots and dashes (Faktur #625 LG FF: 01.10.2026 or 01-10-2026)', () {
      const ocrDot = '''
BCA TRANSFER
TGL : 01.10.2026
NOMINAL : RP 3.781.759
BERITA : LUNAS 625 LG
''';
      final parsedDot = BankSlipParser.parse(ocrDot);
      expect(parsedDot.amount, 3781759.0);
      expect(parsedDot.date, DateTime(2026, 10, 1));

      const ocrDash = '''
m-BCA TRANSFER BERHASIL
Tanggal : 01-10-2026 10:25:00
Jumlah : Rp 3.781.759
''';
      final parsedDash = BankSlipParser.parse(ocrDash);
      expect(parsedDash.amount, 3781759.0);
      expect(parsedDash.date, DateTime(2026, 10, 1));
    });

    test('SeaBank to BCA (Wimbo Wiek Kustanto Rp 32.801.970)', () {
      const ocrSeaBank = '''
SeaBank
Bukti Transaksi
Rp 32.801.970
Dari Wimbo Wiek Kustanto (SeaBank)
Ke Putra Fiva Sejahtera Pt (BCA)
Jumlah Transfer Rp 32.801.970
Biaya Transfer Rp 2.500 GRATIS
Jumlah Total Rp 32.801.970
No. Transaksi 2026100643509602757971914
Metode Transaksi BI-FAST
Waktu Transaksi 06 Okt 2026, 10:35
''';
      final parsed = BankSlipParser.parse(ocrSeaBank);
      expect(parsed.isBankSlip, isTrue);
      expect(parsed.amount, 32801970.0);
      expect(parsed.bank, 'BCA');
      expect(parsed.mappedPaymentMethod, 'Transfer BCA');
      expect(parsed.date, DateTime(2026, 10, 6));
      expect(parsed.refNumber, '2026100643509602757971914');
    });
  });
}
