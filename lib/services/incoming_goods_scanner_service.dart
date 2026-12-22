import 'package:flutter/foundation.dart';
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import '../models/product.dart';
import 'bank_receipt_scanner_service.dart';

class ScannedIncomingItem {
  final String rawLine;
  final String extractedName;
  final Product? matchedProduct;
  final double qtyPack;
  final int confidenceScore;

  const ScannedIncomingItem({
    required this.rawLine,
    required this.extractedName,
    required this.matchedProduct,
    required this.qtyPack,
    required this.confidenceScore,
  });
}

class IncomingGoodsScanResult {
  final String fileName;
  final String extractionMethod; // 'PDF_TEXT', 'PDF_OCR', 'IMAGE_OCR'
  final String rawText;
  final String? orderNo;
  final String? orderDateText;
  final String? failureMessage;
  final List<ScannedIncomingItem> items;

  const IncomingGoodsScanResult({
    required this.fileName,
    required this.extractionMethod,
    required this.rawText,
    required this.items,
    this.orderNo,
    this.orderDateText,
    this.failureMessage,
  });
}

class IncomingGoodsScannerService {
  static bool _isPdfBytes(Uint8List bytes, String fileName) {
    if (fileName.toLowerCase().trim().endsWith('.pdf')) return true;
    if (bytes.length >= 4 &&
        bytes[0] == 0x25 && // %
        bytes[1] == 0x50 && // P
        bytes[2] == 0x44 && // D
        bytes[3] == 0x46) {
      return true;
    }
    return false;
  }

  /// Hybrid scan:
  /// 1) Digital PDF -> Instant Syncfusion text extraction (Web + Android, no gateway needed)
  /// 2) Scanned/Image-only PDF -> Rasterize pages + OCR (MLKit on Android / Gateway on Web)
  /// 3) Image file -> OCR (MLKit on Android / Gateway on Web)
  static Future<IncomingGoodsScanResult> scanFile({
    required Uint8List bytes,
    required String fileName,
    required List<Product> products,
  }) async {
    if (_isPdfBytes(bytes, fileName)) {
      String layoutText = '';
      String plainText = '';
      try {
        final doc = PdfDocument(inputBytes: bytes);
        try {
          final extractor = PdfTextExtractor(doc);
          layoutText = extractor.extractText(layoutText: true).trim();
          plainText = extractor.extractText(layoutText: false).trim();
        } finally {
          doc.dispose();
        }
      } catch (e) {
        debugPrint('[INCOMING SCAN] PDF text extraction failed: $e');
      }

      if (layoutText.length >= 25 || plainText.length >= 25) {
        final primary = layoutText.length >= 25
            ? parseDocumentText(
                rawText: layoutText,
                fileName: fileName,
                extractionMethod: 'PDF_TEXT',
                products: products,
              )
            : null;
        if (primary != null && primary.items.isNotEmpty) {
          return primary;
        }
        if (plainText.length >= 25) {
          final fallback = parseDocumentText(
            rawText: plainText,
            fileName: fileName,
            extractionMethod: 'PDF_TEXT',
            products: products,
          );
          if (fallback.items.isNotEmpty || primary == null) {
            return fallback;
          }
          return primary;
        }
        if (primary != null) return primary;
      }

      // Image-only PDF fallback: rasterize first up-to-2 pages & OCR
      final StringBuffer ocrBuf = StringBuffer();
      String? lastFailure;
      try {
        int pageIdx = 0;
        await for (final page in Printing.raster(bytes, dpi: 220)) {
          if (pageIdx >= 2) break;
          final pngBytes = await page.toPng();
          final outcome = await BankReceiptScannerService.scanRawTextDetailed(pngBytes, highRes: true);
          if (outcome.text != null && outcome.text!.trim().isNotEmpty) {
            if (ocrBuf.isNotEmpty) ocrBuf.writeln();
            ocrBuf.writeln(outcome.text!.trim());
          } else if (outcome.failureReason != null) {
            lastFailure = outcome.failureReason;
          }
          pageIdx++;
        }
      } catch (e) {
        debugPrint('[INCOMING SCAN] PDF raster OCR error: $e');
        lastFailure ??= 'Gagal merasterisasi PDF untuk OCR: $e';
      }

      return parseDocumentText(
        rawText: ocrBuf.toString().trim(),
        fileName: fileName,
        extractionMethod: 'PDF_OCR',
        products: products,
        failureMessage: ocrBuf.isEmpty ? lastFailure : null,
      );
    }

    // Standard Image file
    final outcome = await BankReceiptScannerService.scanRawTextDetailed(bytes, highRes: true);
    final rawOcr = outcome.text ?? '';
    return parseDocumentText(
      rawText: rawOcr.trim(),
      fileName: fileName,
      extractionMethod: 'IMAGE_OCR',
      products: products,
      failureMessage: rawOcr.trim().isEmpty ? outcome.failureReason : null,
    );
  }

