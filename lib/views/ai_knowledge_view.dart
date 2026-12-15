import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/ai_knowledge_rule.dart';
import '../models/customer.dart';
import '../models/product.dart';
import '../providers/product_provider.dart';
import '../providers/customer_provider.dart';
import '../services/firebase_service.dart';
import 'wa_gateway_view.dart';

class AiKnowledgeView extends StatefulWidget {
  const AiKnowledgeView({super.key});

  @override
  State<AiKnowledgeView> createState() => _AiKnowledgeViewState();
}

class _AiKnowledgeViewState extends State<AiKnowledgeView> {
  final FirebaseService _firebaseService = FirebaseService();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _generalInstructionsController = TextEditingController();

  String _selectedFilter = 'all'; // 'all', 'customer_alias', 'product_alias', 'unit', 'bonus_rule'
  bool _isLoadingInstructions = true;
  bool _isSavingInstructions = false;
  bool _isSyncingMemory = false;
  bool _isTrainingOnnx = false;

  static const _bankTermsBlacklist = [
    'CREDIT BANK', 'DEBIT ACCOUNT', 'ADMIN FEE', 'TOTAL AMOUNT',
    'TRANSFER AMOUNT', 'BI-FAST', 'BCA', 'BRI', 'MANDIRI', 'BNI',
    'SEABANK', 'SWITCHING', 'SUCCESS', 'RECEIPT', 'TELLER', 'PENYETOR',
    'SALDO', 'BIAYA', 'BUKTI', 'KLIKBCA', 'LIVIN', 'BRIMO', 'WONDR',
    'TRANSACTION', 'FUND', 'TYPE', 'DATE', 'NOW', 'PLEASE', 'KEEP',
    'THANK', 'INTERNET', 'BANKING', 'CONTACT', 'CREDIT', 'DEBIT',
    'ACCOUNT', 'REKENING', 'CENTRAL', 'ASIA',
    'SUBTOTAL', 'SUBT', 'DISKON', 'PPN', 'INVOICE', 'FAKTUR', 'ON SUBT', 'PT ON'
  ];

  bool _isBankBlacklistedTerm(String kw) {
    final clean = kw.toUpperCase().trim();
    if (clean.length < 3) return true;
    for (final term in _bankTermsBlacklist) {
      if (clean == term || clean.startsWith('$term ') || clean.endsWith(' $term') || clean.contains(' $term ')) {
        return true;
      }
    }
    if (RegExp(r'eree|anee|oops|[.\-_]{2,}').hasMatch(clean.toLowerCase())) return true;
    return false;
  }

  @override
  void initState() {
    super.initState();
    _loadGeneralInstructions();
  }

  Future<void> _loadGeneralInstructions() async {
    final text = await _firebaseService.getAiGeneralInstructions();
    if (mounted) {
      setState(() {
        _generalInstructionsController.text = text.isNotEmpty
            ? text
            : '1. Angka dengan titik di awal (seperti 4., 5.) adalah nomor urut pesan, bukan jumlah pesanan.\n'
              '2. Satuan "k" atau "ktn" berarti Karton.\n'
              '3. Tanda titik dua seperti ": 1" berarti jumlah 1 Karton.\n'
              '4. Nama "Fiva" di awal nama barang diabaikan karena merupakan merk produk.';
        _isLoadingInstructions = false;
      });
    }
  }

