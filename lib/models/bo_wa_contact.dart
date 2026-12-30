import 'package:cloud_firestore/cloud_firestore.dart';

class BoWaContact {
  final String id;
  final String name;
  final String phone;
  final String role;
  final String template;
  final String defaultFileType; // 'pdf', 'excel', or 'both'

  const BoWaContact({
    required this.id,
    required this.name,
    required this.phone,
    this.role = '',
    this.template = '',
    this.defaultFileType = 'pdf',
  });

  bool get includePdfByDefault =>
      defaultFileType == 'pdf' || defaultFileType == 'both';

  bool get includeExcelByDefault =>
      defaultFileType == 'excel' || defaultFileType == 'both';

  factory BoWaContact.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final rawType = (data['defaultFileType'] ?? 'pdf').toString().toLowerCase();
    final safeType =
        (rawType == 'excel' || rawType == 'both') ? rawType : 'pdf';
    return BoWaContact(
      id: doc.id,
      name: (data['name'] ?? '').toString(),
      phone: (data['phone'] ?? '').toString(),
      role: (data['role'] ?? '').toString(),
      template: (data['template'] ?? '').toString(),
      defaultFileType: safeType,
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