  static IncomingGoodsScanResult parseDocumentText({
    required String rawText,
    required String fileName,
    required String extractionMethod,
    required List<Product> products,
    String? failureMessage,
  }) {
    final normalizedText = rawText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

    final orderMatch = RegExp(
      r'(?:Order\s*#|Order\s*No\.?|PO\s*#|SO\s*#|Delivery\s*Order)\s*[:#]?\s*([A-Z0-9-]{3,20})',
      caseSensitive: false,
    ).firstMatch(normalizedText);
    final orderNo = orderMatch?.group(1)?.trim();

    final dateMatch = RegExp(
      r'(?:Order\s*Date|Tanggal)\s*[:\s\n]*(\d{1,2}[/-]\d{1,2}[/-]\d{2,4}(?:\s+\d{1,2}:\d{2}(?::\d{2})?)?)',
      caseSensitive: false,
    ).firstMatch(normalizedText);
    final orderDateText = dateMatch?.group(1)?.trim();

    final lines = normalizedText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final List<ScannedIncomingItem> items = [];
    final List<String> unmatchedDescLines = [];

    for (final line in lines) {
      if (_isHeaderOrFooterLine(line)) continue;

      final parsedRow = _extractRowDescriptionAndQty(line);
      if (parsedRow != null) {
        final match = matchProductFromOdooDescription(parsedRow.$1, products);
        if (match.product != null || _hasOdooProductMarker(line)) {
          items.add(ScannedIncomingItem(
            rawLine: line,
            extractedName: _cleanOdooDisplayTitle(parsedRow.$1),
            matchedProduct: match.product,
            qtyPack: parsedRow.$2,
            confidenceScore: match.score,
          ));
          continue;
        }
      }

      if (_hasOdooProductMarker(line)) {
        unmatchedDescLines.add(line);
      }
    }

    // Column-split fallback (e.g. MLKit grouping Description column separately from Quantity column)
    if (items.isEmpty && unmatchedDescLines.isNotEmpty) {
      final qtyColumnValues = _extractStandaloneQuantityColumn(lines);
      if (qtyColumnValues.length >= unmatchedDescLines.length) {
        for (int i = 0; i < unmatchedDescLines.length; i++) {
          final desc = unmatchedDescLines[i];
          final qty = qtyColumnValues[i];
          final match = matchProductFromOdooDescription(desc, products);
          items.add(ScannedIncomingItem(
            rawLine: '$desc -> ${qty.toInt()}',
            extractedName: _cleanOdooDisplayTitle(desc),
            matchedProduct: match.product,
            qtyPack: qty,
            confidenceScore: match.score,
          ));
        }
      }
    }

    return IncomingGoodsScanResult(
      fileName: fileName,
      extractionMethod: extractionMethod,
      rawText: normalizedText,
      orderNo: orderNo,
      orderDateText: orderDateText,
      failureMessage: failureMessage,
      items: items,
    );
  }

