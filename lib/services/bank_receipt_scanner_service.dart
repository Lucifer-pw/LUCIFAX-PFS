import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:path_provider/path_provider.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'bank_slip_parser.dart';

class ScanRawTextOutcome {
  final String? text;
  final String? failureReason;

  const ScanRawTextOutcome({this.text, this.failureReason});
}

class BankReceiptScannerService {
  /// Extract plain raw OCR text from any document image (used for Odoo Delivery / Stock-In docs as well as slips).
  /// Uses Google MLKit locally on Android/Mobile, and Firestore `ocr_requests` queue (WA Gateway Tesseract) on Web.
  static Future<String?> scanRawText(Uint8List imageBytes, {bool highRes = false}) async {
    final outcome = await scanRawTextDetailed(imageBytes, highRes: highRes);
    return outcome.text;
  }

  static Future<ScanRawTextOutcome> scanRawTextDetailed(
    Uint8List imageBytes, {
    bool highRes = false,
  }) async {
    if (imageBytes.isEmpty) {
      return const ScanRawTextOutcome(failureReason: 'File gambar kosong.');
    }

    if (!kIsWeb) {
      try {
        final rawText = await _extractRawTextViaMlKit(imageBytes);
        if (rawText != null && rawText.trim().isNotEmpty) {
          return ScanRawTextOutcome(text: rawText);
        }
      } catch (e) {
        debugPrint('[SCAN RAW TEXT] MLKit error: $e. Falling back to Firestore OCR queue...');
      }
    }

    return _extractRawTextViaFirestoreQueue(imageBytes, highRes: highRes);
  }

  static Future<String?> _extractRawTextViaMlKit(Uint8List bytes) async {
    final tempDir = await getTemporaryDirectory();
    final tempFile = File('${tempDir.path}/temp_doc_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await tempFile.writeAsBytes(bytes);

    final inputImage = InputImage.fromFile(tempFile);
    final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);

    try {
      final RecognizedText recognizedText = await textRecognizer.processImage(inputImage);
      final rawText = recognizedText.text;
      try {
        await tempFile.delete();
      } catch (_) {}
      return rawText.trim().isEmpty ? null : rawText;
    } finally {
      textRecognizer.close();
    }
  }