  Future<void> _saveGeneralInstructions() async {
    setState(() => _isSavingInstructions = true);
    await _firebaseService.saveAiGeneralInstructions(_generalInstructionsController.text.trim());
    if (mounted) {
      setState(() => _isSavingInstructions = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Catatan aturan umum AI berhasil disimpan!'),
          backgroundColor: Colors.teal,
        ),
      );
    }
  }

  Future<void> _seedDefaultRules() async {
    final defaultRules = [
      AiKnowledgeRule(id: '', type: 'unit', keyword: 'k', mappedValue: '1 Karton', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'unit', keyword: 'ktn', mappedValue: '1 Karton', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'unit', keyword: 'dus', mappedValue: '1 Karton', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'unit', keyword: 'box', mappedValue: '1 Karton', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'unit', keyword: ': 1', mappedValue: '1 Karton', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'unit', keyword: ': 2', mappedValue: '2 Karton', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'unit', keyword: 'roll', mappedValue: '1 Pack', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'unit', keyword: 'pack', mappedValue: '1 Pack', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'unit', keyword: 'pcs', mappedValue: '1 Pack', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'LG FF', mappedValue: 'LG FF (WIMBO WIEK KUSTANTO)', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'LG FF WONOSOBO', mappedValue: 'LG FF (WIMBO WIEK KUSTANTO)', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'KK FF', mappedValue: 'KK FF WONOSOBO', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'KK FF WONOSOBO', mappedValue: 'KK FF WONOSOBO', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'MMM', mappedValue: 'MAJU MARKET MANDIRI', targetId: '0002', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'ANIZA FF', mappedValue: 'ANIZA FF KENDAL', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'ANIZA FF KENDAL', mappedValue: 'ANIZA FF KENDAL', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'Pak Nardi', mappedValue: 'NARDI FF (NARDI)', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'SJJ', mappedValue: 'SUMBER JADI JAYA', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'customer_alias', keyword: 'HANA MAKMUR', mappedValue: 'HANA MAKMUR', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'ROLADE SAPI ROLL', mappedValue: 'ROLLADE SAPI ROLL 400 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'ROLADE AYAM ROLL', mappedValue: 'ROLLADE AYAM ROLL 400 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Rolade roll ayam', mappedValue: 'ROLLADE AYAM ROLL 400 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Rolade roll sapi', mappedValue: 'ROLLADE SAPI ROLL 400 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Rolade 1 kg', mappedValue: 'ROLLADE AYAM 1000 G ( MBG )', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'KORNET AYAM LOYANG', mappedValue: 'KORNET AYAM LOYANG 400 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Beres merah 24', mappedValue: 'BRS MERAH 24 500 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Beres merah', mappedValue: 'BRS MERAH 24 500 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Beres sosis merah', mappedValue: 'BRS MERAH 24 500 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Beres sapi 13', mappedValue: 'BRS COKLAT 13S 500 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Beres sapi 24', mappedValue: 'BRS COKLAT 24S 500 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Beres sapi 7', mappedValue: 'BRS COKLAT 7S 500 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Beres coklat 24', mappedValue: 'BRS COKLAT 24S 500 G', createdAt: DateTime.now()),
      AiKnowledgeRule(id: '', type: 'product_alias', keyword: 'Rolade polos 1 kg', mappedValue: 'ROLLADE AYAM 1000 G ( MBG )', createdAt: DateTime.now()),
      // Bonus / Promo Rules
      AiKnowledgeRule(id: '', type: 'bonus_rule', keyword: 'LG FF|KORNET AYAM LOYANG 400 G|40', mappedValue: 'KORNET AYAM LOYANG 400 G|1|karton', createdAt: DateTime.now()),
    ];

    final total = await _firebaseService.seedAiKnowledgeRules(defaultRules);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('🌱 Berhasil memuat & merapikan $total aturan kamus (bebas duplikat)!'),
          backgroundColor: Colors.teal,
        ),
      );
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _generalInstructionsController.dispose();
    super.dispose();
  }

  void _showAddEditRuleDialog([AiKnowledgeRule? existingRule]) {
    final isEdit = existingRule != null;
    final productProvider = Provider.of<ProductProvider>(context, listen: false);
    final customerProvider = Provider.of<CustomerProvider>(context, listen: false);

    String ruleType = existingRule?.type ?? 'product_alias';
    final keywordController = TextEditingController(text: existingRule?.keyword ?? '');
    final mappedValueController = TextEditingController(text: existingRule?.mappedValue ?? '');
    String? selectedTargetId = existingRule?.targetId;
    final bankController = TextEditingController(text: existingRule?.bankName ?? 'BRI');
    final accController = TextEditingController(text: existingRule?.accountNumber ?? '');

    final productSearchController = TextEditingController(
      text: (existingRule != null && existingRule.type == 'product_alias') ? existingRule.mappedValue : '',
    );
    final productFocusNode = FocusNode();

    final customerSearchController = TextEditingController(
      text: (existingRule != null && (existingRule.type == 'customer_alias' || existingRule.type == 'bank_transfer_profile')) ? existingRule.mappedValue : '',
    );
    final customerFocusNode = FocusNode();

    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF1E293B),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(
                  isEdit ? Icons.edit_note_rounded : Icons.auto_awesome_rounded,
                  color: const Color(0xFF38BDF8),
                ),
                const SizedBox(width: 10),
                Text(
                  isEdit ? 'Edit Pengetahuan AI' : 'Tambah Pengetahuan Baru ke AI',
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 460,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Kategori Ilmu:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: ruleType,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF0F172A),
                          items: const [
                            DropdownMenuItem(value: 'bank_transfer_profile', child: Text('🏛️ Profil Bukti Transfer Bank', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                            DropdownMenuItem(value: 'customer_alias', child: Text('Panggilan / Singkatan Toko', style: TextStyle(color: Colors.white))),
                            DropdownMenuItem(value: 'product_alias', child: Text('Panggilan / Singkatan Barang', style: TextStyle(color: Colors.white))),
                            DropdownMenuItem(value: 'unit', child: Text('Aturan Satuan Kuantiti (Karton/Pack/Roll)', style: TextStyle(color: Colors.white))),
                            DropdownMenuItem(value: 'bonus_rule', child: Text('Aturan Bonus / Promo Otomatis', style: TextStyle(color: Colors.white))),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() {
                                ruleType = val;
                                selectedTargetId = null;
                                mappedValueController.clear();
                                productSearchController.clear();
                                customerSearchController.clear();
                              });
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

            if (_selectedFilter == 'bank_transfer_profile')
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance.collection('customer_transfer_profiles').snapshots(),
                builder: (context, profSnap) {
                  final docs = profSnap.data?.docs ?? [];
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.auto_awesome_rounded, color: Color(0xFFA78BFA), size: 16),
                            const SizedBox(width: 8),
                            Text(
                              'Profil Visual ONNX Kartu Piutang (${docs.length} Customer Terlatih)',
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (docs.isEmpty)
                          const Text(
                            'Belum ada profil visual ONNX. Klik "🧠 Latih ONNX Piutang" di atas saat WA Gateway aktif untuk melatih dari foto Kartu Piutang.',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: docs.map((d) {
                              final data = d.data() as Map<String, dynamic>;
                              final cName = (data['customerName'] ?? d.id).toString();
                              final totalPhotos = data['totalPhotosLearned'] ?? 0;
                              final protoCount = (data['prototypes'] is List) ? (data['prototypes'] as List).length : 0;
                              return Chip(
                                backgroundColor: const Color(0xFF1E293B),
                                side: BorderSide(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                                label: Text(
                                  '$cName • $protoCount gaya ($totalPhotos foto)',
                                  style: const TextStyle(color: Colors.white, fontSize: 11),
                                ),
                                deleteIcon: const Icon(Icons.close_rounded, size: 14, color: Colors.redAccent),
                                onDeleted: () => d.reference.delete(),
                              );
                            }).toList(),
                          ),
                      ],
                    ),
                  );
                },
              ),

                    // Keyword field
                    Text(
                      ruleType == 'bonus_rule'
                          ? 'Syarat Bonus (Format: Toko|Nama Barang|Min Karton):'
                          : ruleType == 'unit'
                              ? 'Istilah Satuan di Chat (e.g. "k", "roll", ": 1"):'
                              : ruleType == 'bank_transfer_profile'
                                  ? 'Nama Pemilik Rekening / Pengirim (di Struk):'
                                  : 'Kata / Singkatan di Chat Pak BC:',
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      controller: keywordController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        hintText: ruleType == 'bonus_rule'
                            ? 'Contoh: LG FF|KORNET AYAM LOYANG 400 G|40'
                            : ruleType == 'bank_transfer_profile'
                                ? 'Contoh: CV ALFA FROZEN MART, AHYAR'
                                : ruleType == 'customer_alias'
                                    ? 'Contoh: MMM, LG FF'
                                    : ruleType == 'product_alias'
                                        ? 'Contoh: Beres merah 24, Rolade polos 1 kg'
                                        : 'Contoh: k, ktn, roll, : 1',
                        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                      ),
                    ),
                    const SizedBox(height: 14),

            if (_selectedFilter == 'bank_transfer_profile')
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance.collection('customer_transfer_profiles').snapshots(),
                builder: (context, profSnap) {
                  final docs = profSnap.data?.docs ?? [];
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.auto_awesome_rounded, color: Color(0xFFA78BFA), size: 16),
                            const SizedBox(width: 8),
                            Text(
                              'Profil Visual ONNX Kartu Piutang (${docs.length} Customer Terlatih)',
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (docs.isEmpty)
                          const Text(
                            'Belum ada profil visual ONNX. Klik "🧠 Latih ONNX Piutang" di atas saat WA Gateway aktif untuk melatih dari foto Kartu Piutang.',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: docs.map((d) {
                              final data = d.data() as Map<String, dynamic>;
                              final cName = (data['customerName'] ?? d.id).toString();
                              final totalPhotos = data['totalPhotosLearned'] ?? 0;
                              final protoCount = (data['prototypes'] is List) ? (data['prototypes'] as List).length : 0;
                              return Chip(
                                backgroundColor: const Color(0xFF1E293B),
                                side: BorderSide(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                                label: Text(
                                  '$cName • $protoCount gaya ($totalPhotos foto)',
                                  style: const TextStyle(color: Colors.white, fontSize: 11),
                                ),
                                deleteIcon: const Icon(Icons.close_rounded, size: 14, color: Colors.redAccent),
                                onDeleted: () => d.reference.delete(),
                              );
                            }).toList(),
                          ),
                      ],
                    ),
                  );
                },
              ),

                    // Mapped Target Selection (Searchable & Typable Autocomplete)
                    if (ruleType == 'product_alias') ...[
                      const Text('Pilih Barang Asli di Master Barang (Bisa Diketik):', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      const SizedBox(height: 6),
                      RawAutocomplete<Product>(
                        textEditingController: productSearchController,
                        focusNode: productFocusNode,
                        optionsBuilder: (TextEditingValue textEditingValue) {
                          if (textEditingValue.text.isEmpty) {
                            return productProvider.products.take(15);
                          }
                          final q = textEditingValue.text.toLowerCase().trim();
                          return productProvider.products.where((p) =>
                              p.name.toLowerCase().contains(q) ||
                              p.kodeInduk.toLowerCase().contains(q) ||
                              p.id.toLowerCase().contains(q));
                        },
                        displayStringForOption: (Product p) => p.name,
                        onSelected: (Product p) {
                          setDialogState(() {
                            selectedTargetId = p.id;
                            mappedValueController.text = p.name;
                            productSearchController.text = p.name;
                          });
                        },
                        fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                          return TextFormField(
                            controller: controller,
                            focusNode: focusNode,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: const Color(0xFF0F172A),
                              hintText: 'Ketik nama atau kode barang asli...',
                              hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                              prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 18),
                              suffixIcon: controller.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, color: Color(0xFF94A3B8), size: 16),
                                      onPressed: () {
                                        controller.clear();
                                        setDialogState(() {
                                          selectedTargetId = null;
                                          mappedValueController.clear();
                                        });
                                      },
                                    )
                                  : IconButton(
                                      icon: const Icon(Icons.arrow_drop_down_rounded, color: Color(0xFF94A3B8)),
                                      onPressed: () {
                                        if (focusNode.hasFocus) {
                                          focusNode.unfocus();
                                        } else {
                                          focusNode.requestFocus();
                                        }
                                      },
                                    ),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                          );
                        },
                        optionsViewBuilder: (context, onSelected, options) {
                          return Align(
                            alignment: Alignment.topLeft,
                            child: Material(
                              elevation: 8,
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(10),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 460, maxHeight: 200),
                                child: ListView.separated(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  itemCount: options.length,
                                  separatorBuilder: (_, __) => const Divider(color: Color(0xFF334155), height: 1),
                                  itemBuilder: (context, index) {
                                    final p = options.elementAt(index);
                                    final isSelected = p.id == selectedTargetId;
                                    return ListTile(
                                      dense: true,
                                      selected: isSelected,
                                      selectedTileColor: const Color(0xFF0284C7).withOpacity(0.2),
                                      title: Text(
                                        p.name,
                                        style: TextStyle(
                                          color: isSelected ? const Color(0xFF38BDF8) : Colors.white,
                                          fontSize: 12.5,
                                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                        ),
                                      ),
                                      subtitle: Text(
                                        'Kode: ${p.kodeInduk.isNotEmpty ? p.kodeInduk : p.id} • Isi: ${p.isiKarton} pcs',
                                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                      ),
                                      onTap: () => onSelected(p),
                                    );
                                  },
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ] else if (ruleType == 'customer_alias' || ruleType == 'bank_transfer_profile') ...[
                      const Text('Pilih Toko Asli di Master Pelanggan (Bisa Diketik):', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      const SizedBox(height: 6),
                      RawAutocomplete<Customer>(
                        textEditingController: customerSearchController,
                        focusNode: customerFocusNode,
                        optionsBuilder: (TextEditingValue textEditingValue) {
                          if (textEditingValue.text.isEmpty) {
                            return customerProvider.customers.take(15);
                          }
                          final q = textEditingValue.text.toLowerCase().trim();
                          return customerProvider.customers.where((c) =>
                              c.customerName.toLowerCase().contains(q) ||
                              c.aliasName.toLowerCase().contains(q) ||
                              c.city.toLowerCase().contains(q) ||
                              c.id.toLowerCase().contains(q));
                        },
                        displayStringForOption: (Customer c) => c.customerName,
                        onSelected: (Customer c) {
                          setDialogState(() {
                            selectedTargetId = c.id;
                            mappedValueController.text = c.customerName;
                            customerSearchController.text = c.customerName;
                          });
                        },
                        fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                          return TextFormField(
                            controller: controller,
                            focusNode: focusNode,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: const Color(0xFF0F172A),
                              hintText: 'Ketik nama toko / panggilan / kota...',
                              hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                              prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 18),
                              suffixIcon: controller.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, color: Color(0xFF94A3B8), size: 16),
                                      onPressed: () {
                                        controller.clear();
                                        setDialogState(() {
                                          selectedTargetId = null;
                                          mappedValueController.clear();
                                        });
                                      },
                                    )
                                  : IconButton(
                                      icon: const Icon(Icons.arrow_drop_down_rounded, color: Color(0xFF94A3B8)),
                                      onPressed: () {
                                        if (focusNode.hasFocus) {
                                          focusNode.unfocus();
                                        } else {
                                          focusNode.requestFocus();
                                        }
                                      },
                                    ),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                          );
                        },
                        optionsViewBuilder: (context, onSelected, options) {
                          return Align(
                            alignment: Alignment.topLeft,
                            child: Material(
                              elevation: 8,
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(10),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 460, maxHeight: 200),
                                child: ListView.separated(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  itemCount: options.length,
                                  separatorBuilder: (_, __) => const Divider(color: Color(0xFF334155), height: 1),
                                  itemBuilder: (context, index) {
                                    final c = options.elementAt(index);
                                    final isSelected = c.id == selectedTargetId;
                                    return ListTile(
                                      dense: true,
                                      selected: isSelected,
                                      selectedTileColor: const Color(0xFF0284C7).withOpacity(0.2),
                                      title: Text(
                                        c.aliasName.isNotEmpty ? '${c.customerName} (${c.aliasName})' : c.customerName,
                                        style: TextStyle(
                                          color: isSelected ? const Color(0xFF38BDF8) : Colors.white,
                                          fontSize: 12.5,
                                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                        ),
                                      ),
                                      subtitle: Text(
                                        'ID: ${c.id} • ${c.city}',
                                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                      ),
                                      onTap: () => onSelected(c),
                                    );
                                  },
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      if (ruleType == 'bank_transfer_profile') ...[
                        const SizedBox(height: 14),

            if (_selectedFilter == 'bank_transfer_profile')
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance.collection('customer_transfer_profiles').snapshots(),
                builder: (context, profSnap) {
                  final docs = profSnap.data?.docs ?? [];
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.auto_awesome_rounded, color: Color(0xFFA78BFA), size: 16),
                            const SizedBox(width: 8),
                            Text(
                              'Profil Visual ONNX Kartu Piutang (${docs.length} Customer Terlatih)',
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (docs.isEmpty)
                          const Text(
                            'Belum ada profil visual ONNX. Klik "🧠 Latih ONNX Piutang" di atas saat WA Gateway aktif untuk melatih dari foto Kartu Piutang.',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: docs.map((d) {
                              final data = d.data() as Map<String, dynamic>;
                              final cName = (data['customerName'] ?? d.id).toString();
                              final totalPhotos = data['totalPhotosLearned'] ?? 0;
                              final protoCount = (data['prototypes'] is List) ? (data['prototypes'] as List).length : 0;
                              return Chip(
                                backgroundColor: const Color(0xFF1E293B),
                                side: BorderSide(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                                label: Text(
                                  '$cName • $protoCount gaya ($totalPhotos foto)',
                                  style: const TextStyle(color: Colors.white, fontSize: 11),
                                ),
                                deleteIcon: const Icon(Icons.close_rounded, size: 14, color: Colors.redAccent),
                                onDeleted: () => d.reference.delete(),
                              );
                            }).toList(),
                          ),
                      ],
                    ),
                  );
                },
              ),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Bank Pengirim:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: bankController,
                                    style: const TextStyle(color: Colors.white, fontSize: 13),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: const Color(0xFF0F172A),
                                      hintText: 'Misal: BRI, BCA, MANDIRI',
                                      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('No. Rekening / Digit Akhir (Opsional):', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: accController,
                                    style: const TextStyle(color: Colors.white, fontSize: 13),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: const Color(0xFF0F172A),
                                      hintText: 'Misal: 113302 atau 3302',
                                      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ] else if (ruleType == 'bonus_rule') ...[
                      const Text('Hadiah Bonus (Format: Barang Bonus|Jumlah|Satuan):', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: mappedValueController,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: const Color(0xFF0F172A),
                          hintText: 'Contoh: KORNET AYAM LOYANG 400 G|1|karton',
                          hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.pinkAccent.withOpacity(0.08),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.pinkAccent.withOpacity(0.2)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.info_outline_rounded, color: Colors.pinkAccent, size: 16),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Bonus otomatis berlaku KELIPATAN (misal beli 40 ktn dapat 1 ktn, 80 ktn dapat 2 ktn, 120 ktn dapat 3 ktn) dengan harga Rp 0.',
                                style: TextStyle(color: Colors.pinkAccent, fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      const Text('Artinya di Sistem (Karton / Pack):', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: mappedValueController,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: const Color(0xFF0F172A),
                          hintText: 'Contoh: Karton, 1 Pack',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text('Batal', style: TextStyle(color: Color(0xFF64748B))),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0284C7),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () async {
                  final keyword = keywordController.text.trim();

                  // Auto-resolve if user typed directly into productSearchController
                  if (ruleType == 'product_alias' && (selectedTargetId == null || mappedValueController.text.isEmpty) && productSearchController.text.isNotEmpty) {
                    final pText = productSearchController.text.trim().toLowerCase();
                    final match = productProvider.products.firstWhere(
                      (p) => p.name.toLowerCase() == pText || p.kodeInduk.toLowerCase() == pText,
                      orElse: () => productProvider.products.firstWhere(
                        (p) => p.name.toLowerCase().contains(pText),
                        orElse: () => Product(id: '', name: productSearchController.text.trim(), price: 0, stock: 0, isiKarton: 1, sizeGrams: 0),
                      ),
                    );
                    if (match.name.isNotEmpty) {
                      selectedTargetId = match.id.isNotEmpty ? match.id : null;
                      mappedValueController.text = match.name;
                    }
                  }

                  // Auto-resolve if user typed directly into customerSearchController
                  if ((ruleType == 'customer_alias' || ruleType == 'bank_transfer_profile') && (selectedTargetId == null || mappedValueController.text.isEmpty) && customerSearchController.text.isNotEmpty) {
                    final cText = customerSearchController.text.trim().toLowerCase();
                    final match = customerProvider.customers.firstWhere(
                      (c) => c.customerName.toLowerCase() == cText || (c.aliasName.isNotEmpty && c.aliasName.toLowerCase() == cText),
                      orElse: () => customerProvider.customers.firstWhere(
                        (c) => c.customerName.toLowerCase().contains(cText) || (c.aliasName.isNotEmpty && c.aliasName.toLowerCase().contains(cText)),
                        orElse: () => Customer(id: '', customerName: customerSearchController.text.trim(), aliasName: '', address: '', city: '', province: '', country: '', phone: '', ktpNumber: ''),
                      ),
                    );
                    if (match.customerName.isNotEmpty) {
                      selectedTargetId = match.id.isNotEmpty ? match.id : null;
                      mappedValueController.text = match.customerName;
                    }
                  }

                  final mappedVal = mappedValueController.text.trim();

                  if (keyword.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Harap masukkan kata kunci chat!'), backgroundColor: Colors.orange),
                    );
                    return;
                  }

                  if (mappedVal.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Harap tentukan target arti sistem!'), backgroundColor: Colors.orange),
                    );
                    return;
                  }

                  // Strict validation against bank terms blacklist
                  if ((ruleType == 'customer_alias' || ruleType == 'bank_transfer_profile') && _isBankBlacklistedTerm(keyword)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('⛔ Kata "$keyword" adalah istilah teknis struk perbankan dan dilarang disimpan sebagai profil toko!'),
                        backgroundColor: Colors.redAccent,
                      ),
                    );
                    return;
                  }

                  final newRule = AiKnowledgeRule(
                    id: existingRule?.id ?? '',
                    type: ruleType,
                    keyword: keyword,
                    mappedValue: mappedVal,
                    targetId: selectedTargetId,
                    bankName: ruleType == 'bank_transfer_profile' ? bankController.text.trim().toUpperCase() : existingRule?.bankName,
                    accountNumber: ruleType == 'bank_transfer_profile' ? accController.text.trim() : existingRule?.accountNumber,
                    status: existingRule?.status ?? 'active',
                    createdAt: existingRule?.createdAt ?? DateTime.now(),
                    updatedBy: 'developer',
                  );

                  await _firebaseService.saveAiKnowledgeRule(newRule);
                  if (context.mounted) {
                    Navigator.pop(dialogCtx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(isEdit ? 'Aturan berhasil diubah!' : 'Ilmu baru berhasil diajarkan ke AI!'),
                        backgroundColor: Colors.teal,
                      ),
                    );
                  }
                },
                child: Text(isEdit ? 'Simpan Perubahan' : 'Ajarkan ke AI', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _deleteRule(AiKnowledgeRule rule) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Hapus Aturan AI', style: TextStyle(color: Colors.white)),
        content: Text('Hapus aturan kata "${rule.keyword}"? AI tidak akan menggunakan aturan ini lagi.', style: const TextStyle(color: Color(0xFF94A3B8))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal', style: TextStyle(color: Color(0xFF64748B)))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () async {
              await _firebaseService.deleteAiKnowledgeRule(rule.id);
              if (mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Aturan dihapus dari ingatan AI.'), backgroundColor: Colors.redAccent),
                );
              }
            },
            child: const Text('Hapus', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<void> _trainOnnxTransferProfiles() async {
    setState(() => _isTrainingOnnx = true);
    try {
      await FirebaseFirestore.instance.collection('wa_gateway_commands').add({
        'command': 'TRAIN_TRANSFER_PROFILES',
        'createdAt': FieldValue.serverTimestamp(),
        'source': 'ai_knowledge_view',
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🧠 Perintah Latih ONNX Piutang dikirim ke WA Gateway! Cek progresnya di tab Profil Bukti Transfer.'),
          backgroundColor: Color(0xFF0284C7),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim perintah latih ONNX: $e'), backgroundColor: Colors.redAccent),
      );
    } finally {
      if (mounted) setState(() => _isTrainingOnnx = false);
    }
  }

  Future<void> _cleanGarbageBankRules() async {
    final snap = await FirebaseFirestore.instance.collection('ai_knowledge_rules').get();
    final trashDocs = snap.docs.where((d) {
      final kw = (d.data()['keyword'] ?? '').toString();
      return _isBankBlacklistedTerm(kw);
    }).toList();

    if (!mounted) return;

    if (trashDocs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kamus bersih! Tidak ada aturan sampah perbankan ditemukan.'), backgroundColor: Colors.teal),
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.cleaning_services_rounded, color: Colors.redAccent, size: 22),
            SizedBox(width: 8),
            Text('Bersihkan Kata Sampah Bank?', style: TextStyle(color: Colors.white, fontSize: 16)),
          ],
        ),
        content: Text(
          'Ditemukan ${trashDocs.length} aturan sampah perbankan (seperti CREDIT BANK, ADMIN FEE, DEBIT ACCOUNT, dll) yang meracuni pencocokan toko.\n\nYakin ingin menghapus ${trashDocs.length} aturan sampah ini?',
          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus Sekarang', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      for (final doc in trashDocs) {
        await doc.reference.delete();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🧹 Berhasil membersihkan ${trashDocs.length} aturan sampah perbankan!'),
            backgroundColor: Colors.teal,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 800;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Padding(
        padding: EdgeInsets.all(isMobile ? 12.0 : 20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Bar
            if (isMobile)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF38BDF8).withOpacity(0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.psychology_rounded, color: Color(0xFF38BDF8), size: 24),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Pusat Pengetahuan & Kamus AI', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
                            SizedBox(height: 2),
                            Text('Kelola kamus istilah & singkatan chat Pak BC', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const WaGatewayView()),
                            );
                          },
                          icon: const Icon(Icons.mark_chat_unread_rounded, size: 14),
                          label: const Text('📱 WA Gateway', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF38BDF8),
                            side: const BorderSide(color: Color(0xFF38BDF8)),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: _isSyncingMemory ? null : _syncCustomerMemory,
                          icon: _isSyncingMemory
                              ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)))
                              : const Icon(Icons.psychology_alt_rounded, size: 14),
                          label: Text(_isSyncingMemory ? 'Menyinkronkan...' : '🧠 Sinkron Memori', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.tealAccent,
                            side: const BorderSide(color: Colors.teal),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: _seedDefaultRules,
                          icon: const Icon(Icons.grass_rounded, size: 14),
                          label: const Text('Kamus Standar', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _showAddEditRuleDialog(),
                          icon: const Icon(Icons.add_rounded, color: Colors.white, size: 14),
                          label: const Text('Tambah Ilmu', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                        ),
                      ],
                    ),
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
                          color: const Color(0xFF38BDF8).withOpacity(0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.psychology_rounded, color: Color(0xFF38BDF8), size: 28),
                      ),
                      const SizedBox(width: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Text('Pusat Pengetahuan & Kamus AI', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                          SizedBox(height: 3),
                          Text('Kelola kamus istilah, singkatan toko, dan aturan slang chat Pak BC (Khusus Developer)', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                        ],
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const WaGatewayView()),
                          );
                        },
                        icon: const Icon(Icons.mark_chat_unread_rounded, size: 16),
                        label: const Text('📱 WA Gateway', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF38BDF8),
                          side: const BorderSide(color: Color(0xFF38BDF8)),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _isSyncingMemory ? null : _syncCustomerMemory,
                        icon: _isSyncingMemory
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)))
                            : const Icon(Icons.psychology_alt_rounded, size: 16),
                        label: Text(_isSyncingMemory ? 'Menyinkronkan...' : '🧠 Sinkronkan Memori', style: const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFA78BFA),
                          side: const BorderSide(color: Color(0xFFA78BFA)),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _isTrainingOnnx ? null : _trainOnnxTransferProfiles,
                        icon: _isTrainingOnnx
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFA78BFA)))
                            : const Icon(Icons.auto_awesome_rounded, size: 16),
                        label: Text(_isTrainingOnnx ? 'Mengirim...' : '🧠 Latih ONNX Piutang', style: const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.tealAccent,
                          side: const BorderSide(color: Colors.teal),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _seedDefaultRules,
                        icon: const Icon(Icons.grass_rounded, size: 16),
                        label: const Text('Muat Kamus Standar', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _cleanGarbageBankRules,
                        icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                        label: const Text('🧹 Bersihkan Sampah Bank', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => _showAddEditRuleDialog(),
                        icon: const Icon(Icons.add_rounded, color: Colors.white),
                        label: const Text('Tambah Ilmu Baru', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            const SizedBox(height: 14),

            if (_selectedFilter == 'bank_transfer_profile')
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance.collection('customer_transfer_profiles').snapshots(),
                builder: (context, profSnap) {
                  final docs = profSnap.data?.docs ?? [];
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.auto_awesome_rounded, color: Color(0xFFA78BFA), size: 16),
                            const SizedBox(width: 8),
                            Text(
                              'Profil Visual ONNX Kartu Piutang (${docs.length} Customer Terlatih)',
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (docs.isEmpty)
                          const Text(
                            'Belum ada profil visual ONNX. Klik "🧠 Latih ONNX Piutang" di atas saat WA Gateway aktif untuk melatih dari foto Kartu Piutang.',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: docs.map((d) {
                              final data = d.data() as Map<String, dynamic>;
                              final cName = (data['customerName'] ?? d.id).toString();
                              final totalPhotos = data['totalPhotosLearned'] ?? 0;
                              final protoCount = (data['prototypes'] is List) ? (data['prototypes'] as List).length : 0;
                              return Chip(
                                backgroundColor: const Color(0xFF1E293B),
                                side: BorderSide(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                                label: Text(
                                  '$cName • $protoCount gaya ($totalPhotos foto)',
                                  style: const TextStyle(color: Colors.white, fontSize: 11),
                                ),
                                deleteIcon: const Icon(Icons.close_rounded, size: 14, color: Colors.redAccent),
                                onDeleted: () => d.reference.delete(),
                              );
                            }).toList(),
                          ),
                      ],
                    ),
                  );
                },
              ),

            // Top Quick Filter & Search Bar
            if (isMobile)
              Column(
                children: [
                  SizedBox(
                    height: 38,
                    child: TextField(
                      controller: _searchController,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Cari kata atau arti...',
                        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 18),
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        contentPadding: const EdgeInsets.symmetric(vertical: 0),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                      ),
                      onChanged: (val) => setState(() {}),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildFilterChip('all', 'Semua'),
                        const SizedBox(width: 8),
                        _buildFilterChip('bank_transfer_profile', 'Profil Bukti Transfer'),
                        const SizedBox(width: 8),
                        _buildFilterChip('customer_alias', 'Singkatan Toko'),
                        const SizedBox(width: 8),
                        _buildFilterChip('product_alias', 'Singkatan Barang'),
                        const SizedBox(width: 8),
                        _buildFilterChip('unit', 'Satuan Kuantiti'),
                        const SizedBox(width: 8),
                        _buildFilterChip('bonus_rule', 'Bonus / Promo'),
                      ],
                    ),
                  ),
                ],
              )
            else
              Row(
                children: [
                  _buildFilterChip('all', 'Semua'),
                  const SizedBox(width: 8),
                  _buildFilterChip('bank_transfer_profile', 'Profil Bukti Transfer'),
                  const SizedBox(width: 8),
                  _buildFilterChip('customer_alias', 'Singkatan Toko'),
                  const SizedBox(width: 8),
                  _buildFilterChip('product_alias', 'Singkatan Barang'),
                  const SizedBox(width: 8),
                  _buildFilterChip('unit', 'Satuan Kuantiti'),
                  const SizedBox(width: 8),
                  _buildFilterChip('bonus_rule', 'Bonus / Promo'),
                  const Spacer(),
                  SizedBox(
                    width: 280,
                    height: 40,
                    child: TextField(
                      controller: _searchController,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Cari kata atau arti...',
                        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 18),
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        contentPadding: const EdgeInsets.symmetric(vertical: 0),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
                      ),
                      onChanged: (val) => setState(() {}),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 14),

            if (_selectedFilter == 'bank_transfer_profile')
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance.collection('customer_transfer_profiles').snapshots(),
                builder: (context, profSnap) {
                  final docs = profSnap.data?.docs ?? [];
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.auto_awesome_rounded, color: Color(0xFFA78BFA), size: 16),
                            const SizedBox(width: 8),
                            Text(
                              'Profil Visual ONNX Kartu Piutang (${docs.length} Customer Terlatih)',
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (docs.isEmpty)
                          const Text(
                            'Belum ada profil visual ONNX. Klik "🧠 Latih ONNX Piutang" di atas saat WA Gateway aktif untuk melatih dari foto Kartu Piutang.',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: docs.map((d) {
                              final data = d.data() as Map<String, dynamic>;
                              final cName = (data['customerName'] ?? d.id).toString();
                              final totalPhotos = data['totalPhotosLearned'] ?? 0;
                              final protoCount = (data['prototypes'] is List) ? (data['prototypes'] as List).length : 0;
                              return Chip(
                                backgroundColor: const Color(0xFF1E293B),
                                side: BorderSide(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                                label: Text(
                                  '$cName • $protoCount gaya ($totalPhotos foto)',
                                  style: const TextStyle(color: Colors.white, fontSize: 11),
                                ),
                                deleteIcon: const Icon(Icons.close_rounded, size: 14, color: Colors.redAccent),
                                onDeleted: () => d.reference.delete(),
                              );
                            }).toList(),
                          ),
                      ],
                    ),
                  );
                },
              ),

            // Main Content: Desktop Row or Mobile TabBar
            Expanded(
              child: StreamBuilder<List<AiKnowledgeRule>>(
                stream: _firebaseService.streamAiKnowledgeRules(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)));
                  }

                  final allRules = snapshot.data ?? [];
                  final query = _searchController.text.trim().toLowerCase();

                  final filteredRules = allRules.where((r) {
                    if (_selectedFilter != 'all' && r.type != _selectedFilter) return false;
                    if (query.isNotEmpty) {
                      return r.keyword.toLowerCase().contains(query) ||
                          r.mappedValue.toLowerCase().contains(query);
                    }
                    return true;
                  }).toList();

                  if (isMobile) {
                    return DefaultTabController(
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
                            child: TabBar(
                              indicator: BoxDecoration(
                                color: const Color(0xFF0284C7),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              labelColor: Colors.white,
                              unselectedLabelColor: const Color(0xFF94A3B8),
                              labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                              tabs: [
                                Tab(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(Icons.auto_stories_rounded, size: 15),
                                      const SizedBox(width: 6),
                                      Text('Kamus Aturan (${filteredRules.length})'),
                                    ],
                                  ),
                                ),
                                const Tab(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.notes_rounded, size: 15),
                                      SizedBox(width: 6),
                                      Text('Catatan Bebas AI'),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: TabBarView(
                              children: [
                                _buildRulesContent(filteredRules, isMobile: true),
                                _buildGeneralInstructionsCard(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Table Column (Flex 7)
                      Expanded(
                        flex: 7,
                        child: _buildRulesContent(filteredRules, isMobile: false),
                      ),
                      const SizedBox(width: 16),

                      // General Rules Panel (Flex 4)
                      Expanded(
                        flex: 4,
                        child: _buildGeneralInstructionsCard(),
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
  }

  Future<void> _syncCustomerMemory() async {
    setState(() => _isSyncingMemory = true);
    try {
      final res = await _firebaseService.syncCustomerProductMemory();
      final customersCount = res['customersCount'] ?? 0;
      final productsCount = res['productsCount'] ?? 0;
      if (mounted) {
        if (res['success'] == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('🧠 Memori pelanggan berhasil disinkronkan ($customersCount toko, $productsCount barang)!'),
              backgroundColor: Colors.teal,
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Gagal sinkronkan memori: ${res['error']}'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal sinkronkan memori: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncingMemory = false);
    }
  }

  Widget _buildRulesContent(List<AiKnowledgeRule> filteredRules, {required bool isMobile}) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: filteredRules.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.auto_stories_outlined, color: const Color(0xFF64748B).withOpacity(0.6), size: 48),
                  const SizedBox(height: 10),
                  const Text('Belum ada aturan kamus yang sesuai.', style: TextStyle(color: Color(0xFF94A3B8))),
                  const SizedBox(height: 6),
                  const Text('Klik tombol "Tambah Ilmu Baru" atau muat kamus standar di atas.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                  const SizedBox(height: 14),

            if (_selectedFilter == 'bank_transfer_profile')
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance.collection('customer_transfer_profiles').snapshots(),
                builder: (context, profSnap) {
                  final docs = profSnap.data?.docs ?? [];
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.auto_awesome_rounded, color: Color(0xFFA78BFA), size: 16),
                            const SizedBox(width: 8),
                            Text(
                              'Profil Visual ONNX Kartu Piutang (${docs.length} Customer Terlatih)',
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (docs.isEmpty)
                          const Text(
                            'Belum ada profil visual ONNX. Klik "🧠 Latih ONNX Piutang" di atas saat WA Gateway aktif untuk melatih dari foto Kartu Piutang.',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: docs.map((d) {
                              final data = d.data() as Map<String, dynamic>;
                              final cName = (data['customerName'] ?? d.id).toString();
                              final totalPhotos = data['totalPhotosLearned'] ?? 0;
                              final protoCount = (data['prototypes'] is List) ? (data['prototypes'] as List).length : 0;
                              return Chip(
                                backgroundColor: const Color(0xFF1E293B),
                                side: BorderSide(color: const Color(0xFFA78BFA).withOpacity(0.4)),
                                label: Text(
                                  '$cName • $protoCount gaya ($totalPhotos foto)',
                                  style: const TextStyle(color: Colors.white, fontSize: 11),
                                ),
                                deleteIcon: const Icon(Icons.close_rounded, size: 14, color: Colors.redAccent),
                                onDeleted: () => d.reference.delete(),
                              );
                            }).toList(),
                          ),
                      ],
                    ),
                  );
                },
              ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: _seedDefaultRules,
                    icon: const Icon(Icons.grass_rounded, color: Colors.white, size: 16),
                    label: const Text('🌱 Muat Kamus Standar Sekarang', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ],
              ),
            )
          : isMobile
              ? ListView.separated(
                  padding: const EdgeInsets.all(10),
                  itemCount: filteredRules.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final rule = filteredRules[idx];
                    return _buildMobileRuleCard(rule);
                  },
                )
              : SingleChildScrollView(
                  child: SizedBox(
                    width: double.infinity,
                    child: DataTable(
                      headingRowColor: MaterialStateProperty.all(const Color(0xFF0F172A)),
                      headingTextStyle: const TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 12),
                      dataRowMinHeight: 48,
                      dataRowMaxHeight: 52,
                      columns: const [
                        DataColumn(label: Text('KATA DI CHAT')),
                        DataColumn(label: Text('KATEGORI')),
                        DataColumn(label: Text('ARTINYA DI SISTEM')),
                        DataColumn(label: Text('TANGGAL')),
                        DataColumn(label: Text('AKSI')),
                      ],
                      rows: filteredRules.map((rule) {
                        return DataRow(
                          cells: [
                            DataCell(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    rule.keyword,
                                    style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                  if (rule.accountNumber != null && rule.accountNumber!.isNotEmpty)
                                    Text(
                                      'Rek: ${rule.accountNumber}${rule.bankName != null ? " (${rule.bankName})" : ""}',
                                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                    ),
                                ],
                              ),
                            ),
                            DataCell(_buildTypeBadge(rule.type)),
                            DataCell(
                              Text(
                                rule.mappedValue,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500, fontSize: 13),
                              ),
                            ),
                            DataCell(
                              Text(
                                DateFormat('dd-MM-yyyy').format(rule.createdAt),
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                              ),
                            ),
                            DataCell(
                              _buildRuleActionMenu(rule),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
    );
  }


  Widget _buildRuleActionMenu(AiKnowledgeRule rule) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded, color: Color(0xFF94A3B8), size: 20),
      tooltip: 'Opsi Aturan',
      color: const Color(0xFF1E293B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF334155)),
      ),
      onSelected: (value) {
        if (value == 'edit') {
          _showAddEditRuleDialog(rule);
        } else if (value == 'delete') {
          _deleteRule(rule);
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem<String>(
          value: 'edit',
          height: 38,
          child: Row(
            children: [
              Icon(Icons.edit_outlined, color: Color(0xFF38BDF8), size: 16),
              SizedBox(width: 8),
              Text('Edit Aturan', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'delete',
          height: 38,
          child: Row(
            children: [
              Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 16),
              SizedBox(width: 8),
              Text('Hapus Aturan', style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMobileRuleCard(AiKnowledgeRule rule) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  rule.keyword,
                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 14),
                ),
              ),
              _buildTypeBadge(rule.type),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.subdirectory_arrow_right_rounded, color: Color(0xFF94A3B8), size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  rule.mappedValue,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                DateFormat('dd-MM-yyyy').format(rule.createdAt),
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
              ),
              _buildRuleActionMenu(rule),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGeneralInstructionsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.notes_rounded, color: Colors.amberAccent, size: 20),
              SizedBox(width: 8),
              Text('Catatan Aturan Bebas AI', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Instruksi bahasa manusia yang dibaca AI setiap kali menganalisa chat:',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _isLoadingInstructions
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)))
                : TextField(
                    controller: _generalInstructionsController,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.5),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFF0F172A),
                      hintText: 'Tulis aturan bebas di sini...',
                      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF334155))),
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: _isSavingInstructions ? null : _saveGeneralInstructions,
              icon: _isSavingInstructions
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.save_rounded, color: Colors.white, size: 18),
              label: const Text('Simpan Aturan Bebas', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String value, String label) {
    final isSelected = _selectedFilter == value;
    return InkWell(
      onTap: () => setState(() => _selectedFilter = value),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF0284C7) : const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF334155)),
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

  Widget _buildTypeBadge(String type) {
    Color bg;
    Color fg;
    String text;

    switch (type) {
      case 'bank_transfer_profile':
        bg = Colors.cyanAccent.withOpacity(0.15);
        fg = Colors.cyanAccent;
        text = 'Bukti Transfer';
        break;
      case 'customer_alias':
        bg = Colors.greenAccent.withOpacity(0.15);
        fg = Colors.greenAccent;
        text = 'Toko';
        break;
      case 'product_alias':
        bg = const Color(0xFF38BDF8).withOpacity(0.15);
        fg = const Color(0xFF38BDF8);
        text = 'Barang';
        break;
      case 'unit':
        bg = Colors.amberAccent.withOpacity(0.15);
        fg = Colors.amberAccent;
        text = 'Satuan';
        break;
      case 'bonus_rule':
        bg = Colors.pinkAccent.withOpacity(0.15);
        fg = Colors.pinkAccent;
        text = 'Bonus / Promo';
        break;
      default:
        bg = Colors.purpleAccent.withOpacity(0.15);
        fg = Colors.purpleAccent;
        text = 'Aturan';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(text, style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.bold)),
    );
  }
}