  static bool _hasOdooProductMarker(String line) {
    return RegExp(
      r'[\[I1l|\(\[]?\s*PRODUK\s*(?:JADI|LK|SO|FG)?\s*[\]\)]?|\b(?:BRS|BERES|KORNET|ROLADE|ROLLADE|BRATWURST|BRATWUST|SOSIS|BASO|BAKSO|NUGGET|TEMPURA|SIOMAY|OTAK|SCALLOP|MINIKU|BURGER|PATTY|DIMSUM|COCKTAIL)(?:\d|[A-Za-z])*\b',
      caseSensitive: false,
    ).hasMatch(line);
  }

  static bool _isHeaderOrFooterLine(String line) {
    final lower = line.toLowerCase().trim();
    if (lower.isEmpty) return true;
    const skipPrefixes = [
      'cv fivafood',
      'cv. fivafood',
      'pt putra fiva',
      'pt. putra fiva',
      'jl pembangunan',
      'jln.',
      'jl.',
      'jati bening',
      'jatibening',
      'bekasi',
      'indonesia',
      'jawa tengah',
      'customer address',
      'shipping address',
      'your reference',
      'order date',
      'sales person',
      'salesperson',
      'description',
      'quantity',
      'unit price',
      'total without taxes',
      'taxes',
      'bpk.',
      'bapak',
    ];
    if (skipPrefixes.any((p) => lower.startsWith(p))) return true;
    if (RegExp(r'^(?:order#|order\s*no|total\s*rp|total\s*$)', caseSensitive: false).hasMatch(lower)) {
      return true;
    }
    if (lower.contains('description') && lower.contains('quantity')) return true;
    if (lower.contains('customer address') || lower.contains('shipping address')) return true;
    if (RegExp(r'^rp\s*[\d.,O]+$', caseSensitive: false).hasMatch(lower)) return true;
    return false;
  }

  static (String, double)? _extractRowDescriptionAndQty(String rawLine) {
    String work = rawLine.trim();
    if (work.length < 4) return null;

    // 1. Strip trailing Odoo table columns after Quantity:
    //    "[UnitPrice (0)] [Taxes (ST1 / STL / STI / 5T1 / PPN)] [Price (Rp 0 / RpO)]"
    work = work.replaceFirst(
      RegExp(
        r'\s+[0O](?:[.,][0O]+)?\s+(?:[S5][T7][0-9ILl|/!]*|PPN\d*|EXEMPT)\s+(?:[RK]?p\.?\s*[\d.,O]+|[\d.,O]+)\s*$',
        caseSensitive: false,
      ),
      '',
    );
    work = work.replaceFirst(
      RegExp(
        r'\s+\d+(?:[.,]\d+)?\s+(?:[S5][T7][0-9ILl|/!]*|PPN\d*|EXEMPT)\s+(?:[RK]?p\.?\s*[\d.,O]+|[\d.,O]+)\s*$',
        caseSensitive: false,
      ),
      '',
    );
    work = work.replaceFirst(
      RegExp(
        r'\s+(?:[S5][T7][0-9ILl|/!]+|PPN\d*|EXEMPT)(?:\s+(?:[RK]?p\.?\s*[\d.,O]+|[\d.,O]+))?\s*$',
        caseSensitive: false,
      ),
      '',
    );
    work = work.replaceFirst(
      RegExp(r'\s+[RK]p\.?\s*[\d.,O]+\s*$', caseSensitive: false),
      '',
    );
    work = work.trim();

    // 2. Also handle cases where unit price `0` / `O` stayed right before end without `ST1`
    work = work.replaceFirst(RegExp(r'\s+[0O](?:[.,][0O]+)?\s*$'), '').trim();

    // 3. Extract the trailing quantity number ONLY if separated cleanly from unit words (so "500 g" or "400 gr" is NOT stripped!)
    //    Also tolerates OCR quirks like "500g.", "500¢g", or "5008" (where "g" became "8").
    final tailQtyMatch = RegExp(
      r'^(.*?(?:@?\s*(?:\d+\s*(?:¢?gr|¢?gram|¢?g|kg|8|9)|loyang|roll|rol|polos|mini|ori|merah|coklat|ayam|sapi|mbg|lk|pcs|\]|\))|\b(?:¢?gr|¢?gram|¢?g|kg)))\s*[.,;:]?\s+((?:\d{1,3}(?:,\d{3})+|\d{1,3}(?:\.\d{3})+|\d+)(?:[.,]\d+)?)\s*$',
      caseSensitive: false,
    ).firstMatch(work);

    if (tailQtyMatch != null) {
      final desc = (tailQtyMatch.group(1) ?? '').trim();
      final qtyStr = (tailQtyMatch.group(2) ?? '').trim();
      final qty = _parseOdooQuantity(qtyStr);
      if (desc.length >= 3 && qty > 0 && qty < 1000000) {
        return (desc, qty);
      }
    }

    // 4. Generic fallback when OCR dropped "g"/"gr" at end of description (requires [PRODUK ...] / item keyword marker)
    if (_hasOdooProductMarker(work)) {
      final genericMatch = RegExp(
        r'^(.+?)\s+((?:\d{1,3}(?:,\d{3})+|\d{1,3}(?:\.\d{3})+|\d{1,5})(?:[.,]\d{1,2})?)\s*$',
      ).firstMatch(work);
      if (genericMatch != null) {
        final desc = (genericMatch.group(1) ?? '').trim();
        final qtyStr = (genericMatch.group(2) ?? '').trim();
        // Guard: don't swallow gramatur numbers like 400 or 500 or 1000 if desc ends with "@"
        final looksLikeBareGramatur = RegExp(r'@\s*$').hasMatch(desc) &&
            (qtyStr == '400' || qtyStr == '500' || qtyStr == '1000' || qtyStr == '250' || qtyStr == '215');
        if (!looksLikeBareGramatur) {
          final qty = _parseOdooQuantity(qtyStr);
          if (desc.length >= 4 && qty > 0 && qty < 1000000) {
            return (desc, qty);
          }
        }
      }
    }

    return null;
  }

