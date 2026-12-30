import 'package:cloud_firestore/cloud_firestore.dart';

class BoWaContact {
  final String id;
  final String name;
  final String phone;
  final String role;
  final String template;
  final String defaultFileType; // Comma-separated subset of 'pdf', 'excel', 'png' (supports legacy 'both'/'all')

  const BoWaContact({
    required this.id,
    required this.name,
    required this.phone,
    this.role = '',
    this.template = '',
    this.defaultFileType = 'pdf',
  });

  Set<String> get _typeTokens {
    final raw = defaultFileType.toLowerCase().trim();
    if (raw == 'both') return {'pdf', 'excel'};
    if (raw == 'all') return {'pdf', 'excel', 'png'};
    final tokens = raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e == 'pdf' || e == 'excel' || e == 'png')
        .toSet();
    return tokens.isEmpty ? {'pdf'} : tokens;
  }

  bool get includePdfByDefault => _typeTokens.contains('pdf');

  bool get includeExcelByDefault => _typeTokens.contains('excel');

  bool get includePngByDefault => _typeTokens.contains('png');

  String get formatBadgeLabel {
    final parts = <String>[
      if (includePdfByDefault) 'PDF',
      if (includeExcelByDefault) 'Excel',
      if (includePngByDefault) 'Foto PNG',
    ];
    return parts.isEmpty ? 'PDF' : parts.join(' + ');
  }

  static String encodeDefaultFileTypes({
    required bool pdf,
    required bool excel,
    required bool png,
  }) {
    final parts = <String>[
      if (pdf) 'pdf',
      if (excel) 'excel',
      if (png) 'png',
    ];
    return parts.isEmpty ? 'pdf' : parts.join(',');
  }

  factory BoWaContact.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final rawType = (data['defaultFileType'] ?? 'pdf').toString().toLowerCase().trim();
    return BoWaContact(
      id: doc.id,
      name: (data['name'] ?? '').toString(),
      phone: (data['phone'] ?? '').toString(),
      role: (data['role'] ?? '').toString(),
      template: (data['template'] ?? '').toString(),
      defaultFileType: rawType.isEmpty ? 'pdf' : rawType,
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'name': name,
      'phone': phone,
      'role': role,
      'template': template,
      'defaultFileType': defaultFileType,
      'updatedAt': FieldValue.serverTimestamp(),
    };
  }
}