  static Future<ScanRawTextOutcome> _extractRawTextViaFirestoreQueue(
    Uint8List bytes, {
    bool highRes = false,
  }) async {
    final db = FirebaseFirestore.instance;
    final compressedBytes = highRes ? _compressForDocumentOcr(bytes) : _compressForOcr(bytes);
    final b64 = base64Encode(compressedBytes);
    final int timeoutSec = highRes ? 45 : 15;

    DocumentReference<Map<String, dynamic>> docRef;
    try {
      docRef = await db.collection('ocr_requests').add({
        'imageBase64': b64,
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      return ScanRawTextOutcome(
        failureReason: 'Gagal mengirim foto ke antrean OCR Firestore: $e',
      );
    }

    final completer = Completer<ScanRawTextOutcome>();

    final sub = docRef.snapshots().listen(
      (snap) {
        if (!snap.exists) return;
        final data = snap.data();
        final status = data?['status'] as String?;
        if (status == 'completed' && data?['result'] != null) {
          final resMap = Map<String, dynamic>.from(data!['result'] as Map);
          final rawText = (resMap['rawOcrText'] ?? '').toString().trim();
          if (!completer.isCompleted) {
            if (rawText.isEmpty) {
              completer.complete(
                const ScanRawTextOutcome(
                  failureReason: 'WA Gateway OCR selesai memindai, tetapi tidak menemukan teks pada gambar.',
                ),
              );
            } else {
              completer.complete(ScanRawTextOutcome(text: rawText));
            }
          }
        } else if (status == 'error') {
          final errMsg = (data?['error'] ?? 'Error OCR tidak diketahui').toString();
          if (!completer.isCompleted) {
            completer.complete(
              ScanRawTextOutcome(failureReason: 'WA Gateway OCR error: $errMsg'),
            );
          }
        }
      },
      onError: (e) {
        if (!completer.isCompleted) {
          completer.complete(
            ScanRawTextOutcome(failureReason: 'Koneksi stream antrean OCR terputus: $e'),
          );
        }
      },
    );

    try {
      final result = await completer.future.timeout(Duration(seconds: timeoutSec));
      try {
        await docRef.delete();
      } catch (_) {}
      return result;
    } on TimeoutException {
      try {
        await docRef.delete();
      } catch (_) {}
      return ScanRawTextOutcome(
        failureReason:
            'WA Gateway OCR tidak merespons dalam $timeoutSec detik. Pastikan WA Gateway di Termux aktif & terkoneksi (atau gunakan file PDF asli Odoo).',
      );
    } catch (e) {
      try {
        await docRef.delete();
      } catch (_) {}
      return ScanRawTextOutcome(failureReason: 'Gagal membaca hasil antrean OCR: $e');
    } finally {
      await sub.cancel();
    }
  }

  static Uint8List _compressForDocumentOcr(Uint8List raw) {
    try {
      final decoded = img.decodeImage(raw);
      if (decoded == null) return raw;

      img.Image processed = decoded;
      final int maxDim = decoded.width > decoded.height ? decoded.width : decoded.height;

      // Upscale small/compressed screenshots (e.g. WhatsApp 746x657 JPEG) so Tesseract OCR
      // doesn't misread "ST1" as "STL" or "500 g" as "5008".
      if (maxDim < 1600) {
        final double scale = (2000 / maxDim).clamp(1.5, 2.6);
        final int targetW = (decoded.width * scale).round();
        final int targetH = (decoded.height * scale).round();
        processed = img.copyResize(
          decoded,
          width: targetW,
          height: targetH,
          interpolation: img.Interpolation.cubic,
        );
        processed = img.grayscale(processed);
        processed = img.contrast(processed, contrast: 120);
      } else if (decoded.width > 2000 || decoded.height > 2000) {
        processed = img.copyResize(
          decoded,
          width: decoded.width > decoded.height ? 2000 : null,
          height: decoded.height >= decoded.width ? 2000 : null,
          interpolation: img.Interpolation.cubic,
        );
      } else if (raw.length <= 680 * 1024) {
        return raw;
      }

      Uint8List encoded = Uint8List.fromList(img.encodeJpg(processed, quality: 92));
      if (encoded.length > 680 * 1024) {
        encoded = Uint8List.fromList(img.encodeJpg(processed, quality: 82));
      }
      if (encoded.length > 680 * 1024) {
        final down = img.copyResize(
          processed,
          width: processed.width > processed.height ? 1600 : null,
          height: processed.height >= processed.width ? 1600 : null,
        );
        encoded = Uint8List.fromList(img.encodeJpg(down, quality: 80));
      }
      return encoded;
    } catch (_) {
      return raw;
    }
  }

  /// Scan bank receipt image bytes and return structured ParsedBankReceipt
  static Future<ParsedBankReceipt?> scanReceipt(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) return null;

    if (!kIsWeb) {
      // 1. Mobile Native (Android / iOS) via Google MLKit
      try {
        final result = await _scanViaMlKit(imageBytes);
        if (result != null && (result.isBankSlip || result.amount > 0 || result.date != null)) {
          return result;
        }
      } catch (e) {
        debugPrint('[SCAN RECEIPT] MLKit error: $e. Falling back to gateway...');
      }
    }

    // 2. Direct HTTP Gateway (Web or Mobile fallback, check port 3001 and 3000)
    for (final port in ['3001', '3000']) {
      try {
        final directResult = await _scanViaHttpGateway('http://localhost:$port', imageBytes);
        if (directResult != null && (directResult.isBankSlip || directResult.amount > 0 || directResult.date != null)) {
          return directResult;
        }
      } catch (_) {}
    }

    // 3. Check Active Gateway IP from Firestore
    try {
      final ipResult = await _scanViaActiveGatewayIp(imageBytes);
      if (ipResult != null && (ipResult.isBankSlip || ipResult.amount > 0 || ipResult.date != null)) {
        return ipResult;
      }
    } catch (_) {}

    // 4. Firestore Task Queue Bridge (Zero-config, works everywhere through cloud)
    try {
      final queueResult = await _scanViaFirestoreQueue(imageBytes);
      if (queueResult != null) {
        return queueResult;
      }
    } catch (e) {
      debugPrint('[SCAN RECEIPT] Firestore queue error: $e');
    }

    return null;
  }

  static Uint8List _compressForOcr(Uint8List raw) {
    if (raw.length <= 400 * 1024) return raw;
    try {
      final decoded = img.decodeImage(raw);
      if (decoded == null) return raw;
      img.Image resized = decoded;
      if (decoded.width > 1200 || decoded.height > 1200) {
        resized = img.copyResize(
          decoded,
          width: decoded.width > decoded.height ? 1200 : null,
          height: decoded.height >= decoded.width ? 1200 : null,
        );
      }
      return Uint8List.fromList(img.encodeJpg(resized, quality: 80));
    } catch (_) {
      return raw;
    }
  }

  /// On-device scan with Google MLKit
  static Future<ParsedBankReceipt?> _scanViaMlKit(Uint8List bytes) async {
    final tempDir = await getTemporaryDirectory();
    final tempFile = File('${tempDir.path}/temp_receipt_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await tempFile.writeAsBytes(bytes);

    final inputImage = InputImage.fromFile(tempFile);
    final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);

    try {
      final RecognizedText recognizedText = await textRecognizer.processImage(inputImage);
      final rawText = recognizedText.text;
      debugPrint('[MLKIT OCR RAW TEXT]:\n$rawText');

      try {
        await tempFile.delete();
      } catch (_) {}

      if (rawText.trim().isEmpty) return null;
      return BankSlipParser.parse(rawText);
    } finally {
      textRecognizer.close();
    }
  }

  /// Direct REST call to WA Gateway
  static Future<ParsedBankReceipt?> _scanViaHttpGateway(String baseUrl, Uint8List bytes) async {
    final uri = Uri.parse('$baseUrl/api/scan-receipt');
    final b64 = base64Encode(bytes);

    final response = await http.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'imageBase64': b64}),
    ).timeout(const Duration(seconds: 4));

    if (response.statusCode == 200) {
      final map = jsonDecode(response.body) as Map<String, dynamic>;
      if (map['success'] == true) {
        return ParsedBankReceipt.fromMap(map);
      }
    }
    return null;
  }

  /// Query Firestore to find running gateway IP
  static Future<ParsedBankReceipt?> _scanViaActiveGatewayIp(Uint8List bytes) async {
    final snap = await FirebaseFirestore.instance.collection('wa_gateway_session').doc('gateway').get();
    if (!snap.exists) return null;
    final data = snap.data();
    final details = data?['deviceDetails'] as Map<String, dynamic>?;
    final localIp = details?['localIp'] as String?;
    if (localIp != null && localIp.isNotEmpty && localIp != '127.0.0.1') {
      return _scanViaHttpGateway('http://$localIp:3001', bytes);
    }
    return null;
  }

  /// Send OCR task to Firestore `ocr_requests` and wait for WA Gateway worker response
  static Future<ParsedBankReceipt?> _scanViaFirestoreQueue(Uint8List bytes) async {
    final db = FirebaseFirestore.instance;
    final compressedBytes = _compressForOcr(bytes);
    final b64 = base64Encode(compressedBytes);

    final docRef = await db.collection('ocr_requests').add({
      'imageBase64': b64,
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });

    final completer = Completer<ParsedBankReceipt?>();

    final sub = docRef.snapshots().listen((snap) {
      if (!snap.exists) return;
      final data = snap.data();
      final status = data?['status'] as String?;
      if (status == 'completed' && data?['result'] != null) {
        final resMap = Map<String, dynamic>.from(data!['result'] as Map);
        if (!completer.isCompleted) {
          completer.complete(ParsedBankReceipt.fromMap(resMap));
        }
      } else if (status == 'error') {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      }
    });

    try {
      final result = await completer.future.timeout(const Duration(seconds: 12));
      // Cleanup doc after completed
      try {
        await docRef.delete();
      } catch (_) {}
      return result;
    } catch (_) {
      return null;
    } finally {
      await sub.cancel();
    }
  }
}