  static List<double> _extractStandaloneQuantityColumn(List<String> lines) {
    final List<double> vals = [];
    bool inQtySection = false;
    for (final line in lines) {
      final lower = line.toLowerCase().trim();
      if (lower == 'quantity' || lower == 'qty') {
        inQtySection = true;
        continue;
      }
      if (lower == 'unit price' || lower == 'taxes' || lower == 'price' || lower.startsWith('total without')) {
        if (inQtySection && vals.isNotEmpty) break;
        inQtySection = false;
        continue;
      }
      if (inQtySection) {
        final m = RegExp(r'^((?:\d{1,3}(?:,\d{3})+|\d+)(?:[.,]\d+)?)$').firstMatch(lower);
        if (m != null) {
          final v = _parseOdooQuantity(m.group(1)!);
          if (v > 0 && v < 1000000) vals.add(v);
        }
      }
    }
    return vals;
  }

  static double _parseOdooQuantity(String raw) {
    final s = raw.trim().replaceAll(' ', '');
    if (s.isEmpty) return 0.0;
    // English thousands comma: "1,050" or "1,050.00"
    if (RegExp(r'^\d{1,3}(?:,\d{3})+(?:\.\d+)?$').hasMatch(s)) {
      return double.tryParse(s.replaceAll(',', '')) ?? 0.0;
    }
    // Indonesian thousands dot: "1.050" or "1.050,00"
    if (RegExp(r'^\d{1,3}(?:\.\d{3})+(?:,\d+)?$').hasMatch(s)) {
      return double.tryParse(s.replaceAll('.', '').replaceAll(',', '.')) ?? 0.0;
    }
    return double.tryParse(s.replaceAll(',', '.')) ?? 0.0;
  }

