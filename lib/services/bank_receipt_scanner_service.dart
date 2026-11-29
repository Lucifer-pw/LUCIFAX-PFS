import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:path_provider/path_provider.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'bank_slip_parser.dart';

class BankReceiptScannerService {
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
