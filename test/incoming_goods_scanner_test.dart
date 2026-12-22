import 'package:flutter_test/flutter_test.dart';
import 'package:cashier_app/models/product.dart';
import 'package:cashier_app/services/incoming_goods_scanner_service.dart';

void main() {
  final sampleProducts = [
    Product(
      id: 'kornet_ayam_400',
      name: 'KORNET AYAM LOYANG 400 G',
      price: 25000,
      stock: 10,
      isiKarton: 15,
      sizeGrams: 400,
      odooName: '[PRODUK JADI] Kornet Ayam @ 400 gr',
    ),
    Product(
      id: 'kornet_sapi_400',
      name: 'KORNET SAPI 400 G',
      price: 35000,
      stock: 5,
      isiKarton: 15,
      sizeGrams: 400,
    ),
    Product(
      id: 'brs_coklat_13s_500',
      name: 'BRS COKLAT 13S 500 G',
      price: 30688,
      stock: 0,
      isiKarton: 15,
      sizeGrams: 500,
    ),
    Product(
      id: 'brs_coklat_24s_500',
      name: 'BRS COKLAT 24S 500 G',
      price: 30688,
      stock: 0,
      isiKarton: 15,
      sizeGrams: 500,
    ),
    Product(
      id: 'brs_coklat_7s_500',
      name: 'BRS COKLAT 7S 500 G',
      price: 30688,
      stock: 0,
      isiKarton: 15,
      sizeGrams: 500,
      odooName: '[PRODUK LK] BRS ORI 7 PCS 500 g LK',
    ),
    Product(
      id: 'brs_merah_24_500',
      name: 'BRS MERAH 24 500G',
      price: 36691,
      stock: 150,
      isiKarton: 15,
      sizeGrams: 500,
    ),
    Product(
      id: 'brs_merah_8_115',
      name: 'BRS MERAH 8 115 G',
      price: 8500,
      stock: 0,
      isiKarton: 15,
      sizeGrams: 115,
    ),
  ];

  group('IncomingGoodsScannerService', () {
    test('parses Odoo Order# S58662 delivery PDF text accurately and ignores addresses/totals', () {
      const sampleOdooText = '''
CV Fivafood and Meat Supply
Jl Pembangunan II, Jati Bening No 27, RT001 RW005
Jati Bening Baru, Kec Pondok Gede
Bekasi
Indonesia

Order# S58662
Your Reference:   Order Date: 12/21/2026 10:44:43   Sales Person: Dessy Natalia
Customer Address:
PT Putra Fiva Sejahtera ( JAWA TENGAH )
Bpk. Joko Setiawan
Jln. MT. Haryono no 27 Manahan Solo
Jawa Tengah (ID)
Indonesia

Description                           Quantity   Unit Price   Taxes   Price
[PRODUK JADI] Kornet Ayam @ 400 gr         100            0     ST1    Rp 0
[PRODUK JADI] BRS 13 PCS 500 g             750            0     ST1    Rp 0
[PRODUK JADI] BRS 24 PCS @ 500 g           675            0     ST1    Rp 0
[PRODUK JADI] BRS ORI 7 PCS 500 g          150            0     ST1    Rp 0
[PRODUK JADI] BRS Merah 24 PCS @ 500 g   1,050            0     ST1    Rp 0

Total Without Taxes   Rp 0
Taxes                 Rp 0
Total                 Rp 0
''';

      final result = IncomingGoodsScannerService.parseDocumentText(
        rawText: sampleOdooText,
        fileName: 'Order_S58662.pdf',
        extractionMethod: 'PDF_TEXT',
        products: sampleProducts,
      );

      expect(result.orderNo, 'S58662');
      expect(result.orderDateText, contains('12/21/2026'));
      expect(result.items.length, 5);

      expect(result.items[0].qtyPack, 100);
      expect(result.items[0].matchedProduct?.id, 'kornet_ayam_400');

      expect(result.items[1].qtyPack, 750);
      expect(result.items[1].matchedProduct?.id, 'brs_coklat_13s_500');

      expect(result.items[2].qtyPack, 675);
      expect(result.items[2].matchedProduct?.id, 'brs_coklat_24s_500');

      expect(result.items[3].qtyPack, 150);
      expect(result.items[3].matchedProduct?.id, 'brs_coklat_7s_500');

      expect(result.items[4].qtyPack, 1050);
      expect(result.items[4].matchedProduct?.id, 'brs_merah_24_500');
    });

    test('handles MLKit column-split OCR layout where Description and Quantity are in separate blocks', () {
      const mlkitColumnSplitText = '''
Order# S58662
Description
[PRODUK JADI] Kornet Ayam @ 400 gr
[PRODUK JADI] BRS 13 PCS 500 g
[PRODUK JADI] BRS Merah 24 PCS @ 500 g
Quantity
100
750
1,050
Unit Price
0
0
0
Taxes
ST1
ST1
ST1
Price
Rp 0
Rp 0
Rp 0
''';

      final result = IncomingGoodsScannerService.parseDocumentText(
        rawText: mlkitColumnSplitText,
        fileName: 'photo_odoo.jpg',
        extractionMethod: 'IMAGE_OCR',
        products: sampleProducts,
      );

      expect(result.items.length, 3);
      expect(result.items[0].qtyPack, 100);
      expect(result.items[0].matchedProduct?.id, 'kornet_ayam_400');
      expect(result.items[1].qtyPack, 750);
      expect(result.items[1].matchedProduct?.id, 'brs_coklat_13s_500');
      expect(result.items[2].qtyPack, 1050);
      expect(result.items[2].matchedProduct?.id, 'brs_merah_24_500');
    });

    test('recovers all 5 items from raw non-upscaled Tesseract JPEG OCR with STL/RpO/5008/500g. quirks', () {
      const realRawTesseractText = '''
J and Meat Supaiy
[=] JI Pembangunan IL Jati Baring No 27, TOOT R505
Order# S58662
Your Reference Order Date: Sales Person:
12/21/2026 10:44:43 Dessy Natalia
IPRODUK JADI] Kornet Ayam @400gr 100 0 ST1 RpO
[PRODUK JADI] BRS 13PCS 500g 750 0 STL RpO
[PRODUK JADI]BRS24 PCS @ 5008 675 0 STL RpO
[PRODUK JADI]BRS ORI 7 PCS 500g 150 0 STL RpO
[PRODUK JADI] BRS Merah 24 PCS @ 500g. 1050 0 STL RpO
Total Without Taxes Rp0
''';

      final result = IncomingGoodsScannerService.parseDocumentText(
        rawText: realRawTesseractText,
        fileName: 'WhatsApp Image 2026-12-22 at 06.40.12.jpeg',
        extractionMethod: 'IMAGE_OCR',
        products: sampleProducts,
      );

      expect(result.items.length, 5);
      expect(result.items[0].qtyPack, 100);
      expect(result.items[0].matchedProduct?.id, 'kornet_ayam_400');

      expect(result.items[1].qtyPack, 750);
      expect(result.items[1].matchedProduct?.id, 'brs_coklat_13s_500');

      expect(result.items[2].qtyPack, 675);
      expect(result.items[2].matchedProduct?.id, 'brs_coklat_24s_500');

      expect(result.items[3].qtyPack, 150);
      expect(result.items[3].matchedProduct?.id, 'brs_coklat_7s_500');

      expect(result.items[4].qtyPack, 1050);
      expect(result.items[4].matchedProduct?.id, 'brs_merah_24_500');
    });

    test('recovers all 5 items from 2.5x upscaled Tesseract OCR with glued tokens and cent symbol', () {
      const upscaledTesseractText = '''
CV Fivafood and Meat Supply
Order# S58662
Description Quantity Unit Price Taxes Price
(PRODUK JADI] Kornet Ayam @ 400 gr 100 0 ST1 RpO
(PRODUK JADI]BRS13PCS500¢g 750 0 ST1 RpO
(PRODUK JADI]BRS24PCS@ 500 g 675 0 ST1 RpO
(PRODUK JADI]BRSORI7PCS500¢g 150 0 ST1 RpO
(PRODUK JADI]BRSMerah 24 PCS@ 500 g 1,050 0 ST1 RpO
Total Without Taxes RpO
''';

      final result = IncomingGoodsScannerService.parseDocumentText(
        rawText: upscaledTesseractText,
        fileName: 'upscaled.jpg',
        extractionMethod: 'IMAGE_OCR',
        products: sampleProducts,
      );

      expect(result.items.length, 5);
      expect(result.items[0].qtyPack, 100);
      expect(result.items[0].matchedProduct?.id, 'kornet_ayam_400');

      expect(result.items[1].qtyPack, 750);
      expect(result.items[1].matchedProduct?.id, 'brs_coklat_13s_500');

      expect(result.items[2].qtyPack, 675);
      expect(result.items[2].matchedProduct?.id, 'brs_coklat_24s_500');

      expect(result.items[3].qtyPack, 150);
      expect(result.items[3].matchedProduct?.id, 'brs_coklat_7s_500');

      expect(result.items[4].qtyPack, 1050);
      expect(result.items[4].matchedProduct?.id, 'brs_merah_24_500');
    });
  });
}