  static String _cleanOdooDisplayTitle(String desc) {
    return desc.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _normalizeForOdooMatch(String s) {
    String work = s
        .toLowerCase()
        // Strip [PRODUK JADI], IPRODUK JADI], (PRODUK JADI], [PRODUK LK], etc.
        .replaceAll(
          RegExp(r'[\[i1l|\(\[]?\s*produk\s*(?:jadi|lk|so|fg)?\s*[\]\)]?', caseSensitive: false),
          ' ',
        )
        .replaceAll('@', ' ')
        .replaceAll('¢', ' ');

    // Split OCR-glued product tokens (e.g. "BRS13PCS500¢g", "BRS24", "BRSORI7PCS500g", "BRSMerah")
    work = work
        .replaceAllMapped(RegExp(r'\b(brs)(merah|coklat|ori|original|\d+)'), (m) => '${m[1]} ${m[2]}')
        .replaceAllMapped(RegExp(r'\b(ori|original|merah|coklat)(\d+)'), (m) => '${m[1]} ${m[2]}')
        .replaceAllMapped(RegExp(r'(\d+)(pcs|pc)'), (m) => '${m[1]} ${m[2]}')
        .replaceAllMapped(RegExp(r'(pcs|pc)(\d+)'), (m) => '${m[1]} ${m[2]}')
        // Recover OCR-garbled gramatur numbers (e.g. "5008" -> "500", "4009" -> "400")
        .replaceAllMapped(
          RegExp(r'\b(1000|500|400|250|215|115)[89]?(gr|gram|g|kg)?\b'),
          (m) => ' ${m[1]} ${m[2] ?? ''} ',
        );

    return work
        .replaceAll(RegExp(r'\b(lk|pcs|pc|gr|gram|g)\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static ({Product? product, int score}) matchProductFromOdooDescription(
    String rawDesc,
    List<Product> products,
  ) {
    if (products.isEmpty) return (product: null, score: 0);

    final cleanInput = _normalizeForOdooMatch(rawDesc);
    if (cleanInput.isEmpty) return (product: null, score: 0);

    // 1. Direct normalized comparison against Product.odooName or Product.name
    for (final p in products) {
      if (p.odooName.trim().isNotEmpty && _normalizeForOdooMatch(p.odooName) == cleanInput) {
        return (product: p, score: 100);
      }
      if (_normalizeForOdooMatch(p.name) == cleanInput) {
        return (product: p, score: 95);
      }
    }

    // 2. Domain-aware tokenized scoring against BOTH odooName & name
    final qTokens = cleanInput
        .replaceAll(RegExp(r'\b(500|400|250|215|115|1000)\s*g?\b'), r'$1')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();

    final bool qHasBrs = qTokens.contains('brs') || qTokens.contains('beres') || qTokens.contains('beras');
    final bool qHasMerah = qTokens.contains('merah');
    final bool qHasCoklat = qTokens.contains('coklat') || qTokens.contains('ori') || qTokens.contains('original');
    final bool qHasSapi = qTokens.contains('sapi');
    final bool qHasAyam = qTokens.contains('ayam');
    final bool qHasKornet = qTokens.contains('kornet');
    final bool qHasRollade = qTokens.contains('rollade') || qTokens.contains('rolade');
    final bool qHasRoll = qTokens.contains('roll') || qTokens.contains('rol');
    final bool qHasLoyang = qTokens.contains('loyang') || qTokens.contains('lyg');
    final bool qHasMini = qTokens.contains('mini');
    final bool qHas13 = qTokens.contains('13') || qTokens.contains('13s');
    final bool qHas24 = qTokens.contains('24') || qTokens.contains('24s');
    final bool qHas7 = qTokens.contains('7') || qTokens.contains('7s');
    final bool qHas400 = qTokens.contains('400');
    final bool qHas500 = qTokens.contains('500');
    final bool qHas1000 = qTokens.contains('1000') || qTokens.contains('1kg') || cleanInput.contains('1 kg');
    final bool qHas250 = qTokens.contains('250');
    final bool qHas215 = qTokens.contains('215');
    final bool qHas115 = qTokens.contains('115');

    Product? best;
    int bestScore = 0;

    for (final p in products) {
      final combinedName = '${p.name} ${p.odooName}'.toLowerCase();
      final normCombined = _normalizeForOdooMatch('${p.name} ${p.odooName}');
      final pTokens = normCombined.split(RegExp(r'\s+')).toSet();

      int score = 0;
      for (final qw in qTokens) {
        if (pTokens.contains(qw)) {
          score += 12;
        } else if ((qw == '13' && pTokens.contains('13s')) ||
            (qw == '24' && pTokens.contains('24s')) ||
            (qw == '7' && pTokens.contains('7s')) ||
            (qw == '13s' && pTokens.contains('13')) ||
            (qw == '24s' && pTokens.contains('24')) ||
            (qw == '7s' && pTokens.contains('7'))) {
          score += 16;
        } else if ((qw == 'beres' || qw == 'beras') && pTokens.contains('brs')) {
          score += 15;
        } else if (qw == 'ori' && (pTokens.contains('coklat') || pTokens.contains('ori'))) {
          score += 16;
        } else if (qw == 'rolade' && pTokens.contains('rollade')) {
          score += 14;
        } else if (qw == 'bratwust' && pTokens.contains('bratwurst')) {
          score += 14;
        }
      }

      if (qHasBrs) {
        if (pTokens.contains('brs')) {
          score += 15;
        } else {
          score -= 25;
        }

        if (qHasMerah) {
          if (pTokens.contains('merah')) {
            score += 35;
          } else if (pTokens.contains('coklat')) {
            score -= 40;
          }
        } else {
          // BRS ORI / BRS 13 / BRS 24 without "Merah" in Odoo => BRS COKLAT
          if (pTokens.contains('coklat')) {
            score += 25;
          } else if (pTokens.contains('merah')) {
            score -= 35;
          }
        }
      }

      if (qHasKornet && !pTokens.contains('kornet')) score -= 35;
      if (qHasRollade && !(pTokens.contains('rollade') || pTokens.contains('rolade'))) score -= 35;
      if (qHasSapi && pTokens.contains('ayam')) score -= 30;
      if (qHasAyam && pTokens.contains('sapi')) score -= 30;
      if (qHasAyam && pTokens.contains('ayam')) score += 15;
      if (qHasSapi && pTokens.contains('sapi')) score += 15;

      // Size disambiguation
      final bool pHas13 = pTokens.contains('13') || pTokens.contains('13s');
      final bool pHas24 = pTokens.contains('24') || pTokens.contains('24s');
      final bool pHas7 = pTokens.contains('7') || pTokens.contains('7s');
      if (qHas13) score += pHas13 ? 30 : -45;
      if (qHas24) score += pHas24 ? 30 : -45;
      if (qHas7) score += pHas7 ? 30 : -45;

      final bool pHas400 = pTokens.contains('400');
      final bool pHas500 = pTokens.contains('500');
      final bool pHas1000 = pTokens.contains('1000') || combinedName.contains('1 kg');
      final bool pHas250 = pTokens.contains('250');
      final bool pHas215 = pTokens.contains('215');
      final bool pHas115 = pTokens.contains('115');

      if (qHas400) score += pHas400 ? 25 : -30;
      if (qHas500) score += pHas500 ? 20 : -25;
      if (qHas1000) score += pHas1000 ? 25 : -35;
      if (qHas250) score += pHas250 ? 25 : -30;
      if (qHas215) score += pHas215 ? 25 : -30;
      if (qHas115) score += pHas115 ? 25 : -30;
      if (!qHas115 && pHas115) score -= 20;

      // Roll vs non-roll
      final bool pIsRoll = pTokens.contains('roll') || pTokens.contains('rol');
      if (qHasRoll) score += pIsRoll ? 30 : -35;
      if (!qHasRoll && pIsRoll) score -= 30;

      if (qHasLoyang && pTokens.contains('loyang')) score += 15;
      if (qHasMini && !pTokens.contains('mini')) score -= 20;
      if (!qHasMini && pTokens.contains('mini')) score -= 12;

      if (qHasCoklat && pTokens.contains('coklat')) score += 10;

      // Slight tie-breaker bonus if product already has odooName configured or is base variant (non "- 2")
      if (p.odooName.trim().isNotEmpty) score += 2;
      if (!p.name.contains(' 2 ')) score += 1;

      if (score > bestScore) {
        bestScore = score;
        best = p;
      }
    }

    return (product: bestScore >= 20 ? best : null, score: bestScore);
  }
}
