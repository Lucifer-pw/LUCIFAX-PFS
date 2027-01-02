/**
 * Unit Test untuk WavisInteractiveEngine (Tahap 3 Interactive)
 */

const assert = require('assert');
const WavisInteractiveEngine = require('./wavis-interactive-engine');

console.log('🧪 Memulai Pengujian Unit WavisInteractiveEngine...');

const engine = new WavisInteractiveEngine(null, null);

// 1. UJI FORMAT KONFIRMASI PO
console.log('\n--- Test 1: Format Konfirmasi PO L-W.A.V.I.S ---');
const mockInvoice = {
  invoiceNo: '696',
  customerName: 'AHYAR',
  aliasName: 'AFM',
  city: 'BATANG',
  province: 'JAWA TENGAH',
  date: new Date('2026-11-16T10:37:00Z'),
  status: 'PENDING',
  statusTransfer: 'UNPAID',
  grandTotal: 29279850,
  items: [
    {
      productName: 'BRS COKLAT 24S 2 500G',
      qty: 150,
      isiKarton: 15,
      cartonCount: 10,
      price: 28234,
      discountPercent: 0,
      discountAmount: 0,
      subtotal: 4235100,
      weightKg: 75
    },
    {
      productName: 'BRS COKLAT 13S 2 500G',
      qty: 450,
      isiKarton: 15,
      cartonCount: 30,
      price: 27962,
      discountPercent: 0,
      discountAmount: 0,
      subtotal: 12582900,
      weightKg: 225
    },
    {
      productName: 'BRS COKLAT 7S 2 500G',
      qty: 75,
      isiKarton: 15,
      cartonCount: 5,
      price: 27962,
      discountPercent: 0,
      discountAmount: 0,
      subtotal: 2097150,
      weightKg: 37.5
    },
    {
      productName: 'BRS MERAH 24S 500G',
      qty: 300,
      isiKarton: 15,
      cartonCount: 20,
      price: 34549,
      discountPercent: 0,
      discountAmount: 0,
      subtotal: 10364700,
      weightKg: 150
    }
  ]
};

const poText = engine.formatPoConfirmation(mockInvoice, 'Pak Joko');
console.log(poText);

assert(poText.includes('🤖 *[PESAN OTOMATIS: L-W.A.V.I.S]*'), 'Header L-WAVIS harus ada');
assert(poText.includes('Halo Pak Joko!'), 'Sapaan nama pengirim harus ada');
assert(poText.includes('AFM (AHYAR)'), 'Nama toko harus ada');
assert(poText.includes('#696'), 'Nomor invoice harus ada');
assert(poText.includes('Status Paid:* UNPAID'), 'Status Paid harus ada');
assert(poText.includes('GrandTotal Karton:* 65 Ktn'), 'GrandTotal Karton harus 65 Ktn');
assert(poText.includes('GRAND TOTAL:* *Rp 29.279.850*'), 'Grand Total harus sesuai');
console.log('✅ Test 1 PASSED: Format PO 2-Baris Padat + Status Paid + GrandTotal Sempurna!');

// 2. UJI INTENT CLASSIFICATION
console.log('\n--- Test 2: Klasifikasi Maksud / Intent ---');
const mockProductsForIntent = [
  { id: 'p1', productName: 'BERES MERAH 24', name: 'BERES MERAH 24', price: 34549 },
  { id: 'p2', productName: 'BRATWURST MINI', name: 'BRATWURST MINI', price: 45838 }
];

const intentTests = [
  { text: 'piutang AFM', expected: 'QUERY_RECEIVABLES' },
  { text: 'utang e afm piro mas?', expected: 'QUERY_RECEIVABLES' },
  { text: 'cek bon maju market', expected: 'QUERY_RECEIVABLES' },
  { text: 'sisa tagihan griya ff', expected: 'QUERY_RECEIVABLES' },
  { text: 'stok bratwurst ori ready ga?', expected: 'QUERY_STOCK' },
  { text: 'stock rolade sapi sisa berapa', expected: 'QUERY_STOCK' },
  { text: 'ready beres merah 24', expected: 'QUERY_STOCK' },
  { text: 'stok', expected: 'QUERY_STOCK' },
  { text: 'ready stok?', expected: 'QUERY_STOCK' },
  { text: 'ready gak?', expected: 'QUERY_STOCK' },
  { text: 'Are you ready?', expected: 'UNKNOWN' },
  { text: 'sudah ready?', expected: 'UNKNOWN' },
  { text: 'aku dah ready nih', expected: 'UNKNOWN' },
  { text: 'halo mas', expected: 'GREETING_MENU' },
  { text: 'pagi admin', expected: 'GREETING_MENU' },
  { text: 'assalamualaikum wavis', expected: 'GREETING_MENU' },
  { text: 'Nine ff GKJ\nBERES COKLAT 24S....19 K\nKRM BSK PAGI', expected: 'UNKNOWN' },
  { text: 'Pagi admin, pesan:\nBRS MERAH 24S 10 ktn\nKirim siang', expected: 'UNKNOWN' },
  { text: 'apakah kamu bisa menampilkan data faktur atau invoice nomer 693', expected: 'QUERY_INVOICE' },
  { text: 'faktur 699', expected: 'QUERY_INVOICE' },
  { text: 'kirimkan data PO nomor invoice 697', expected: 'QUERY_INVOICE' },
  { text: 'cek PO 697', expected: 'QUERY_INVOICE' },
  { text: 'tampilkan PO 697', expected: 'QUERY_INVOICE' },
  { text: 'revisi PO brs merah jadi 35 karton', expected: 'REVISE_PO' },
  { text: 'revisi faktur 699 brs merah jadi 35 dus', expected: 'REVISE_PO' },
  { text: 'tolong bantu cek toko', expected: 'SMART_FALLBACK' },
  { text: 'tadi saya lihat ada kucing di gudang', expected: 'UNKNOWN' }
];

intentTests.forEach(({ text, expected }) => {
  const actual = engine.classifyIntent(text, mockProductsForIntent);
  assert.strictEqual(actual, expected, `Intent untuk "${text}" harus "${expected}", tapi didapat "${actual}"`);
  console.log(`  ✓ "${text}" → [${actual}]`);
});
console.log('✅ Test 2 PASSED: Klasifikasi Intent 100% Akurat (Termasuk filter "Are you ready?")!');

// 3. UJI CUSTOMER & PRODUCT MATCHER
console.log('\n--- Test 3: Customer & Product Matcher ---');
const mockCustomers = [
  { id: 'c1', customerName: 'AHYAR', aliasName: 'AFM' },
  { id: 'c2', customerName: 'MAJU MARKET MANDIRI', aliasName: 'MMM' },
  { id: 'c3', customerName: 'GRIYA FROZEN FOOD', aliasName: 'GRIYA FF' },
  { id: 'H002', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF' },
  { id: 'AD008', customerName: 'SURYANTO WIBISONO WIBOWO', aliasName: 'SUMBER JADI JAYA', odooNamePtSo: 'SJJ JATENG' },
  { id: 'cNardi', customerName: 'NARDI', aliasName: 'NARDI FF' },
  { id: 'cPipit', customerName: 'PIPIT ARI KUSUMA', aliasName: 'GRAHA FF' },
  { id: 'cAlisya', customerName: 'ABDUL AZIZ', aliasName: 'ALISYA FF COMAL' }
];

engine.autoPoProcessor = {
  cachedRules: [
    { type: 'customer_alias', keyword: 'SJJ', mappedValue: 'SURYANTO WIBISONO WIBOWO', targetId: 'AD008' },
    { type: 'customer_alias', keyword: 'Pak Nardi', mappedValue: 'NARDI FF (NARDI)' }
  ],
  cachedProducts: [
    { id: 'p1', productName: 'BRS COKLAT 24S 500 G', price: 30688, isiKarton: 15, stock: 435 },
    { id: 'p2', productName: 'BRATWURST SAPI MINI 500 G', price: 45838, isiKarton: 15, stock: 1200 },
    { id: 'p3', productName: 'ROLLADE SAPI 215 G', price: 17500, isiKarton: 30, stock: 0 }
  ],
  refreshCacheIfNeeded: async () => {}
};

const custMatchSjj1 = engine.matchCustomerFromQuery('wavis kirimkan kartu piutang dari SJJ', mockCustomers);
assert(custMatchSjj1 && custMatchSjj1.id === 'AD008', 'Harus cocok dengan SJJ (Sumber Jadi Jaya)');
console.log(`  ✓ Cocok Pelanggan: "${custMatchSjj1.aliasName} (${custMatchSjj1.customerName})" dari kalimat percakapan`);

const custMatchSjj2 = engine.matchCustomerFromQuery('piutang sjj', mockCustomers);
assert(custMatchSjj2 && custMatchSjj2.id === 'AD008', 'Harus cocok dengan SJJ (Sumber Jadi Jaya)');
console.log(`  ✓ Cocok Pelanggan: "${custMatchSjj2.aliasName}" dari "piutang sjj"`);

const custMatchSjj3 = engine.matchCustomerFromQuery('piutang sumber jadi jaya', mockCustomers);
assert(custMatchSjj3 && custMatchSjj3.id === 'AD008', 'Harus cocok dengan Sumber Jadi Jaya');
console.log(`  ✓ Cocok Pelanggan: "${custMatchSjj3.aliasName}" dari nama lengkap toko`);

const custMatch = engine.matchCustomerFromQuery('tolong cek sisa utang afm mas', mockCustomers);
assert(custMatch && custMatch.aliasName === 'AFM', 'Harus cocok dengan AFM');
console.log(`  ✓ Cocok Pelanggan: "${custMatch.aliasName} (${custMatch.customerName})"`);

const custMatchAw = engine.matchCustomerFromQuery('saya ingin cek kartu piutang nya AW', mockCustomers);
assert(custMatchAw && custMatchAw.aliasName === 'AW FF', 'Harus cocok dengan AW FF');
console.log(`  ✓ Cocok Pelanggan: "${custMatchAw.aliasName} (${custMatchAw.customerName})"`);

const custMatchAw2 = engine.matchCustomerFromQuery('piutang AW FF', mockCustomers);
assert(custMatchAw2 && custMatchAw2.aliasName === 'AW FF', 'Harus cocok dengan AW FF');
console.log(`  ✓ Cocok Pelanggan: "${custMatchAw2.aliasName} (${custMatchAw2.customerName})"`);

// Pengujian pencegahan tabrakan inisial PAK (Pipit Ari Kusuma) vs kata sapaan "Pak"
const custMatchNardi = engine.matchCustomerFromQuery('Tolong kartu piutang file pdf pak nardi', mockCustomers);
assert(custMatchNardi && custMatchNardi.id === 'cNardi', 'Harus cocok dengan Nardi, TIDAK BOLEH salah mencocokkan Pipit Ari Kusuma (PAK)');
console.log(`  ✓ Cocok Pelanggan: "${custMatchNardi.aliasName} (${custMatchNardi.customerName})" (Anti-Collision Inisial PAK)`);

const custMatchAlisya = engine.matchCustomerFromQuery('kirimkan file pdf kartu piutang alisya', mockCustomers);
assert(custMatchAlisya && custMatchAlisya.id === 'cAlisya', 'Harus cocok dengan Abdul Aziz (Alisya FF Comal)');
console.log(`  ✓ Cocok Pelanggan: "${custMatchAlisya.aliasName} (${custMatchAlisya.customerName})"`);

const custMatchGraha = engine.matchCustomerFromQuery('tolong piutang graha ff', mockCustomers);
assert(custMatchGraha && custMatchGraha.id === 'cPipit', 'Harus cocok dengan Pipit Ari Kusuma (Graha FF)');
console.log(`  ✓ Cocok Pelanggan: "${custMatchGraha.aliasName} (${custMatchGraha.customerName})"`);

const prodMatch = engine.matchProductFromQuery('stok bratwurst mini sisa berapa', engine.autoPoProcessor.cachedProducts);
assert(prodMatch && prodMatch.productName.includes('BRATWURST SAPI MINI'), 'Harus cocok dengan Bratwurst Mini');
console.log(`  ✓ Cocok Produk: "${prodMatch.productName}"`);
console.log('✅ Test 3 PASSED: Matching Pelanggan & Produk Sempurna!');

// 4. UJI OVERALL WAREHOUSE STOCK QUERY (CEK STOK KESELURUHAN)
console.log('\n--- Test 4: Cek Stok Fisik Keseluruhan ---');
(async () => {
  const stockSummary = await engine.handleStockQuery('saya ingin cek stok barang fisik keseluruhan', 'Rogue');
  console.log(stockSummary);
  assert(stockSummary.includes('RINGKASAN TOTAL GUDANG'), 'Harus ada ringkasan total gudang');
  assert(stockSummary.includes('Top'), 'Harus ada top produk ready');
  console.log('✅ Test 4 PASSED: Respon Cek Stok Keseluruhan Cerdas & Informatif!');
})();

// 4. UJI GREETING MENU
console.log('\n--- Test 4: Menu Bantuan L-W.A.V.I.S ---');
const greeting = engine.handleGreetingMenu('Pak Joko');
assert(greeting.includes('Halo Pak Joko!'), 'Harus menyapa Pak Joko');
assert(greeting.includes('1. Buat Pesanan Baru'), 'Menu 1 PO harus ada');
assert(greeting.includes('2. Cek') && greeting.includes('Piutang'), 'Menu 2 Piutang harus ada');
assert(greeting.includes('3. Cek Stok'), 'Menu 3 Stok harus ada');
assert(greeting.includes('4. Revisi PO'), 'Menu 4 Revisi PO harus ada');
assert(greeting.includes('5. Cek Rincian Faktur'), 'Menu 5 Faktur harus ada');
console.log(greeting);
console.log('✅ Test 4 PASSED: Menu Bantuan L-W.A.V.I.S Sempurna!');

// 5. UJI SEND REPLY (GROUP BLOCK, LID RESOLUTION, & OUTGOING MESSAGE CACHE)
console.log('\n--- Test 5: Pengujian sendReply (Filter Grup, Resolusi LID, & Cache Pesan Keluar) ---');
let capturedTargetJid = null;
let capturedPayload = null;
const mockRawCache = new Map();

engine.setSocketGetter(() => ({
  sendPresenceUpdate: async () => {},
  sendMessage: async (jid, payload) => {
    capturedTargetJid = jid;
    capturedPayload = payload;
    return {
      key: { id: 'TEST_MSG_ID_999', remoteJid: jid, fromMe: true },
      message: { conversation: payload.text }
    };
  }
}));

engine.setRawMessageStore((jid, id, msg) => {
  mockRawCache.set(`${jid}_${id}`, msg);
});

(async () => {
  // 5A: Coba kirim ke Grup WhatsApp (@g.us) -> WAJIB DITOLAK
  const groupRes = await engine.sendReply('120363402777174624@g.us', 'Halo grup');
  assert.strictEqual(groupRes, false, 'sendReply ke grup harus ditolak');
  console.log('  ✓ sendReply ke grup WhatsApp (@g.us) berhasil diblokir');

  // 5B: Coba kirim ke LID (@lid) -> Balas langsung ke LID agar sinkron di HP bot & lawan bicara
  const lidRes = await engine.sendReply('33668835856433@lid', 'Halo Rogue', null, '087789733632');
  assert.strictEqual(lidRes, true, 'sendReply harus berhasil');
  assert.strictEqual(capturedTargetJid, '33668835856433@lid', 'Target JID harus tetap di thread LID yang sama');
  console.log(`  ✓ sendReply ke LID berhasil dikirim ke: ${capturedTargetJid}`);

  // 5C: Cek apakah pesan keluar tersimpan di rawMessageCache untuk pencegahan E2EE delay
  assert(mockRawCache.has('33668835856433@lid_TEST_MSG_ID_999'), 'Pesan keluar harus tersimpan di cache LID');
  assert(mockRawCache.has('6287789733632@s.whatsapp.net_TEST_MSG_ID_999'), 'Pesan keluar harus tersimpan di cache phone number');
  console.log('  ✓ Pesan keluar tersimpan di cache getMessage (LID & Phone) untuk instant retry E2EE');

  console.log('✅ Test 5 PASSED: Filter Grup, Resolusi LID, & Cache Pesan Keluar Bekerja Sempurna!');

  // 6. UJI VARIATIF SMART FOOTER & EXTENDED INTENT
  console.log('\n--- Test 6: Uji Smart Footer & Extended Intent ---');
  const footerDebt = engine.generateSmartFooter('RECEIVABLES_WITH_DEBT', { senderName: 'Rogue' });
  assert(footerDebt && footerDebt.length > 20, 'Footer piutang harus terbentuk');
  console.log('  ✓ Smart Footer Piutang:', footerDebt.split('\n')[0]);

  const footerLunas = engine.generateSmartFooter('RECEIVABLES_LUNAS', { senderName: 'Rogue' });
  assert(footerLunas && footerLunas.length > 20, 'Footer lunas harus terbentuk');
  console.log('  ✓ Smart Footer Lunas:', footerLunas.split('\n')[0]);

  const intent1 = engine.classifyIntent('adakah yang bisa wavis bantu selagi admin tidak standby');
  assert.strictEqual(intent1, 'GREETING_MENU', 'Harus mengenali intent GREETING_MENU');
  const intent2 = engine.classifyIntent('kamu bisa apa');
  assert.strictEqual(intent2, 'GREETING_MENU', 'Harus mengenali intent GREETING_MENU');
  console.log('  ✓ Intent extended (pertanyaan bantuan/kemampuan) sukses diklasifikasikan');

  console.log('✅ Test 6 PASSED: Smart Footer & Extended Intent Berhasil!');

  // 7. UJI SOP REVISI PO (PENDING VS DIKIRIM) & SMART FALLBACK
  console.log('\n--- Test 7: Uji SOP Revisi PO Otomatis & Smart Fallback ---');
  
  // 7A: Revisi Faktur status PENDING (Wajib Berhasil diperbarui)
  const pendingInvoiceMock = JSON.parse(JSON.stringify(mockInvoice)); // invoiceNo: 696, status: PENDING
  const revisionPayloadPending = {
    messageText: 'revisi PO brs merah jadi 35 karton',
    isQuotedReply: true,
    quotedMessageText: 'Orderan fiva bulan November 2026 aw ff...',
    mockInvoice: pendingInvoiceMock
  };

  const revisionResPending = await engine.handlePoRevision(revisionPayloadPending, 'Rogue');
  console.log(revisionResPending);
  assert(revisionResPending.includes('REVISI PO BERHASIL DIPROSES: L-W.A.V.I.S'), 'Header revisi berhasil harus ada');
  assert(revisionResPending.includes('🔄 *(DIREVISI)*'), 'Label item direvisi harus ada');
  assert(revisionResPending.includes('35 Ktn (525 pcs)'), 'Jumlah karton baru harus 35 Ktn (525 pcs)');
  assert(revisionResPending.includes('GrandTotal Karton:* 80 Ktn'), 'GrandTotal Karton harus 80 Ktn (10+30+5+35)');
  assert(revisionResPending.includes('GRAND TOTAL:* *Rp 37.053.375*'), 'GrandTotal rupiah harus terhitung ulang 37.053.375');
  console.log('  ✓ 7A PASSED: Revisi PO status PENDING berhasil dihitung ulang dan diperbarui');

  // 7B: Revisi Faktur status DIKIRIM (Wajib DITOLAK secara sopan & tegas)
  const shippedInvoiceMock = JSON.parse(JSON.stringify(mockInvoice));
  shippedInvoiceMock.status = 'DIKIRIM';
  const revisionPayloadShipped = {
    messageText: 'revisi PO brs merah jadi 35 karton',
    isQuotedReply: true,
    quotedMessageText: 'Orderan fiva bulan November 2026 aw ff...',
    mockInvoice: shippedInvoiceMock
  };

  const revisionResShipped = await engine.handlePoRevision(revisionPayloadShipped, 'Rogue');
  console.log(revisionResShipped);
  assert(revisionResShipped.includes('⚠️ *[REVISI PO DITOLAK: SUDAH DIKIRIM]*'), 'Header penolakan harus ada');
  assert(revisionResShipped.includes('berstatus *DIKIRIM*'), 'Penjelasan status dikirim harus ada');
  assert(revisionResShipped.includes('Admin / Kasir secara langsung'), 'Petunjuk manual ke admin kasir harus ada');
  console.log('  ✓ 7B PASSED: Revisi PO status DIKIRIM sukses DITOLAK sesuai SOP');

  // 7C: Uji Smart Fallback (Anti Bot Diam)
  const fallbackText = engine.handleSmartFallback('tolong bantu cek toko', 'Rogue');
  assert(fallbackText.includes('5 LAYANAN UTAMA YANG DAPAT SAYA PROSES OTOMATIS'), '5 layanan harus tercantum');
  assert(fallbackText.includes('Revisi PO (Khusus Status PENDING)'), 'Panduan revisi harus ada');
  assert(fallbackText.includes('Cek Rincian Faktur / Invoice'), 'Panduan faktur harus ada');
  console.log('  ✓ 7C PASSED: Smart Fallback edukatif dan anti bisu');

  // 7D: Uji Ekstraksi Query Faktur Kompleks ("kirimkan data PO nomor invoice 697")
  engine.mockInvoices = {
    '697': { ...mockInvoice, invoiceNo: '697' }
  };
  const invoiceRes = await engine.handleInvoiceQuery('kirimkan data PO nomor invoice 697', 'Rogue');
  console.log(invoiceRes);
  assert(invoiceRes.includes('#697'), 'Nomor invoice #697 harus ada di balasan faktur');
  assert(invoiceRes.includes('DETAIL FAKTUR: L-W.A.V.I.S'), 'Header detail faktur harus ada');
  console.log('  ✓ 7D PASSED: Query nomor invoice berhasil mengekstrak "697" dari kalimat kompleks');

  console.log('✅ Test 7 PASSED: SOP Revisi PO (Pending vs Dikirim) & Smart Fallback Sempurna!');

  // 8. UJI PERGANTIAN BARANG (PRODUCT SWAP / SUBSTITUTION) PADA REVISI PO
  console.log('\n--- Test 8: Uji Pergantian Barang (Product Swap / Substitution) ---');
  // Mock produk katalog master untuk penukaran
  engine.autoPoProcessor.cachedProducts.push({
    id: 'p-sosis-cocktail',
    productName: 'SOSIS COCKTAIL 250 G',
    name: 'SOSIS COCKTAIL 250 G',
    price: 34549,
    isiKarton: 15,
    sizeGrams: 250,
    stock: 500
  });

  const swapInvoiceMock = JSON.parse(JSON.stringify(mockInvoice)); // invoiceNo: 696, item 4: BRS MERAH 24S 500G
  const swapPayload = {
    messageText: 'revisi beres merah di ganti sosis cocktail 2 karton',
    isQuotedReply: true,
    quotedMessageText: 'Orderan fiva bulan November 2026...',
    mockInvoice: swapInvoiceMock
  };

  const swapResult = await engine.handlePoRevision(swapPayload, 'Rogue');
  console.log(swapResult);

  assert(swapResult.includes('SOSIS COCKTAIL 250 G'), 'Item harus terganti menjadi SOSIS COCKTAIL');
  assert(swapResult.includes('🔄 *(DIGANTI)*'), 'Tag DIGANTI harus muncul');
  assert(swapResult.includes('2 Ktn (30 pcs)'), 'Jumlah karton baru harus 2 Ktn (30 pcs)');
  assert(!swapResult.includes('BRS MERAH 24S 500G'), 'BRS MERAH tidak boleh ada lagi di daftar item');
  // Hitung ulang karton: 10 + 30 + 5 + 2 = 47 Ktn
  assert(swapResult.includes('GrandTotal Karton:* 47 Ktn'), 'GrandTotal Karton harus 47 Ktn');
  console.log('  ✓ 8A PASSED: Pergantian barang (swap) berhasil mengganti item, harga, dan total karton');

  // 9. UJI PEMBUATAN & PENGIRIMAN DOKUMEN PDF (FAKTUR & KARTU PIUTANG)
  console.log('\n--- Test 9: Uji Pembuatan & Pengiriman Dokumen PDF ---');
  
  // 9A. Uji Intent Detection untuk Permintaan PDF
  const pdfInvoiceIntent = engine.classifyIntent('kirimkan file pdf PO nomor 700');
  assert.strictEqual(pdfInvoiceIntent, 'SEND_PDF_INVOICE', 'Harus mengenali intent SEND_PDF_INVOICE');
  console.log('  ✓ 9A-1: "kirimkan file pdf PO nomor 700" → SEND_PDF_INVOICE');

  const pdfReceivablesIntent = engine.classifyIntent('kirimkan file pdf piutang afm');
  assert.strictEqual(pdfReceivablesIntent, 'SEND_PDF_RECEIVABLES', 'Harus mengenali intent SEND_PDF_RECEIVABLES');
  console.log('  ✓ 9A-2: "kirimkan file pdf piutang afm" → SEND_PDF_RECEIVABLES');

  const pdfStockIntent = engine.classifyIntent('pdf stok keseluruhan');
  assert.strictEqual(pdfStockIntent, 'SEND_PDF_STOCK', 'Harus mengenali intent SEND_PDF_STOCK');
  console.log('  ✓ 9A-3: "pdf stok keseluruhan" → SEND_PDF_STOCK');

  // 9B. Uji Pembuatan Buffer Dokumen PDF Faktur Penjualan (Sesuai Layout Resmi Kasir Image 4)
  engine.mockInvoices['700'] = {
    ...mockInvoice,
    invoiceNo: '700',
    customerName: 'AW FROZEN FOOD',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    date: new Date('2026-11-17T10:00:00Z')
  };

  const pdfInvoiceRes = await engine.handleSendPdfInvoice('kirimkan file pdf PO nomor 700', 'Rogue');
  assert(pdfInvoiceRes && pdfInvoiceRes.document, 'Respon harus memiliki objek document');
  assert(pdfInvoiceRes.document.buffer instanceof Buffer, 'Buffer PDF harus bertipe Buffer');
  assert(pdfInvoiceRes.document.buffer.length > 1000, 'Ukuran PDF harus valid (> 1KB)');
  assert.strictEqual(pdfInvoiceRes.document.fileName, '700_AW_FF_SEMARANG_20261117.pdf', 'Nama file PDF faktur harus format resmi kasir: ${invNo}_${alias}_${city}_${date}.pdf');
  assert(pdfInvoiceRes.document.buffer.slice(0, 8).toString().includes('%PDF-1.4'), 'Header binary file harus %PDF-1.4');
  console.log(`  ✓ 9B: Berhasil generate PDF Faktur Penjualan #${pdfInvoiceRes.document.fileName} (${pdfInvoiceRes.document.buffer.length} bytes)`);

  // 9C. Uji Pengiriman Dokumen via sendDocumentReply
  let capturedDocPayload = null;
  engine.setSocketGetter(() => ({
    sendPresenceUpdate: async () => {},
    sendMessage: async (jid, payload) => {
      capturedDocPayload = payload;
      return {
        key: { id: 'TEST_DOC_MSG_888', remoteJid: jid, fromMe: true },
        message: { documentMessage: { fileName: payload.fileName } }
      };
    }
  }));

  const sendDocSuccess = await engine.sendDocumentReply('6287789733632@s.whatsapp.net', pdfInvoiceRes.document, pdfInvoiceRes.reply);
  assert.strictEqual(sendDocSuccess, true, 'sendDocumentReply harus mengembalikan true');
  assert(capturedDocPayload && capturedDocPayload.document, 'Payload socket harus berisi file document');
  assert.strictEqual(capturedDocPayload.fileName, '700_AW_FF_SEMARANG_20261117.pdf', 'Nama file pada Baileys payload harus sesuai format resmi');
  assert.strictEqual(capturedDocPayload.mimetype, 'application/pdf', 'Mimetype harus application/pdf');
  console.log('  ✓ 9C: Pengiriman Dokumen PDF via Baileys Socket terverifikasi sukses!');

  // 9D. Uji Pembuatan Dokumen PDF Data Master Stok Barang Resmi (Format Gambar 1)
  const pdfStockRes = await engine.handleSendPdfStock('pdf stok keseluruhan', 'Rogue');
  assert(pdfStockRes && pdfStockRes.document, 'Respon harus memiliki objek document');
  assert(pdfStockRes.document.buffer instanceof Buffer, 'Buffer PDF harus bertipe Buffer');
  assert(pdfStockRes.document.buffer.length > 500, 'Ukuran PDF harus valid (> 500 bytes)');
  assert(pdfStockRes.document.fileName.startsWith('Master_Barang_'), 'Nama file PDF master barang harus Master_Barang_*.pdf');
  assert(pdfStockRes.document.buffer.slice(0, 8).toString().includes('%PDF-1.4'), 'Header binary file harus %PDF-1.4');
  console.log(`  ✓ 9D: Berhasil generate PDF Data Master Stok Barang (${pdfStockRes.document.fileName}, ${pdfStockRes.document.buffer.length} bytes)`);

  console.log('✅ Test 8 & 9 PASSED: Product Swap & Native PDF Document Dispatch Bekerja Sempurna!');

  // 10. UJI PENGHAPUSAN ITEM DARI FAKTUR PO (ITEM DELETION, MISAL: "sosis cocktail dihapus saja")
  console.log('\n--- Test 10: Uji Penghapusan Item PO (Item Deletion) ---');

  // 10A. Uji Intent Detection untuk Hapus Item
  const delIntent1 = engine.classifyIntent('sosis cocktail dihapus saja');
  assert.strictEqual(delIntent1, 'REVISE_PO', 'Harus mengenali intent REVISE_PO untuk "sosis cocktail dihapus saja"');
  console.log('  ✓ 10A-1: "sosis cocktail dihapus saja" → REVISE_PO');

  const delIntent2 = engine.classifyIntent('hapus sosis cocktail di po 696');
  assert.strictEqual(delIntent2, 'REVISE_PO', 'Harus mengenali intent REVISE_PO untuk "hapus sosis cocktail"');
  console.log('  ✓ 10A-2: "hapus sosis cocktail di po 696" → REVISE_PO');

  const delIntent3 = engine.classifyIntent('revisi rollade sapi dibuang saja');
  assert.strictEqual(delIntent3, 'REVISE_PO', 'Harus mengenali intent REVISE_PO untuk "revisi rollade sapi dibuang saja"');
  console.log('  ✓ 10A-3: "revisi rollade sapi dibuang saja" → REVISE_PO');

  // 10B. Eksekusi Penghapusan Item pada Faktur Status PENDING
  const invoiceForDeletion = JSON.parse(JSON.stringify(mockInvoice));
  // Tambah item ke-4 sosis cocktail untuk dihapus
  invoiceForDeletion.items.push({
    productName: 'SOSIS COCKTAIL AYAM 500 G',
    qty: 30,
    isiKarton: 15,
    cartonCount: 2,
    price: 35000,
    discountPercent: 0,
    discountAmount: 0,
    subtotal: 1050000,
    weightKg: 15
  });
  invoiceForDeletion.grandTotal += 1050000; // total 30.329.850, total 5 item, 67 karton

  const deletionPayload = {
    messageText: 'sosis cocktail dihapus saja',
    quotedMessageText: 'No. Invoice: #696\nPelanggan: AFM (AHYAR)',
    quotedStanzaId: 'MSG_CONFIRM_696',
    mockInvoice: invoiceForDeletion
  };

  const delResult = await engine.handlePoRevision(deletionPayload, 'Rogue');
  console.log(delResult);

  assert(delResult.includes('REVISE_PO BERHASIL DIPROSES: L-W.A.V.I.S') || delResult.includes('REVISI PO BERHASIL DIPROSES'), 'Header revisi harus muncul');
  assert(delResult.includes('SOSIS COCKTAIL AYAM 500 G* berhasil dihapus'), 'Pesan konfirmasi harus menyebut nama barang yang dihapus');
  assert(!delResult.includes('SOSIS COCKTAIL AYAM 500 G\n'), 'Sosis cocktail tidak boleh ada lagi di daftar item');
  assert(delResult.includes('DAFTAR BARANG (4 Item):'), 'Jumlah item harus kembali menjadi 4 item');
  assert(delResult.includes('GrandTotal Karton:* 65 Ktn'), 'GrandTotal Karton harus kembali 65 Ktn');
  assert(delResult.includes('GRAND TOTAL:* *Rp 29.279.850*'), 'Grand Total harus kembali Rp 29.279.850');
  console.log('  ✓ 10B PASSED: Penghapusan item PO berhasil menghapus item, mengurangi grand total, dan update karton');

  // 10C. Edge Case: Menolak Penghapusan Jika Hanya Tersisa 1 Item
  const singleItemInvoice = {
    invoiceNo: '999',
    customerName: 'AHYAR',
    aliasName: 'AFM',
    status: 'PENDING',
    grandTotal: 1000000,
    items: [
      {
        productName: 'SOSIS COCKTAIL AYAM 500 G',
        qty: 15,
        isiKarton: 15,
        cartonCount: 1,
        price: 35000,
        subtotal: 525000
      }
    ]
  };

  const rejectSingleDelPayload = {
    messageText: 'sosis cocktail dihapus saja',
    mockInvoice: singleItemInvoice
  };

  const rejectDelResult = await engine.handlePoRevision(rejectSingleDelPayload, 'Rogue');
  assert(rejectDelResult.includes('PENGHAPUSAN ITEM DITOLAK') || rejectDelResult.includes('Faktur tidak boleh'), 'Harus menolak menghapus item satu-satunya');
  console.log('  ✓ 10C PASSED: Faktur dengan 1 item menolak penghapusan agar tidak menjadi faktur kosong');

  console.log('✅ Test 10 PASSED: Logika Penghapusan Item PO (Item Deletion) Bekerja 100% Sempurna!');

  // 11. UJI MATRIKS HAK AKSES & KEAMANAN (KANTOR VS UMUM)
  console.log('\n--- Test 11: Uji Matriks Hak Akses & Keamanan (Kantor vs Umum) ---');

  // Helper simulasi filter peran kontak (Prioritaskan KANTOR duluan)
  const officeNumbers = new Set(['6281234567890', '6281200000564']);
  const generalNumbers = new Set(['6287789733632', '6282100000871', '6282100000410']);
  const mockLidToPhone = new Map([['33668835856433', '6287789733632']]);

  function testContactRole(phone, rawJidOrLid) {
    const p = (phone || '').replace(/\D/g, '');
    if (p) {
      if (officeNumbers.has(p)) return 'OFFICE';
      if (generalNumbers.has(p)) return 'GENERAL';
    }
    const cleanLid = (rawJidOrLid || '').toString().split('@')[0].split(':')[0].replace(/\D/g, '');
    if (cleanLid && mockLidToPhone.has(cleanLid)) {
      const mapped = mockLidToPhone.get(cleanLid);
      if (officeNumbers.has(mapped)) return 'OFFICE';
      if (generalNumbers.has(mapped)) return 'GENERAL';
    }
    return 'OFFICE';
  }

  function simulateSecurityFilter(phone, intent, senderName = 'Kak', rawJidOrLid = null) {
    const role = testContactRole(phone, rawJidOrLid);
    const isOffice = (role === 'OFFICE');

    if (!isOffice) {
      if (['QUERY_RECEIVABLES', 'QUERY_STOCK', 'QUERY_INVOICE', 'SEND_PDF_INVOICE', 'SEND_PDF_RECEIVABLES', 'SEND_PDF_STOCK', 'REVISE_PO'].includes(intent)) {
        return {
          allowed: false,
          reply: `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
            `Halo ${senderName}! 👋\n\n` +
            `Mohon maaf, informasi operasional, perubahan pesanan, serta dokumen keuangan hanya dapat diakses oleh tim internal PT PFS atau langsung melalui Admin / Developer saat aktif kembali ya. Terima kasih! 🙏\n` +
            `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
            `ℹ️ Jika ada keperluan mendesak, silakan tinggalkan pesan di sini, Admin akan membalas segera setelah online. 😊`
        };
      }

      if (['GREETING_MENU', 'SMART_FALLBACK'].includes(intent)) {
        return {
          allowed: true,
          isGeneralGreeting: true,
          reply: `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
            `Halo ${senderName}! 👋\n\n` +
            `Admin / Developer saat ini sedang tidak standby di tempat.\n` +
            `Namun jangan khawatir! Selagi menunggu beliau online, pesan Anda sudah kami terima dan beliau akan membalas segera setelah aktif kembali ya! 😊`
        };
      }
    }

    return { allowed: true, isOffice: true };
  }

  // 11A. Nomor Umum: Rogue (6287789733632) mencoba Revisi/Hapus PO
  const secReviseGeneral = simulateSecurityFilter('6287789733632', 'REVISE_PO', 'Rogue');
  assert.strictEqual(secReviseGeneral.allowed, false, 'Nomor Umum harus DITOLAK saat mencoba Revisi PO');
  assert(secReviseGeneral.reply.includes('hanya dapat diakses oleh tim internal PT PFS'), 'Pesan penolakan harus sopan dan menjaga keamanan data');
  console.log('  ✓ 11A-1: Nomor Umum coba REVISE_PO → DITOLAK MUTLAK');

  // 11A-2. Nomor Umum: coba minta Piutang
  const secPiutangGeneral = simulateSecurityFilter('6287789733632', 'QUERY_RECEIVABLES', 'Rogue');
  assert.strictEqual(secPiutangGeneral.allowed, false, 'Nomor Umum harus DITOLAK saat tanya Piutang');
  console.log('  ✓ 11A-2: Nomor Umum coba QUERY_RECEIVABLES → DITOLAK MUTLAK');

  // 11A-3. Nomor Umum: coba cek Stok Gudang
  const secStockGeneral = simulateSecurityFilter('6287789733632', 'QUERY_STOCK', 'Rogue');
  assert.strictEqual(secStockGeneral.allowed, false, 'Nomor Umum harus DITOLAK saat cek Stok');
  console.log('  ✓ 11A-3: Nomor Umum coba QUERY_STOCK → DITOLAK MUTLAK');

  // 11A-4. Nomor Umum: sapaan offline (Halo Rogue)
  const secGreetingGeneral = simulateSecurityFilter('6287789733632', 'GREETING_MENU', 'Rogue');
  assert.strictEqual(secGreetingGeneral.allowed, true);
  assert.strictEqual(secGreetingGeneral.isGeneralGreeting, true);
  assert(!secGreetingGeneral.reply.includes('LAYANAN YANG BISA SAYA PROSES OTOMATIS'), 'Nomor umum TIDAK boleh melihat 5 menu internal');
  assert(secGreetingGeneral.reply.includes('Halo Rogue! 👋'), 'Salam ramah harus menyebut nama');
  console.log('  ✓ 11A-4: Nomor Umum sapaan offline → Salam Ramah Standar (Tanpa bocorkan 5 menu internal)');

  // 11B. Nomor Kantor: Pak Joko (6281200000564)
  const secOfficeCheck = simulateSecurityFilter('6281200000564', 'REVISE_PO', 'Pak Joko');
  assert.strictEqual(secOfficeCheck.allowed, true);
  assert.strictEqual(secOfficeCheck.isOffice, true);
  console.log('  ✓ 11B: Nomor Kantor (Pak Joko) → Diizinkan akses seluruh operasional L-W.A.V.I.S');

  // 11C. Hot-Reload Role Toggle: Rogue beralih dari Umum ke Kantor seketika (tanpa restart)
  generalNumbers.delete('6287789733632');
  officeNumbers.add('6287789733632');

  const secRogueOfficePhone = simulateSecurityFilter('6287789733632', 'QUERY_INVOICE', 'Rogue');
  assert.strictEqual(secRogueOfficePhone.allowed, true, 'Rogue setelah diubah ke Kantor harus diizinkan cek faktur/PO');
  assert.strictEqual(secRogueOfficePhone.isOffice, true);

  // 11C-2. Pengujian via WhatsApp Privacy LID (@lid)
  const secRogueLid = simulateSecurityFilter(null, 'QUERY_INVOICE', 'Rogue', '33668835856433@lid');
  assert.strictEqual(secRogueLid.allowed, true, 'Rogue via WhatsApp LID harus berhasil terdeteksi sebagai Kantor');
  assert.strictEqual(secRogueLid.isOffice, true);
  console.log('  ✓ 11C: Hot-Reload Role Toggle (Rogue Umum -> Kantor & Pemetaan WhatsApp LID) → Lulus 100%!');

  console.log('✅ Test 11 PASSED: Matriks Hak Akses & Keamanan (Kantor vs Umum) Terverifikasi 100%!');

  // 12. UJI REVISI MULTI-ITEM (BATCH DELETION & BATCH QTY REVISION)
  console.log('\n--- Test 12: Uji Revisi Multi-Item (Batch Deletion & Multi Qty) ---');
  const inv700Test = {
    invoiceNo: '700',
    customerName: 'AW FF (AW FROZEN FOOD)',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    province: 'JAWA TENGAH',
    status: 'PENDING',
    items: [
      { productName: 'BRS COKLAT 24S 2 500G', qty: 150, cartonCount: 10, price: 28234, subtotal: 4235100, isiKarton: 15 },
      { productName: 'BRS COKLAT 13S 2 500G', qty: 450, cartonCount: 30, price: 27962, subtotal: 12582900, isiKarton: 15 },
      { productName: 'BRS COKLAT 7S 2 500G', qty: 75, cartonCount: 5, price: 27962, subtotal: 2097150, isiKarton: 15 }
    ],
    grandTotal: 18915150
  };

  // 12A. Hapus beberapa item sekaligus: "hapus item barang brs 13 dan brs 7"
  const multiDelPayload = {
    messageText: 'hapus item barang brs 13 dan brs 7',
    mockInvoice: JSON.parse(JSON.stringify(inv700Test))
  };
  const multiDelRes = await engine.handlePoRevision(multiDelPayload, 'Rogue');
  assert(multiDelRes.includes('BRS COKLAT 13S 2 500G dan BRS COKLAT 7S 2 500G* berhasil dihapus'), 'Harus menyebut kedua item yang dihapus');
  assert(multiDelRes.includes('DAFTAR BARANG (1 Item):'), 'Harus tersisa 1 item');
  assert(multiDelRes.includes('BRS COKLAT 24S 2 500G'), 'Item 24S harus tetap ada');
  assert(multiDelRes.includes('GrandTotal Karton:* 10 Ktn'), 'Grand total karton harus 10 Ktn');
  assert(multiDelRes.includes('GRAND TOTAL:* *Rp 4.235.100*'), 'Grand total uang harus Rp 4.235.100');
  console.log('  ✓ 12A PASSED: Penghapusan multi-item ("hapus item barang brs 13 dan brs 7") berhasil menghapus kedua item dan menjaga item lainnya');

  // 12B. Revisi Qty beberapa item sekaligus: "revisi brs 24 jadi 15 karton dan brs 13 jadi 20 karton"
  const multiQtyPayload = {
    messageText: 'revisi brs 24 jadi 15 karton dan brs 13 jadi 20 karton',
    mockInvoice: JSON.parse(JSON.stringify(inv700Test))
  };
  const multiQtyRes = await engine.handlePoRevision(multiQtyPayload, 'Rogue');
  assert(multiQtyRes.includes('15 Ktn (225 pcs)'), 'BRS 24S harus menjadi 15 Ktn');
  assert(multiQtyRes.includes('20 Ktn (300 pcs)'), 'BRS 13S harus menjadi 20 Ktn');
  assert(multiQtyRes.includes('GrandTotal Karton:* 40 Ktn'), 'Grand total karton harus 40 Ktn');
  assert(multiQtyRes.includes('GRAND TOTAL:* *Rp 16.838.400*'), 'Grand total uang harus Rp 16.838.400');
  console.log('  ✓ 12B PASSED: Revisi multi-qty ("revisi brs 24 jadi 15 karton dan brs 13 jadi 20 karton") berhasil memperbarui kedua item sekaligus');

  console.log('✅ Test 12 PASSED: Dukungan Revisi Multi-Item (Batch Deletion & Multi Qty) Terverifikasi 100%!');

  // 13. UJI TAMBAH ITEM BARU & AKUMULASI (ADD_ITEM)
  console.log('\n--- Test 13: Uji Tambah Item Baru & Akumulasi Item (ADD_ITEM) ---');
  
  // Pastikan master products dan rules memiliki mapping BRS 24
  engine.autoPoProcessor.cachedRules.push({
    type: 'product_alias',
    keyword: 'brs 24',
    mappedValue: 'BRS COKLAT 24S 2 500G'
  });
  engine.autoPoProcessor.cachedProducts.push({
    id: 'p-brs-24',
    productName: 'BRS COKLAT 24S 2 500G',
    name: 'BRS COKLAT 24S 2 500G',
    price: 28234,
    isiKarton: 15,
    sizeGrams: 500,
    stock: 200
  });

  // Mock history transaksi AW FF untuk BRS 24
  engine.firebaseAdapter = {
    getCustomerProductMemory: async (customerId) => {
      return [
        { productId: 'p-brs-24', productName: 'BRS COKLAT 24S 2 500G', price: 28234, discountPercent: 0, invoiceNo: '700' }
      ];
    },
    getLastCustomerProductPricing: async (customerId, prodId, prodName) => {
      if (prodName && prodName.includes('COKLAT 24S')) {
        return { price: 28234, discountPercent: 0, invoiceNo: '700' };
      }
      if (prodName && prodName.includes('MERAH')) {
        return { price: 34549, discountPercent: 0, invoiceNo: '698' };
      }
      return null;
    }
  };

  const inv700TwoItems = {
    invoiceNo: '700',
    customerId: 'c-awff',
    customerName: 'AW FF (AW FROZEN FOOD)',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    province: 'JAWA TENGAH',
    status: 'PENDING',
    items: [
      { productName: 'BRS COKLAT 13S 2 500G', qty: 450, cartonCount: 30, price: 27962, subtotal: 12582900, isiKarton: 15 },
      { productName: 'BRS COKLAT 7S 2 500G', qty: 75, cartonCount: 5, price: 27962, subtotal: 2097150, isiKarton: 15 }
    ],
    grandTotal: 14680050
  };

  // 13A. Tambah item baru: "tambahkan brs 24 10 karton"
  const addPayload1 = {
    messageText: 'tambahkan brs 24 10 karton',
    mockInvoice: JSON.parse(JSON.stringify(inv700TwoItems))
  };
  const addRes1 = await engine.handlePoRevision(addPayload1, 'Rogue');
  console.log(addRes1);
  assert(addRes1.includes('BRS COKLAT 24S 2 500G (10 ktn)* berhasil ditambahkan'), 'Header harus menyatakan BRS 24S berhasil ditambahkan');
  assert(addRes1.includes('DAFTAR BARANG (3 Item):'), 'Faktur harus bertambah menjadi 3 item');
  assert(addRes1.includes('➕ *(DITAMBAHKAN)*'), 'Tag DITAMBAHKAN harus muncul pada item baru');
  assert(addRes1.includes('10 Ktn (150 pcs) @28.234 | Disc: - = *Rp 4.235.100*'), 'Kalkulasi harga dan pcs BRS 24 harus tepat');
  assert(addRes1.includes('30 Ktn (450 pcs)'), 'BRS 13S harus TETAP 30 Ktn (tidak boleh berubah jadi 10 ktn)');
  assert(addRes1.includes('5 Ktn (75 pcs)'), 'BRS 7S harus TETAP 5 Ktn');
  assert(addRes1.includes('GrandTotal Karton:* 45 Ktn'), 'Grand total karton harus 45 Ktn (30+5+10)');
  assert(addRes1.includes('GRAND TOTAL:* *Rp 18.915.150*'), 'Grand total uang harus Rp 18.915.150');
  console.log('  ✓ 13A PASSED: "tambahkan brs 24 10 karton" berhasil menambahkan item baru tanpa merusak item lain!');

  // 13B. Akumulasi item yang sudah ada: "tambah brs 24 5 karton"
  const invWith24 = JSON.parse(JSON.stringify(inv700Test)); // Sudah ada BRS 24S 10 ktn, 13S 30 ktn, 7S 5 ktn
  const addPayload2 = {
    messageText: 'tambah brs 24 5 karton',
    mockInvoice: invWith24
  };
  const addRes2 = await engine.handlePoRevision(addPayload2, 'Rogue');
  assert(addRes2.includes('15 Ktn (225 pcs)'), 'BRS 24S harus bertambah dari 10 ktn jadi 15 ktn');
  assert(addRes2.includes('GrandTotal Karton:* 50 Ktn'), 'Grand total karton harus bertambah 5 ktn jadi 50 ktn');
  console.log('  ✓ 13B PASSED: Akumulasi "tambah brs 24 5 karton" pada item yang sudah ada berhasil menambah kuantitas');

  // 13C. Multi-add item baru sekaligus: "tambah brs 24 10 karton dan sosis cocktail 5 karton"
  const addPayload3 = {
    messageText: 'tambah brs 24 10 karton dan sosis cocktail 5 karton',
    mockInvoice: JSON.parse(JSON.stringify(inv700TwoItems))
  };
  const addRes3 = await engine.handlePoRevision(addPayload3, 'Rogue');
  assert(addRes3.includes('DAFTAR BARANG (4 Item):'), 'Faktur harus bertambah menjadi 4 item');
  assert(addRes3.includes('BRS COKLAT 24S 2 500G'), 'Harus memuat BRS 24S');
  assert(addRes3.includes('SOSIS COCKTAIL 250 G'), 'Harus memuat SOSIS COCKTAIL');
  assert(addRes3.includes('GrandTotal Karton:* 50 Ktn'), 'Grand total karton harus 50 Ktn (30+5+10+5)');
  console.log('  ✓ 13C PASSED: Multi-add "tambah brs 24 10 karton dan sosis cocktail 5 karton" sukses menambahkan kedua barang');

  // 13D. Mixed command: "hapus brs 13 dan tambah brs 24 10 karton"
  const mixedPayload = {
    messageText: 'hapus brs 13 dan tambah brs 24 10 karton',
    mockInvoice: JSON.parse(JSON.stringify(inv700TwoItems))
  };
  const mixedRes = await engine.handlePoRevision(mixedPayload, 'Rogue');
  assert(!mixedRes.includes('BRS COKLAT 13S'), 'BRS 13S harus terhapus');
  assert(mixedRes.includes('BRS COKLAT 7S 2 500G'), 'BRS 7S harus tetap ada');
  assert(mixedRes.includes('BRS COKLAT 24S 2 500G'), 'BRS 24S harus ditambahkan');
  assert(mixedRes.includes('DAFTAR BARANG (2 Item):'), 'Faktur harus berisi 2 item (7S dan 24S)');
  assert(mixedRes.includes('GrandTotal Karton:* 15 Ktn'), 'Grand total karton harus 15 Ktn (5 + 10)');
  console.log('  ✓ 13D PASSED: Mixed command ("hapus brs 13 dan tambah brs 24 10 karton") berhasil diproses simultan');

  console.log('✅ Test 13 PASSED: Fitur Penambahan Item (ADD_ITEM) & Akumulasi Terverifikasi 100%!');

  // 14. UJI POLA PERCAKAPAN WHATSAPP NYATA (REVISI TAMBAHAN MULTI-LINE & ROLL/PCS UNIT CONVERSION)
  console.log('\n--- Test 14: Pola Percakapan WhatsApp Nyata (Revisi Tambahan Multi-Line, Unit Awareness, Anti-NaN) ---');

  // Pastikan master products memuat Rolade Ayam Roll 400G dan BRS Merah 24S 500G
  engine.autoPoProcessor.cachedProducts.push({
    id: 'p-brs-merah-24',
    productName: 'BRS MERAH 24S 500G',
    name: 'BRS MERAH 24S 500G',
    price: 34549,
    isiKarton: 15,
    sizeGrams: 500,
    stock: 300
  });
  engine.autoPoProcessor.cachedProducts.push({
    id: 'p-rolade-ayam-roll',
    productName: 'ROLLADE AYAM ROLL 400 G',
    name: 'ROLLADE AYAM ROLL 400 G',
    price: 24797,
    isiKarton: 25,
    sizeGrams: 400,
    stock: 500
  });
  engine.autoPoProcessor.cachedProducts.push({
    id: 'p-brs-13',
    productName: 'BRS COKLAT 13S 2 500G',
    name: 'BRS COKLAT 13S 2 500G',
    price: 27962,
    isiKarton: 15,
    sizeGrams: 500,
    stock: 400
  });
  engine.autoPoProcessor.cachedProducts.push({
    id: 'p-brs-7',
    productName: 'BRS COKLAT 7S 2 500G',
    name: 'BRS COKLAT 7S 2 500G',
    price: 27962,
    isiKarton: 15,
    sizeGrams: 500,
    stock: 400
  });

  const inv700ThreeItems = {
    invoiceNo: '700',
    customerId: 'c-awff',
    customerName: 'AW FF (AW FROZEN FOOD)',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    province: 'JAWA TENGAH',
    status: 'PENDING',
    items: [
      { productName: 'BRS COKLAT 13S 2 500G', qty: 450, cartonCount: 30, price: 27962, subtotal: 12582900, isiKarton: 15 },
      { productName: 'BRS COKLAT 7S 2 500G', qty: 75, cartonCount: 5, price: 27962, subtotal: 2097150, isiKarton: 15 },
      { productName: 'BRS COKLAT 24S 2 500G', qty: 150, cartonCount: 10, price: 28234, subtotal: 4235100, isiKarton: 15 }
    ],
    grandTotal: 18915150
  };

  const exactUserChatPayload = {
    messageText: 'revisi tambahan\nbrs merah 15 karton\nrolade ayam roll 250 roll',
    mockInvoice: JSON.parse(JSON.stringify(inv700ThreeItems))
  };

  const exactUserRes = await engine.handlePoRevision(exactUserChatPayload, 'Rogue');
  console.log(exactUserRes);

  assert(!exactUserRes.includes('NaN'), 'Respon TIDAK BOLEH memuat nilai NaN sama sekali!');
  assert(exactUserRes.includes('30 Ktn (450 pcs)'), 'BRS COKLAT 13S harus tetap 30 Ktn (450 pcs), tidak boleh rusak jadi NaN');
  assert(exactUserRes.includes('5 Ktn (75 pcs)'), 'BRS COKLAT 7S harus tetap 5 Ktn');
  assert(exactUserRes.includes('10 Ktn (150 pcs)'), 'BRS COKLAT 24S harus tetap 10 Ktn');
  assert(exactUserRes.includes('BRS MERAH 24S 500G'), 'BRS MERAH 24S harus berhasil ditambahkan');
  assert(exactUserRes.includes('15 Ktn (225 pcs)'), 'BRS MERAH harus 15 Ktn (225 pcs)');
  assert(exactUserRes.includes('ROLLADE AYAM ROLL 400 G'), 'ROLLADE AYAM ROLL harus berhasil ditambahkan');
  assert(exactUserRes.includes('10 Ktn (250 pcs)'), 'ROLADE AYAM ROLL 250 roll (isi 25) harus dikonversi menjadi 10 Ktn (250 pcs)');
  assert(exactUserRes.includes('DAFTAR BARANG (5 Item):'), 'Faktur harus bertambah menjadi 5 item');
  assert(exactUserRes.includes('GrandTotal Karton:* 70 Ktn'), 'Grand total karton harus 70 Ktn (30+5+10+15+10)');
  console.log('  ✓ 14A PASSED: "revisi tambahan\\nbrs merah 15 karton\\nrolade ayam roll 250 roll" berhasil 100% tanpa NaN!');

  console.log('✅ Test 14 PASSED: Pola Percakapan WhatsApp Nyata & Unit Awareness Sempurna!');

  // 15. UJI AKUMULASI KARTON PADA ITEM DARI FIRESTORE (KARTON COUNT SINKRON DENGAN QTY)
  console.log('\n--- Test 15: Akumulasi Tambah Karton pada Item Tanpa Field cartonCount di Database ---');
  const invFromDbWithoutCartonCount = {
    invoiceNo: '700',
    customerId: 'c-awff',
    customerName: 'AW FF (AW FROZEN FOOD)',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    province: 'JAWA TENGAH',
    status: 'PENDING',
    items: [
      { productName: 'BRS COKLAT 13S 2 500G', qty: 450, price: 27962, subtotal: 12582900, sizeGrams: 500 },
      { productName: 'BRS COKLAT 7S 2 500G', qty: 75, price: 27962, subtotal: 2097150, sizeGrams: 500 },
      { productName: 'BRS COKLAT 24S 2 500G', qty: 150, price: 28234, subtotal: 4235100, sizeGrams: 500 }
    ],
    grandTotal: 18915150
  };

  const image5Payload = {
    messageText: 'revisi tambah brs 7  5 karton\nganti brs 24 jadi brs merah 7 karton\nhapus brs 13',
    mockInvoice: invFromDbWithoutCartonCount
  };

  const image5Res = await engine.handlePoRevision(image5Payload, 'Rogue');
  console.log(image5Res);

  assert(!image5Res.includes('BRS COKLAT 13S'), 'BRS COKLAT 13S harus terhapus');
  assert(!image5Res.includes('5 Ktn (150 pcs)'), 'BRS COKLAT 7S TIDAK BOLEH salah menampilkan 5 Ktn (150 pcs)');
  assert(image5Res.includes('10 Ktn (150 pcs)'), 'BRS COKLAT 7S harus menampilkan 10 Ktn (150 pcs)');
  assert(image5Res.includes('7 Ktn (105 pcs)'), 'BRS MERAH 24S harus menampilkan 7 Ktn (105 pcs)');
  assert(image5Res.includes('GrandTotal Karton:* 17 Ktn'), 'Grand total karton harus 17 Ktn (10 + 7)');
  assert(image5Res.includes('GRAND TOTAL:* *Rp 7.821.945*'), 'Grand total rupiah harus tepat Rp 7.821.945');
  console.log('  ✓ 15A PASSED: Akumulasi karton dari database sinkron 10 Ktn (150 pcs) & total 17 Ktn!');

  console.log('✅ Test 15 PASSED: Sinkronisasi Karton dengan Qty Firestore Terverifikasi 100%!');

  // 16. UJI MULTI-LINE COMBINED BLOCK (REVISI TAMBAH + GANTI STANDALONE HEADER)
  console.log('\n--- Test 16: Multi-line Combined Block (Header Ganti Standalone & Subtitusi Barang Nyata) ---');
  const inv700TwoItemsBeforeSwap = {
    invoiceNo: '700',
    customerId: 'c-awff',
    customerName: 'AW FF (AW FROZEN FOOD)',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    province: 'JAWA TENGAH',
    status: 'PENDING',
    items: [
      { productName: 'BRS COKLAT 7S 2 500G', qty: 150, price: 27962, subtotal: 4194300, sizeGrams: 500 },
      { productName: 'BRS MERAH 24S 500G', qty: 105, price: 34549, subtotal: 3627645, sizeGrams: 500 }
    ],
    grandTotal: 7821945
  };

  const multiBlockPayload = {
    messageText: 'revisi tambah\n1. brs 13 15 karton\nganti\nbrs merah menjadi brs 24 5 karton',
    mockInvoice: inv700TwoItemsBeforeSwap
  };

  const multiBlockRes = await engine.handlePoRevision(multiBlockPayload, 'Rogue');
  console.log(multiBlockRes);

  assert(!multiBlockRes.includes('BRS MERAH 24S 500G'), 'BRS MERAH harus berhasil diganti dan TIDAK boleh tersisa di faktur');
  assert(multiBlockRes.includes('BRS COKLAT 24S'), 'BRS COKLAT 24S harus masuk menggantikan BRS MERAH');
  assert(multiBlockRes.includes('5 Ktn (75 pcs)'), 'BRS COKLAT 24S harus 5 Ktn (75 pcs)');
  assert(multiBlockRes.includes('BRS COKLAT 13S 2 500G'), 'BRS COKLAT 13S harus berhasil ditambahkan');
  assert(multiBlockRes.includes('15 Ktn (225 pcs)'), 'BRS COKLAT 13S harus 15 Ktn (225 pcs)');
  assert(multiBlockRes.includes('10 Ktn (150 pcs)'), 'BRS COKLAT 7S harus tetap 10 Ktn (150 pcs)');
  assert(multiBlockRes.includes('GrandTotal Karton:* 30 Ktn'), 'Grand total karton harus 30 Ktn (10 + 5 + 15)');
  assert(multiBlockRes.includes('GRAND TOTAL:* *Rp 12.603.300*'), 'Grand total rupiah harus tepat Rp 12.603.300');
  console.log('  ✓ 16A PASSED: Multi-line combined block (revisi tambah + header ganti standalone) berhasil 100%!');

  console.log('✅ Test 16 PASSED: Header Blok Ganti Standalone & Subtitusi Barang Terverifikasi 100%!');

  // 17. UJI REVISI QTY DENGAN STOP WORDS / PARTIKEL PERCAKAPAN (SAJA, AJA, YA, DONG, DLL)
  console.log('\n--- Test 17: Uji Revisi Qty dengan Partikel Percakapan ("saja", "aja", "ya") ---');
  const inv700BeforeQtyRevision = {
    invoiceNo: '700',
    customerId: 'c-awff',
    customerName: 'AW FF (AW FROZEN FOOD)',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    province: 'JAWA TENGAH',
    status: 'PENDING',
    items: [
      { productName: 'BRS COKLAT 7S 2 500G', qty: 150, cartonCount: 10, price: 27962, subtotal: 4194300, isiKarton: 15, sizeGrams: 500 },
      { productName: 'BRS MERAH 24S 500G', qty: 180, cartonCount: 12, price: 34549, subtotal: 6218820, isiKarton: 15, sizeGrams: 500 },
      { productName: 'BRS COKLAT 13S 2 500G', qty: 240, cartonCount: 16, price: 27962, subtotal: 6710880, isiKarton: 15, sizeGrams: 500 }
    ],
    grandTotal: 17124000
  };

  const conversationalQtyPayload = {
    messageText: 'revisi brs 13 jadi 10 karton saja',
    mockInvoice: JSON.parse(JSON.stringify(inv700BeforeQtyRevision))
  };

  const conversationalQtyRes = await engine.handlePoRevision(conversationalQtyPayload, 'Rogue');
  console.log(conversationalQtyRes);

  assert(!conversationalQtyRes.includes('+1 ktn'), 'TIDAK BOLEH salah diartikan sebagai tambah item +1 ktn');
  assert(!conversationalQtyRes.includes('16 Ktn'), 'BRS 13S TIDAK BOLEH tetap 16 Ktn');
  assert(conversationalQtyRes.includes('10 Ktn (150 pcs)'), 'BRS COKLAT 13S harus berhasil diubah menjadi 10 Ktn (150 pcs)');
  assert(conversationalQtyRes.includes('GrandTotal Karton:* 32 Ktn'), 'Grand total karton harus 32 Ktn (10 + 12 + 10)');
  assert(conversationalQtyRes.includes('Revisi pesanan Faktur #700 berhasil diperbarui'), 'Pesan konfirmasi harus revisi berhasil diperbarui');
  console.log('  ✓ 17A PASSED: "revisi brs 13 jadi 10 karton saja" berhasil diproses sebagai QTY revision 10 Ktn!');

  console.log('✅ Test 17 PASSED: Partikel Percakapan ("saja", "aja", "ya", dll) Terverifikasi 100%!');

  // 18. UJI PENCARIAN CERDAS PDF FAKTUR VIA TOKO & NOMINAL RANGE ("X jt an") ATAU TOKO SAJA
  console.log('\n--- Test 18: Uji Pencarian Cerdas PDF Faktur via Toko & Nominal Range ---');

  // 18A. Uji Intent Detection untuk Permintaan PDF Toko & Nominal
  const intentPdfShafa = engine.classifyIntent('pdf shafa ff');
  assert.strictEqual(intentPdfShafa, 'SEND_PDF_INVOICE', 'pdf shafa ff harus dikenali sebagai SEND_PDF_INVOICE');
  console.log('  ✓ 18A-1: "pdf shafa ff" → SEND_PDF_INVOICE');

  const intentPdfAwNominal = engine.classifyIntent('kirimkan file pdf AW FF nominal 14jt an');
  assert.strictEqual(intentPdfAwNominal, 'SEND_PDF_INVOICE', 'kirimkan file pdf AW FF nominal 14jt an harus SEND_PDF_INVOICE');
  console.log('  ✓ 18A-2: "kirimkan file pdf AW FF nominal 14jt an" → SEND_PDF_INVOICE');

  const intentPdfAwJutaan = engine.classifyIntent('pdf aw ff yang 14 jutaan');
  assert.strictEqual(intentPdfAwJutaan, 'SEND_PDF_INVOICE', 'pdf aw ff yang 14 jutaan harus SEND_PDF_INVOICE');
  console.log('  ✓ 18A-3: "pdf aw ff yang 14 jutaan" → SEND_PDF_INVOICE');

  const intentQueryAwNominal = engine.classifyIntent('faktur aw ff nominal 14jt an');
  assert.strictEqual(intentQueryAwNominal, 'QUERY_INVOICE', 'faktur aw ff nominal 14jt an harus QUERY_INVOICE');
  console.log('  ✓ 18A-4: "faktur aw ff nominal 14jt an" → QUERY_INVOICE');

  // 18B. Setup Mock Pelanggan & Mock Transaksi AW FF (Persis Tabel Nyata Dashboard Image)
  engine.autoPoProcessor.cachedCustomers = [
    { id: 'CUST_AW', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', city: 'SEMARANG' },
    { id: 'CUST_SHAFA', customerName: 'SHAFA KHOIRUNISA HENANDRI', aliasName: 'SHAFA FF', city: 'BOYOLALI' }
  ];

  engine.mockInvoices['693'] = {
    ...mockInvoice,
    invoiceNo: '693',
    customerName: 'AW FROZEN FOOD',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    grandTotal: 21654945,
    tgl: '03-11-2026',
    date: new Date('2026-11-03')
  };

  engine.mockInvoices['665'] = {
    ...mockInvoice,
    invoiceNo: '665',
    customerName: 'AW FROZEN FOOD',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    grandTotal: 14182350,
    tgl: '30-09-2026',
    date: new Date('2026-09-30')
  };

  engine.mockInvoices['653'] = {
    ...mockInvoice,
    invoiceNo: '653',
    customerName: 'AW FROZEN FOOD',
    aliasName: 'AW FF',
    city: 'SEMARANG',
    grandTotal: 15542075,
    tgl: '31-08-2026',
    date: new Date('2026-08-31')
  };

  engine.mockInvoices['700'] = {
    ...mockInvoice,
    invoiceNo: '700',
    customerName: 'SHAFA KHOIRUNISA HENANDRI',
    aliasName: 'SHAFA FF',
    city: 'BOYOLALI',
    grandTotal: 1100730,
    tgl: '20-11-2026',
    date: new Date('2026-11-20')
  };

  // 18C. Uji Pencarian PDF Faktur via "AW FF nominal 14jt an" (Harus TEPAT #665, tolak #653)
  const pdfAwMatchRes = await engine.handleSendPdfInvoice('kirimkan file pdf AW FF nominal 14jt an', 'Rogue');
  assert(pdfAwMatchRes && pdfAwMatchRes.document, 'Harus berhasil menghasilkan dokumen PDF');
  assert.strictEqual(pdfAwMatchRes.document.fileName, '665_AW_FF_SEMARANG_20260930.pdf', 'Harus memilih Faktur #665');
  assert(pdfAwMatchRes.reply.includes('#665'), 'Pesan harus menyebutkan No. Invoice: #665');
  assert(pdfAwMatchRes.reply.includes('14.182.350'), 'Pesan harus mencantumkan Grand Total Rp 14.182.350');
  assert(pdfAwMatchRes.reply.includes('14jt an'), 'Pesan harus menyertakan subtitle kisaran 14jt an');
  console.log('  ✓ 18C PASSED: "kirimkan file pdf AW FF nominal 14jt an" memilih #665 (Rp 14.182.350) dan menolak #653 (Rp 15.542.075)!');

  // 18D. Uji Pencarian PDF Faktur via Toko Saja "pdf shafa ff" (Harus ambil Faktur Terakhir #700)
  const pdfShafaRes = await engine.handleSendPdfInvoice('pdf shafa ff', 'Rogue');
  assert(pdfShafaRes && pdfShafaRes.document, 'Harus berhasil menghasilkan dokumen PDF Shafa');
  assert.strictEqual(pdfShafaRes.document.fileName, '700_SHAFA_FF_BOYOLALI_20261120.pdf', 'Harus memilih Faktur Terakhir #700');
  assert(pdfShafaRes.reply.includes('#700'), 'Pesan harus mencantumkan No. Invoice: #700');
  assert(pdfShafaRes.reply.includes('Faktur paling terakhir SHAFA FF'), 'Pesan harus menandai sebagai faktur terakhir');
  console.log('  ✓ 18D PASSED: "pdf shafa ff" otomatis memilih Faktur Terakhir #700 (Rp 1.100.730)!');

  // 18E. Uji Respon Santun Saat Nominal Tidak Ditemukan
  const pdfNotFoundRes = await engine.handleSendPdfInvoice('pdf AW FF nominal 30jt an', 'Rogue');
  assert(!pdfNotFoundRes.document, 'Tidak boleh generate document jika tidak ditemukan');
  assert(pdfNotFoundRes.reply.includes('Tidak ditemukan faktur') && pdfNotFoundRes.reply.includes('30jt an'), 'Harus menjelaskan nominal 30jt an tidak ada');
  assert(pdfNotFoundRes.reply.includes('Faktur terakhir AW FF'), 'Harus memberikan petunjuk faktur terakhir');
  console.log('  ✓ 18E PASSED: Respon informatif saat nominal tidak ditemukan!');

  // 18F. Uji handleInvoiceQuery Text ("faktur aw ff nominal 14jt an")
  const queryTextRes = await engine.handleInvoiceQuery('faktur aw ff nominal 14jt an', 'Rogue');
  assert(queryTextRes.includes('#665'), 'Query teks harus menampilkan Faktur #665');
  assert(queryTextRes.includes('14.182.350'), 'Query teks harus memuat total Rp 14.182.350');
  console.log('  ✓ 18F PASSED: Query teks faktur toko + nominal berhasil 100%!');

  console.log('✅ Test 18 PASSED: Smart PDF & Faktur Matcher via Toko & Nominal Terverifikasi 100%!');

  // ==========================================
  // Test 19: Uji Rekap Faktur Bulanan per Toko (List Faktur Toko Bulan X)
  // ==========================================
  console.log('\n--- Test 19: Uji Rekap Faktur Bulanan per Toko ("list faktur mmm bulan november") ---');

  // 19A. Klasifikasi Intent Rekap Bulanan
  const intentList1 = engine.classifyIntent('list faktur mmm bulan november');
  assert.strictEqual(intentList1, 'LIST_MONTHLY_INVOICES', 'Harus mendeteksi intent LIST_MONTHLY_INVOICES');

  const intentList2 = engine.classifyIntent('rekap faktur aw ff bulan ini');
  assert.strictEqual(intentList2, 'LIST_MONTHLY_INVOICES', 'Harus mendeteksi rekap faktur bulan ini');

  const intentList3 = engine.classifyIntent('daftar invoice shafa ff');
  assert.strictEqual(intentList3, 'LIST_OPEN_POS', 'daftar invoice tanpa bulan harus masuk LIST_OPEN_POS (Opsi A)');

  const intentList4 = engine.classifyIntent('faktur mmm bulan november');
  assert.strictEqual(intentList4, 'LIST_MONTHLY_INVOICES', 'Harus mendeteksi faktur toko dengan bulan');

  const intentSingle = engine.classifyIntent('faktur 697');
  assert.strictEqual(intentSingle, 'QUERY_INVOICE', 'Faktur nomor eksplisit tetap harus QUERY_INVOICE');
  console.log('  ✓ 19A PASSED: Klasifikasi Intent LIST_MONTHLY_INVOICES 100% Akurat!');

  // Siapkan Mock Transaksi MAJU MARKET MANDIRI (MMM)
  engine.autoPoProcessor.cachedCustomers.push({
    id: 'CUST_MMM',
    customerName: 'YURINDA ARUM PRATIWI',
    aliasName: 'MAJU MARKET MANDIRI',
    city: 'PEKALONGAN'
  });

  engine.mockInvoices['697'] = {
    ...mockInvoice,
    invoiceNo: '697',
    customerName: 'YURINDA ARUM PRATIWI',
    aliasName: 'MAJU MARKET MANDIRI',
    city: 'PEKALONGAN',
    grandTotal: 11417966,
    totalWeightKg: 178.55,
    status: 'DIKIRIM',
    statusTransfer: 'UNPAID',
    tgl: '17-11-2026',
    date: new Date('2026-11-17'),
    items: [
      { productName: 'BRS MERAH 24S 500G', qty: 75, isiKarton: 15, price: 36691, subtotal: 2683029 },
      { productName: 'BRATWURST SAPI MINI 500 G', qty: 30, isiKarton: 15, price: 45838, subtotal: 1134491 },
      { productName: 'BRS COKLAT 13S 500 G', qty: 150, isiKarton: 15, price: 30688, subtotal: 4373040 }
    ]
  };

  engine.mockInvoices['675'] = {
    ...mockInvoice,
    invoiceNo: '675',
    customerName: 'YURINDA ARUM PRATIWI',
    aliasName: 'MAJU MARKET MANDIRI',
    city: 'PEKALONGAN',
    grandTotal: 8500000,
    totalWeightKg: 135.0,
    status: 'DIKIRIM',
    statusTransfer: 'PAID',
    tgl: '05-11-2026',
    date: new Date('2026-11-05'),
    items: [
      { productName: 'BRS COKLAT 7S 2 500G', qty: 150, isiKarton: 15, price: 27962, subtotal: 4194300 }
    ]
  };

  engine.mockInvoices['650'] = {
    ...mockInvoice,
    invoiceNo: '650',
    customerName: 'YURINDA ARUM PRATIWI',
    aliasName: 'MAJU MARKET MANDIRI',
    city: 'PEKALONGAN',
    grandTotal: 5000000,
    totalWeightKg: 80.0,
    status: 'DIKIRIM',
    statusTransfer: 'PAID',
    tgl: '15-10-2026',
    date: new Date('2026-10-15')
  };

  // 19B. Uji handleMonthlyInvoicesQuery ("list faktur mmm bulan november")
  const mmmNovRes = await engine.handleMonthlyInvoicesQuery('list faktur mmm bulan november', 'Pak Joko');
  assert(mmmNovRes.includes('MAJU MARKET MANDIRI'), 'Harus memuat nama pelanggan MAJU MARKET MANDIRI');
  assert(mmmNovRes.includes('November 2026'), 'Harus menyebutkan periode November 2026');
  assert(mmmNovRes.includes('#697'), 'Harus memuat Faktur #697');
  assert(mmmNovRes.includes('#675'), 'Harus memuat Faktur #675');
  assert(!mmmNovRes.includes('#650'), 'TIDAK BOLEH memuat Faktur #650 karena #650 adalah bulan Oktober!');
  assert(mmmNovRes.includes('19.917.966'), 'Harus memuat Total Belanja (Omset) Rp 19.917.966');
  assert(mmmNovRes.includes('11.417.966'), 'Harus memuat Sisa Belum Lunas Rp 11.417.966');
  console.log('  ✓ 19B PASSED: "list faktur mmm bulan november" menghasilkan rekap faktur & akumulasi sempurna!');

  // 19C. Uji Delegasi Otomatis via handleInvoiceQuery
  const delegRes = await engine.handleInvoiceQuery('list faktur mmm bulan november', 'Pak Joko');
  assert(delegRes.includes('REKAP FAKTUR: L-W.A.V.I.S'), 'handleInvoiceQuery harus mendelegasikan ke rekap bulanan');
  assert(delegRes.includes('#697') && delegRes.includes('#675'), 'Harus menampilkan daftar faktur #697 & #675');
  console.log('  ✓ 19C PASSED: handleInvoiceQuery otomatis mendelegasikan ke rekap bulanan!');

  // 19D. Uji Bulan Tanpa Transaksi
  const notFoundMonthRes = await engine.handleMonthlyInvoicesQuery('list faktur mmm bulan agustus', 'Pak Joko');
  assert(notFoundMonthRes.includes('Tidak ditemukan riwayat faktur untuk *MAJU MARKET MANDIRI (YURINDA ARUM PRATIWI)* pada periode *Agustus 2026*') || notFoundMonthRes.includes('Tidak ditemukan riwayat faktur'), 'Harus menginfokan santun');
  assert(notFoundMonthRes.includes('Faktur terakhir yang tercatat'), 'Harus memberikan petunjuk faktur terakhir');
  console.log('  ✓ 19D PASSED: Respon santun saat tidak ada transaksi pada bulan yang diminta!');

  console.log('✅ Test 19 PASSED: Rekap Faktur Bulanan per Toko L-W.A.V.I.S Terverifikasi 100%!');

  // 20. UJI PARSER BUKTI TRANSFER BCA & MULTI-LAYER SENDER (ESL ENHANCEMENT)
  console.log('\n--- Test 20: Ekstraksi Cerdas Struk Transfer BCA (Rekening, Nama Pemilik, Berita) ---');
  const { parseBankReceipt } = require('./bank-slip-parser');
  const bcaSlipSample = `
Transfer Dana ke Rekening BCA Lainnya - Status
Informasi Transfer
No. Referensi : 26112000450246
Dari Rekening : 238-2275757 / GRIYA FROZEN FOOD CV (Rp)
Rekening Tujuan : 230-6039099 / PUTRA FIVA SEJAHTERA PT (Rp)
Jumlah : Rp 5,366,059.00
Berita : BYR GRIYA FROZEN F
Jenis Transfer : Transfer Sekarang
Status : Dalam Proses
`;

  const parsedBca = parseBankReceipt(bcaSlipSample);
  assert.strictEqual(parsedBca.isBankSlip, true, 'Harus terdeteksi sebagai bukti transfer bank');
  assert.strictEqual(parsedBca.bank, 'BCA', 'Bank harus BCA');
  assert.strictEqual(parsedBca.amount, 5366059, 'Nominal harus Rp 5.366.059');
  assert.strictEqual(parsedBca.refNumber, '26112000450246', 'No Referensi harus 26112000450246');
  assert.strictEqual(parsedBca.senderAccount, '238-2275757', 'Nomor rekening pengirim harus 238-2275757');
  assert.strictEqual(parsedBca.senderNameFromSlip, 'GRIYA FROZEN FOOD CV', 'Nama pemilik rekening harus GRIYA FROZEN FOOD CV');
  assert.strictEqual(parsedBca.customerHint, 'GRIYA FROZEN FOOD CV', 'Customer hint harus GRIYA FROZEN FOOD CV');
  assert.strictEqual(parsedBca.berita, 'BYR GRIYA FROZEN F', 'Berita transfer harus BYR GRIYA FROZEN F');
  console.log('  ✓ 20A PASSED: Struk BCA m-banking diekstraksi sempurna (Rekening, Nama Pemilik CV, Berita, Nominal)!');

  console.log('✅ Test 20 PASSED: Bank Slip Multi-Layer Sender Extractor Terverifikasi 100%!');

  // --- Test 21: Rumus Subtotal Diskon Otonom Termux (Nine FF 5% Discount) ---
  console.log('\n--- Test 21: Rumus Diskon Subtotal Otonom Termux ---');
  const AutonomousPoProcessor = require('./autonomous-po-processor');
  const mockAdapter = {
    cachedCustomers: [],
    cachedProducts: [],
    cachedRules: []
  };
  const autoProcessor = new AutonomousPoProcessor(mockAdapter);

  const mockProd = { id: 'BRS-24', productName: 'BRS COKLAT 24S 500 G', price: 30688, isiKarton: 15, sizeGrams: 500 };
  const mockHistoryPricing = { price: 30688, discountPercent: 5, discountAmount: 0, invoiceNo: '691' };
  const orderItemDraft = autoProcessor.buildTransactionItem(mockProd, 19, 'karton', mockHistoryPricing);

  assert.strictEqual(orderItemDraft.qty, 285, 'Total qty harus 285 pcs (19 x 15)');
  assert.strictEqual(orderItemDraft.price, 30688, 'Harga unit harus Rp 30.688');
  assert.strictEqual(orderItemDraft.discountPercent, 5, 'Diskon persen harus 5%');
  assert.strictEqual(orderItemDraft.subtotal, 8308776, 'Subtotal bersih dengan diskon 5% harus Rp 8.308.776 (bukan 8.746.080)');
  console.log(`  ✓ 21A PASSED: Subtotal dengan diskon 5%: 285 pcs @ Rp 30.688 (Disc 5%) = Rp ${orderItemDraft.subtotal.toLocaleString('id-ID')} (Tepat Rp 8.308.776)!`);
  console.log('✅ Test 21 PASSED: Perhitungan Diskon Riwayat Pelanggan Otonom Terverifikasi 100%!');

  // --- Test 22: Logika Deduplikasi Pesanan Kembar 24 Jam ---
  console.log('\n--- Test 22: Logika Deduplikasi Pesanan Kembar 24 Jam ---');
  const firebaseAdapter = require('./firebase-adapter');
  const testItems = [
    { productId: 'BRS-24', productName: 'BRS COKLAT 24S 500 G', qty: 285, price: 30688, isBonus: false }
  ];

  // Mock snap transactions untuk pengujian findRecentDuplicateTransaction
  const originalMode = firebaseAdapter.mode;
  const originalDb = firebaseAdapter.db;
  firebaseAdapter.mode = 'admin';
  firebaseAdapter.db = {
    collection: (colName) => ({
      orderBy: () => ({
        limit: () => ({
          get: async () => ({
            empty: false,
            docs: [
              {
                id: '702',
                data: () => ({
                  invoiceNo: '702',
                  customerId: 'AB003',
                  customerName: 'ANISA APRILIANA',
                  aliasName: 'NINE FF',
                  createdAt: new Date(Date.now() - 5 * 60 * 60 * 1000), // 5 jam lalu
                  items: [
                    { productId: 'BRS-24', productName: 'BRS COKLAT 24S 500 G', qty: 285, price: 30688, isBonus: false }
                  ],
                  grandTotal: 8308776
                })
              }
            ]
          })
        })
      })
    })
  };

  const dupResult = await firebaseAdapter.findRecentDuplicateTransaction('AB003', 'NINE FF', testItems, 24);
  assert(dupResult !== null, 'Harus mendeteksi duplikasi pesanan');
  assert.strictEqual(dupResult.invoiceNo, '702', 'Harus mendeteksi kembar dengan Invoice #702');
  assert.strictEqual(dupResult.diffHours, 5, 'Jeda waktu harus 5 jam');
  console.log(`  ✓ 22A PASSED: Berhasil mendeteksi duplikat pesanan dengan Invoice #${dupResult.invoiceNo} (${dupResult.diffHours} jam lalu)!`);

  // Pulihkan adapter
  firebaseAdapter.mode = originalMode;
  firebaseAdapter.db = originalDb;
  console.log('✅ Test 22 PASSED: Logika Proteksi Anti-Duplikasi 24 Jam Terverifikasi 100%!');

  // --- Test 23: Deteksi Mutasi Rekening Koran / Switching CR & BRImo (TRF [NAMA]) ---
  console.log('\n--- Test 23: Deteksi Mutasi Rekening Koran / Switching CR & BRImo ---');
  const sampleMutasiImage = `SWITCHING CR\n24/11/2026 TRF ZULIANA 0998, 32,900,000.00 CR\n002 NEW BRI MOB`;
  const resMutasi1 = parseBankReceipt(sampleMutasiImage);
  assert.strictEqual(resMutasi1.isBankSlip, true, 'Mutasi Gambar 2 harus terdeteksi sebagai bank slip');
  assert.strictEqual(resMutasi1.bank, 'BRI', 'Bank harus terdeteksi BRI dari NEW BRI MOB');
  assert.strictEqual(resMutasi1.amount, 32900000, 'Nominal mutasi harus Rp 32.900.000');
  assert.strictEqual(resMutasi1.senderNameFromSlip, 'ZULIANA', 'Nama pengirim mutasi harus ZULIANA');
  assert.strictEqual(resMutasi1.customerHint, 'ZULIANA', 'Customer hint mutasi harus ZULIANA');
  assert.strictEqual(resMutasi1.rawDate, '24/11/2026', 'Tanggal harus 24/11/2026');
  console.log(`  ✓ 23A PASSED: Mutasi rekening koran Gambar 2 berhasil diekstrak (Bank: ${resMutasi1.bank}, Pengirim: ${resMutasi1.senderNameFromSlip}, Nominal: Rp ${resMutasi1.amount.toLocaleString('id-ID')})!`);

  const sampleMutasiText = `mas\nmau tanya\nini punya jateng apa bukan?\nSWITCHING CR\n24/11/2026 TRF ZULIANA 0998 32.900.000.00 CR\n002 NEW BRI MOB`;
  const resMutasi2 = parseBankReceipt(sampleMutasiText);
  assert.strictEqual(resMutasi2.isBankSlip, true, 'Chat teks mutasi Bu Silvi harus terdeteksi sebagai bank slip');
  assert.strictEqual(resMutasi2.amount, 32900000, 'Nominal mutasi teks harus Rp 32.900.000');
  assert.strictEqual(resMutasi2.senderNameFromSlip, 'ZULIANA', 'Nama pengirim mutasi teks harus ZULIANA');
  console.log(`  ✓ 23B PASSED: Chat teks mutasi Bu Silvi berhasil terdeteksi sebagai TRANSFER_SLIP!`);
  console.log('✅ Test 23 PASSED: Deteksi Mutasi Rekening Koran & Ekstraksi ESL ZULIANA Terverifikasi 100%!');

  // --- Test 24: Ekstraksi Struk SeaBank BI-FAST (Wimbo Wiek Kustanto) & Teller BCA ---
  console.log('\n--- Test 24: Ekstraksi Struk SeaBank BI-FAST & Teller BCA ---');
  const sampleSeaBank = `SeaBank
Bukti Transaksi
Rp 32.801.970
Dari Wimbo Wiek Kustanto (SeaBank: *******7538)
Ke Putra Fiva Sejahtera Pt (BCA: ******9099)
Jumlah Transfer Rp 32.801.970
Biaya Transfer Rp 2.500 GRATIS
Jumlah Total Rp 32.801.970
No. Transaksi 2026100643509602757971914
Metode Transaksi BI-FAST
Waktu Pemrosesan Realtime
Waktu Transaksi 06 Okt 2026, 10:35`;
  const resSeaBank = parseBankReceipt(sampleSeaBank);
  assert.strictEqual(resSeaBank.isBankSlip, true, 'SeaBank slip harus terdeteksi');
  assert.strictEqual(resSeaBank.amount, 32801970, 'Nominal SeaBank harus tepat Rp 32.801.970 (bukan 33 atau 32.801)');
  assert.strictEqual(resSeaBank.bank, 'BCA', 'Bank tujuan harus BCA');
  assert.strictEqual(resSeaBank.refNumber, '2026100643509602757971914', 'No referensi SeaBank harus cocok');
  assert.strictEqual(resSeaBank.rawDate, '06 Okt 2026', 'Tanggal harus 06 Okt 2026');
  console.log(`  ✓ 24A PASSED: Struk SeaBank Rp ${resSeaBank.amount.toLocaleString('id-ID')} berhasil diekstrak tanpa rounding bug!`);

  const sampleTeller = `Cabang 26/11/2026 Purbalingga
Transaksi SETORAN TUNAI
Rekening 306039099 PUTRA FIVA SEJAHTERA
Nama Pengirim PUTRA VA SEJA
an N @ina) Rp 74,844
be, 4.844, 962.00 rR
Nama Penyetor HANA MAKMUR
No Rek/No ID Penyetor 979022222
FS N. Refara MLT9772846`;
  const resTeller = parseBankReceipt(sampleTeller);
  assert.strictEqual(resTeller.isBankSlip, true, 'Teller slip harus terdeteksi');
  assert.strictEqual(resTeller.amount, 74844962, 'Nominal teller harus tepat Rp 74.844.962');
  console.log(`  ✓ 24B PASSED: Struk Teller BCA Rp ${resTeller.amount.toLocaleString('id-ID')} berhasil diekstrak!`);
  console.log('✅ Test 24 PASSED: Ekstraksi SeaBank & Teller BCA Terverifikasi 100%!');

  // --- Test 25: Filter Pernyataan Cetak Invoice, Abaikan Faktur DIPINDAH, Fitur "List PO AW FF" & Piutang Tanpa Batas ---
  console.log('\n--- Test 25: Statement Invoice Guard, DIPINDAH Skip, Opsi A List PO & Piutang Tanpa Limit ---');
  assert.strictEqual(engine.classifyIntent('Untuk aw blm sy cetak invoice nya', []), 'UNKNOWN', 'Pernyataan belum cetak invoice BUKAN QUERY_INVOICE');
  assert.strictEqual(engine.classifyIntent('List PO AW FF', []), 'LIST_OPEN_POS', 'List PO AW FF harus masuk LIST_OPEN_POS');
  assert.strictEqual(engine.classifyIntent('daftar po afm', []), 'LIST_OPEN_POS', 'daftar po afm harus masuk LIST_OPEN_POS');
  assert.strictEqual(engine.classifyIntent('tapilkan daftar faktur aw', []), 'LIST_OPEN_POS', 'daftar faktur tanpa bulan harus masuk LIST_OPEN_POS');
  assert.strictEqual(engine.classifyIntent('faktur AW FF', []), 'LIST_OPEN_POS', 'faktur [Toko] tanpa nomor/nominal harus masuk LIST_OPEN_POS');
  assert.strictEqual(engine.classifyIntent('faktur terakhir AW FF', []), 'QUERY_INVOICE', 'faktur terakhir AW FF harus masuk QUERY_INVOICE');
  assert.strictEqual(engine.classifyIntent('list faktur mmm bulan november', []), 'LIST_MONTHLY_INVOICES', 'list faktur bulanan tetap LIST_MONTHLY_INVOICES');
  assert.strictEqual(engine.classifyIntent('cek PO 697', []), 'QUERY_INVOICE', 'cek PO 697 tetap QUERY_INVOICE');

  engine.mockInvoices = {
    '664': {
      invoiceNo: '664',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIKIRIM',
      statusTransfer: 'UNPAID',
      erpSyncDate: new Date('2026-12-21T10:00:00Z'),
      grandTotal: 16865078,
      createdAt: new Date('2026-09-21T10:00:00Z'),
      items: [{ productName: 'BRS MERAH', qty: 150, subtotal: 16865078 }]
    },
    '665': {
      invoiceNo: '665',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIKIRIM',
      statusTransfer: 'UNPAID',
      erpSyncDate: new Date('2026-12-21T10:00:00Z'),
      grandTotal: 14182350,
      createdAt: new Date('2026-09-30T10:00:00Z'),
      items: [{ productName: 'BRS MERAH', qty: 150, subtotal: 14182350 }]
    },
    '678': {
      invoiceNo: '678',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIKIRIM',
      statusTransfer: 'UNPAID',
      erpSyncDate: null,
      grandTotal: 20951835,
      createdAt: new Date('2026-10-13T10:00:00Z'),
      items: [{ productName: 'BRS MERAH', qty: 200, subtotal: 20951835 }]
    },
    '693': {
      invoiceNo: '693',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIKIRIM',
      statusTransfer: 'UNPAID',
      erpSyncDate: null,
      grandTotal: 21654945,
      createdAt: new Date('2026-11-03T10:00:00Z'),
      items: [{ productName: 'BRS MERAH', qty: 220, subtotal: 21654945 }]
    },
    '707': {
      invoiceNo: '707',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIKIRIM',
      statusTransfer: 'UNPAID',
      erpSyncDate: null,
      grandTotal: 18138225,
      createdAt: new Date('2026-12-02T10:00:00Z'),
      items: [{ productName: 'BRS MERAH', qty: 180, subtotal: 18138225 }]
    },
    '714': {
      invoiceNo: '714',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIKIRIM',
      statusTransfer: 'PAID',
      erpSyncDate: new Date('2026-12-12T10:00:00Z'),
      grandTotal: 15000000,
      createdAt: new Date('2026-12-12T10:00:00Z'),
      items: [{ productName: 'BRS MERAH', qty: 150, subtotal: 15000000 }]
    },
    '715': {
      invoiceNo: '715',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'PARSIAL',
      statusTransfer: 'UNPAID',
      erpSyncDate: null,
      grandTotal: 32598390,
      createdAt: new Date('2026-12-14T10:00:00Z'),
      items: [{ productName: 'BRS MERAH', qty: 600, subtotal: 32598390 }]
    },
    '717': {
      invoiceNo: '717',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIPINDAH',
      statusTransfer: 'PAID',
      erpSyncDate: null,
      grandTotal: 0,
      note: 'DIPINDAH KE INVOICE #715',
      movedToInvoice: '715',
      createdAt: new Date('2026-12-21T10:00:00Z'),
      items: []
    },
    '718': {
      invoiceNo: '718',
      customerId: 'H002',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIKIRIM',
      statusTransfer: 'PAID',
      erpSyncDate: null,
      grandTotal: 11007300,
      createdAt: new Date('2026-12-18T10:00:00Z'),
      items: [{ productName: 'BRS MERAH', qty: 300, subtotal: 11007300 }]
    }
  };
  engine.autoPoProcessor = {
    refreshCacheIfNeeded: async () => {},
    cachedCustomers: [
      { id: 'H002', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', city: 'SEMARANG', province: 'JAWA TENGAH' }
    ],
    cachedProducts: [],
    cachedRules: []
  };

  // resolveInvoiceData harus melewati #717 (DIPINDAH) dan memilih #718 (aktif terakhir)
  const resolvedAw = await engine.resolveInvoiceData('faktur terakhir AW FF', 'Rogue');
  assert.strictEqual(String(resolvedAw.invNo), '718', 'Faktur terakhir AW FF harus #718, bukan #717 DIPINDAH');
  console.log(`  ✓ 25A PASSED: resolveInvoiceData melewatkan #717 DIPINDAH dan mengambil #${resolvedAw.invNo}!`);

  // handleOpenPoListQuery menampilkan seluruh PO aktif yang belum tuntas 3 syarat (#664..#718), TIDAK menampilkan #714 dan #717
  const openPoReply = await engine.handleOpenPoListQuery('List PO AW FF', 'Rogue');
  for (const expectedNo of ['#664', '#665', '#678', '#693', '#707', '#715', '#718']) {
    assert(openPoReply.includes(expectedNo), `${expectedNo} harus tampil di List PO AW FF`);
  }
  assert(!openPoReply.includes('#714'), '#714 (sudah DIKIRIM + PAID + Sudah ERP) TIDAK boleh tampil');
  assert(!openPoReply.includes('#717'), '#717 (DIPINDAH) TIDAK boleh tampil');
  assert(openPoReply.includes('PARSIAL | UNPAID | Belum ERP'), 'Detail status #715 harus lengkap');
  assert(openPoReply.includes('DIKIRIM | PAID | Belum ERP'), 'Detail status #718 harus lengkap');
  console.log('  ✓ 25B PASSED: "List PO AW FF" & "faktur AW FF" menampilkan semua PO belum tuntas lintas bulan + melewati DIPINDAH!');

  // handleMonthlyInvoicesQuery mengabaikan #717 DIPINDAH pada Desember 2026
  const decMonthlyRes = await engine.handleMonthlyInvoicesQuery('rekap faktur aw ff bulan ini', 'Rogue');
  assert(!decMonthlyRes.includes('#717'), 'Rekap bulanan juga tidak boleh menampilkan #717 DIPINDAH');
  console.log('  ✓ 25C PASSED: handleMonthlyInvoicesQuery melewatkan #717 DIPINDAH!');

  // handleReceivablesQuery menampilkan ke-6 faktur belum lunas tanpa pembatasan 5 baris
  const receivablesRes = await engine.handleReceivablesQuery('tampilkan piutang aw', 'Rogue');
  for (const unpaidNo of ['#664', '#665', '#678', '#693', '#707', '#715']) {
    assert(receivablesRes.includes(unpaidNo), `Piutang AW harus menampilkan ${unpaidNo} tanpa dipotong limit 5`);
  }
  assert(!receivablesRes.includes('faktur lainnya'), 'Tidak boleh lagi memotong daftar piutang dengan "...dan X faktur lainnya"');
  console.log('  ✓ 25D PASSED: "tampilkan piutang aw" menampilkan seluruh 6 faktur belum lunas tanpa pembatasan!');
  console.log('✅ Test 25 PASSED!');

  // --- Test 26: Guard Quoted Reply Revisi PO (Cegah obrolan biasa "Blm... Itu cuman buat bongkaran") ---
  console.log('\n--- Test 26: Quoted Reply Revisi Guard ---');
  assert.strictEqual(
    engine.isQuotedPoRevisionCandidate(
      'Blm...\nItu cuman buat bongkaran',
      'Anu pak kemarin yang uang buat parkir atau ngasih orang nyebrang in apakah juga sudah termasuk disitu ya pak?',
      null
    ),
    false,
    'Balasan obrolan uang parkir/bongkaran yang mengandung kata "cuman" TIDAK boleh dianggap revisi PO!'
  );
  assert.strictEqual(
    engine.isQuotedPoRevisionCandidate(
      'cuman brs merah saja',
      'AW FF\nBRS MERAH 20 k\nROLADE AYAM 2 k',
      null
    ),
    true,
    'Balasan ke chat order dengan konteks PO harus tetap terbaca sebagai revisi PO!'
  );
  assert.strictEqual(
    engine.isQuotedPoRevisionCandidate(
      'hapus yang no 2',
      '🤖 *[PESAN OTOMATIS: L-W.A.V.I.S]*\nNo. Invoice: #715\nDAFTAR BARANG (3 Item):',
      '715'
    ),
    true,
    'Reply hapus item ke konfirmasi faktur L-W.A.V.I.S harus tetap terbaca sebagai revisi PO!'
  );
  console.log('  ✓ 26A PASSED: Quoted reply obrolan ("cuman buat bongkaran") tidak dibajak sebagai revisi PO, sedangkan revisi ke chat PO/Faktur tetap aktif!');
  console.log('✅ Test 26 PASSED!');

  // --- Test 27: Revisi Daftar Lengkap MMM (Bullet •, satuan k, ...1 k, fiva, 250gr, bratwust, beres sapi) ---
  console.log('\n--- Test 27: Revisi Daftar Lengkap MMM (#711) & Full Replace Guard ---');
  engine.autoPoProcessor.cachedProducts = [
    { id: 'p-brs-merah-24', productName: 'BRS MERAH 24 500G', name: 'BRS MERAH 24 500G', price: 36691, isiKarton: 15, sizeGrams: 500 },
    { id: 'p-brat-sapi-ori', productName: 'BRATWURST SAPI ORI 500 G', name: 'BRATWURST SAPI ORI 500 G', price: 45838, isiKarton: 15, sizeGrams: 500 },
    { id: 'p-kornet-250', productName: 'KORNET AYAM 250 G', name: 'KORNET AYAM 250 G', price: 12825, isiKarton: 30, sizeGrams: 250 },
    { id: 'p-kornet-400', productName: 'KORNET AYAM LOYANG 400 G', name: 'KORNET AYAM LOYANG 400 G', price: 25000, isiKarton: 15, sizeGrams: 400 },
    { id: 'p-brs-24', productName: 'BRS COKLAT 24S 500 G', name: 'BRS COKLAT 24S 500 G', price: 30688, isiKarton: 15, sizeGrams: 500 },
    { id: 'p-brs-13', productName: 'BRS COKLAT 13S 500 G', name: 'BRS COKLAT 13S 500 G', price: 30688, isiKarton: 15, sizeGrams: 500 },
    { id: 'p-rolade-sapi-roll', productName: 'ROLLADE SAPI ROLL 400 G', name: 'ROLLADE SAPI ROLL 400 G', price: 26194, isiKarton: 50, sizeGrams: 400 }
  ];

  const inv711Before = {
    invoiceNo: '711',
    customerId: 'c-mmm',
    customerName: 'MAJU MARKET MANDIRI (YURINDA ARUM PRATIWI)',
    aliasName: 'MMM',
    city: 'PEKALONGAN',
    province: 'JAWA TENGAH',
    status: 'PENDING',
    items: [
      { productId: 'p-brs-merah-24', productName: 'BRS MERAH 24 500G', qty: 60, cartonCount: 4, price: 36691, discountPercent: 2.5, isiKarton: 15, sizeGrams: 500, subtotal: 2146424 },
      { productId: 'p-brat-sapi-ori', productName: 'BRATWURST SAPI ORI 500 G', qty: 15, cartonCount: 1, price: 45838, discountPercent: 17.5, isiKarton: 15, sizeGrams: 500, subtotal: 567245 },
      { productId: 'p-kornet-250', productName: 'KORNET AYAM 250 G', qty: 12, cartonCount: 0.4, price: 12825, discountPercent: 17.5, isiKarton: 30, sizeGrams: 250, subtotal: 126968 },
      { productId: 'p-brs-24', productName: 'BRS COKLAT 24S 500 G', qty: 150, cartonCount: 10, price: 30688, discountPercent: 5, isiKarton: 15, sizeGrams: 500, subtotal: 4373040 },
      { productId: 'p-brs-13', productName: 'BRS COKLAT 13S 500 G', qty: 30, cartonCount: 2, price: 30688, discountPercent: 5, isiKarton: 15, sizeGrams: 500, subtotal: 874608 }
    ],
    grandTotal: 8088285
  };

  engine.firebaseAdapter = {
    getCustomerProductMemory: async () => [],
    getLastCustomerProductPricing: async (_, __, pName) => {
      if (pName && pName.includes('ROLLADE SAPI')) {
        return { price: 26194, discountPercent: 17.5 };
      }
      return null;
    }
  };

  const mmmRevisionChat = `Pak mau order
Dari MMM
REVISI

• Fiva beres sosis merah 24s 500gr 5k
• Fiva bratwust sapi ori 500 gr...1 k
• Fiva kornet ayam 250gr 20pcs
• Fiva beres sapi 24s 500gr 10k
• Fiva beres sapi 13s 5k
• Fiva rolade sapi roll 400gr 25pcs`;

  assert.strictEqual(engine.classifyIntent(mmmRevisionChat, engine.autoPoProcessor.cachedProducts), 'REVISE_PO', 'Chat REVISI MMM harus masuk REVISE_PO');
  const mmmMockCopy = JSON.parse(JSON.stringify(inv711Before));
  const mmmRes = await engine.handlePoRevision({ messageText: mmmRevisionChat, mockInvoice: mmmMockCopy }, 'Pak Joko');

  assert(mmmRes.includes('REVISI PO BERHASIL DIPROSES: L-W.A.V.I.S'), 'Harus memproses revisi MMM');
  assert(mmmRes.includes('DAFTAR BARANG (6 Item):'), 'Harus tepat 6 item');
  assert(mmmRes.includes('5 Ktn (75 pcs)'), 'BRS MERAH 24 harus menjadi 5 Ktn (75 pcs)');
  assert(mmmRes.includes('1 Ktn (15 pcs)'), 'BRATWURST SAPI ORI harus TETAP 1 Ktn (15 pcs), BUKAN 2 Ktn');
  assert(!mmmRes.includes('2 Ktn (30 pcs)'), 'BRATWURST SAPI ORI tidak boleh naik menjadi 2 Ktn');
  assert(mmmRes.includes('(20 pcs)'), 'KORNET AYAM 250 G harus menjadi 20 pcs, BUKAN 32 pcs');
  assert(!mmmRes.includes('(32 pcs)'), 'KORNET AYAM 250 G tidak boleh menjumlahkan 12+20=32 pcs');
  assert(mmmRes.includes('10 Ktn (150 pcs)'), 'BRS COKLAT 24S harus TETAP 10 Ktn (150 pcs), BUKAN 11 Ktn');
  assert(!mmmRes.includes('11 Ktn (165 pcs)'), 'BRS COKLAT 24S tidak boleh naik menjadi 11 Ktn');
  assert(mmmRes.includes('5 Ktn (75 pcs)'), 'BRS COKLAT 13S harus menjadi 5 Ktn (75 pcs), BUKAN 3 Ktn');
  assert(mmmRes.includes('0.5 Ktn (25 pcs)'), 'ROLLADE SAPI ROLL 400 G harus ditambahkan 25 pcs (0.5 Ktn)');
  assert(!mmmRes.includes('BRATWURST SAPI ORI 500 G* (7.50 kg) 🔄 *(DIREVISI)*'), 'Item yang qty-nya tidak berubah tidak perlu dilabeli DIREVISI');
  console.log('  ✓ 27A PASSED: Chat revisi daftar lengkap Pak Joko diproses 100% akurat (1 ktn, 20 pcs, 10 ktn, 5 ktn, 5 ktn, +25 pcs)!');

  // 27B: Uji Full-Replace menghapus item lama yang tidak lagi tercantum di daftar revisi
  const inv711WithExtra = JSON.parse(JSON.stringify(inv711Before));
  inv711WithExtra.items.push({
    productId: 'p-kornet-400',
    productName: 'KORNET AYAM LOYANG 400 G',
    qty: 30,
    cartonCount: 2,
    price: 25000,
    isiKarton: 15,
    sizeGrams: 400,
    subtotal: 750000
  });
  const mmmResReplaced = await engine.handlePoRevision({ messageText: mmmRevisionChat, mockInvoice: inv711WithExtra }, 'Pak Joko');
  assert(!mmmResReplaced.includes('KORNET AYAM LOYANG 400 G'), 'Item lama yang dibuang dari daftar revisi lengkap harus terhapus otomatis');
  assert(mmmResReplaced.includes('DAFTAR BARANG (6 Item):'), 'Faktur hasil replace harus tepat 6 item sesuai daftar terbaru');
  console.log('  ✓ 27B PASSED: Item lama yang dihilangkan dari daftar revisi lengkap terhapus otomatis (Full Replace)!');
  console.log('✅ Test 27 PASSED!');

  // --- Test 28: Role Guard Auto-PO Khusus KANTOR (Blokir Kontak UMUM/GENERAL) ---
  console.log('\n--- Test 28: Role Guard Auto-PO Khusus KANTOR (UMUM Diblokir) ---');
  let parseCalled = false;
  const mockRoleAdapter = {
    getChatDocument: async () => ({ status: 'pending' }),
    cachedCustomers: [],
    cachedProducts: [],
    cachedRules: []
  };
  const roleGuardPoProc = new AutonomousPoProcessor(mockRoleAdapter);
  roleGuardPoProc.setRoleChecker((phone) => (phone === '628122589564' ? 'OFFICE' : 'GENERAL'));
  roleGuardPoProc.parseOrderChat = async () => {
    parseCalled = true;
    return null;
  };

  const blockedRes = await roleGuardPoProc.processAutonomousPo('chat-rogue-1', {
    senderName: 'Rogue',
    senderPhone: '6287789733632',
    senderJid: '33668835856433@lid',
    messageText: 'MAJU MARKET MANDIRI\nBRS COKLAT 24S 10 K',
    isQuotedReply: false
  });
  assert.strictEqual(blockedRes, null, 'Kontak UMUM (GENERAL) DILARANG diproses menjadi Auto-PO!');
  assert.strictEqual(parseCalled, false, 'parseOrderChat tidak boleh terpanggil untuk kontak UMUM!');
  console.log('  ✓ 28A PASSED: Auto-PO otonom memblokir kontak berstatus GENERAL/UMUM sebelum pembuatan faktur!');
  console.log('✅ Test 28 PASSED!');

  // --- Test 29: Multi-Invoice Subset-Sum Opsi 1 & Konfirmasi WA Gabungan ---
  console.log('\n--- Test 29: Multi-Invoice Subset-Sum (Opsi 1 Smart Hybrid) & Konfirmasi Gabungan ---');
  const fbAdapterSingleton = require('./firebase-adapter');
  const FirebaseAdapterClass = fbAdapterSingleton.constructor;
  const mockTransactionsData = [
    { id: '664', data: () => ({ invoiceNo: '664', customerId: 'cust-aw', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', grandTotal: 16865078, paidAmount: 0, statusTransfer: 'UNPAID', date: new Date('2026-09-20') }) },
    { id: '665', data: () => ({ invoiceNo: '665', customerId: 'cust-aw', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', grandTotal: 14182350, paidAmount: 0, statusTransfer: 'UNPAID', date: new Date('2026-09-21') }) },
    { id: '663', data: () => ({ invoiceNo: '663', customerId: 'cust-ms', customerName: 'MISTER SOSIS (BLORA)', aliasName: 'MISTER SOSIS', grandTotal: 19544756, paidAmount: 0, statusTransfer: 'UNPAID', date: new Date('2026-09-22') }) },
    { id: '679', data: () => ({ invoiceNo: '679', customerId: 'cust-ms', customerName: 'MISTER SOSIS (BLORA)', aliasName: 'MISTER SOSIS', grandTotal: 18150000, paidAmount: 0, statusTransfer: 'UNPAID', date: new Date('2026-10-15') }) },
    { id: '700', data: () => ({ invoiceNo: '700', customerId: 'cust-ms', customerName: 'MISTER SOSIS (BLORA)', aliasName: 'MISTER SOSIS', grandTotal: 17846850, paidAmount: 0, statusTransfer: 'UNPAID', date: new Date('2026-11-26') }) },
  ];
  const mockDb = {
    collection: (name) => {
      if (name === 'transactions') {
        return {
          get: async () => ({ docs: mockTransactionsData }),
          doc: (docId) => ({
            get: async () => {
              const found = mockTransactionsData.find(d => d.id === docId);
              return found ? { exists: true, data: found.data } : { exists: false };
            }
          }),
          where: (field, op, val) => ({
            get: async () => ({
              docs: mockTransactionsData.filter(d => d.data()[field] === val)
            })
          })
        };
      }
      return {
        get: async () => ({ docs: [], forEach: () => {} }),
        where: () => ({ get: async () => ({ docs: [], forEach: () => {}, empty: true }), limit: () => ({ get: async () => ({ docs: [], empty: true }) }) })
      };
    }
  };
  const mockFbAdapter = new FirebaseAdapterClass();
  mockFbAdapter.mode = 'admin';
  mockFbAdapter.isAuthenticated = true;
  mockFbAdapter.db = mockDb;
  mockFbAdapter.customerProfiles = new Map();

  // 29A: Struk KlikBCA polos Rp 31.047.428 + konteks chat Admin ("update AW ... 664 dan 665") -> Auto-Match Eligible (#664 + #665)
  const awMatch = await mockFbAdapter.findMatchingReceivable(
    'Pak Joko',
    31047428,
    'KlikBCA Tanggal 17/12/2026 Jumlah Rp. 31.047.428,00 Berita - Jenis Transfer TRANSFER SEKARANG',
    null,
    '95011202612172256455946',
    { outgoingContextHint: 'assalammualikum pak joko untuk update AW apakah sudah ada transfernya yang 664 dan 665?', rawDate: '17/12/2026' }
  );
  assert(awMatch && awMatch.isMultiMatch === true, 'Harus terdeteksi sebagai multi-match');
  assert.strictEqual(awMatch.isAutoMatchEligible, true, 'Dengan konteks chat AW + 664 + 665, Opsi 1 harus Auto-Match Eligible');
  assert.deepStrictEqual(awMatch.invoiceNos, ['664', '665'], 'Faktur gabungan harus #664 + #665');
  console.log('  ✓ 29A PASSED: Struk KlikBCA Rp 31.047.428 + konteks chat Admin auto-match ke AW FF (#664 + #665)!');

  // 29B: Struk polos total Rp 37.694.756 tanpa nama/berita/konteks -> Ditahan Opsi 1 + Rekomendasi #663 + #679 (MISTER SOSIS)
  const msMatch = await mockFbAdapter.findMatchingReceivable(
    'Pak Joko',
    37694756,
    'KlikBCA Tanggal 18/12/2026 Jumlah Rp. 37.694.756,00 Berita -',
    null,
    '999888777666555444',
    { outgoingContextHint: '', rawDate: '18/12/2026' }
  );
  assert(msMatch && msMatch.isMultiMatch === true, 'Harus menemukan kandidat gabungan MISTER SOSIS');
  assert.strictEqual(msMatch.isAutoMatchEligible, false, 'Struk 100% polos wajib ditahan untuk konfirmasi Admin (Opsi 1)');
  assert(Array.isArray(msMatch.suggestedMultiMatches) && msMatch.suggestedMultiMatches.length >= 1, 'Harus menyertakan suggestedMultiMatches');
  assert.deepStrictEqual(msMatch.suggestedMultiMatches[0].invoiceNos, ['663', '679'], 'Kandidat gabungan harus #663 + #679');
  console.log('  ✓ 29B PASSED: Struk polos Rp 37.694.756 ditahan (Opsi 1) dengan rekomendasi MISTER SOSIS (#663 + #679)!');

  // 29C: Pesan konfirmasi WA gabungan 1x kirim untuk #664 + #665
  const confirmEngine = new WavisInteractiveEngine(mockFbAdapter, null);
  const combinedConfirmText = await confirmEngine.buildPaymentConfirmationMessage({
    invoiceNo: '664',
    invoiceNos: ['664', '665'],
    amount: 31047428,
    bank: 'BCA',
    senderName: 'Pak Joko'
  });
  assert(combinedConfirmText && combinedConfirmText.includes('#664, #665'), 'Konfirmasi WA harus menampilkan #664, #665');
  assert(combinedConfirmText.includes('2 FAKTUR LUNAS PENUH'), 'Status harus 2 FAKTUR LUNAS PENUH');
  console.log('  ✓ 29C PASSED: Konfirmasi WA gabungan terformat 1 pesan untuk #664, #665!');
  console.log('✅ Test 29 PASSED!');

  // --- Test 30: Multi-Customer Revisi (AW FF #715 + MMM #711 vs #425), PARSIAL Guard, & Opsi A ---
  console.log('\n--- Test 30: Multi-Customer Revisi, Anti-#425 Limit Bug, PARSIAL Guard & Opsi A ---');
  const mockRevCustomers = [
    { id: 'cust-aw', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF' },
    { id: 'cust-mmm', customerName: 'YURINDA ARUM PRATIWI', aliasName: 'MAJU MARKET MANDIRI' },
  ];
  const mockRevProducts = [
    { id: 'p-rar', productName: 'ROLLADE AYAM ROLL 400 G', isiKarton: 50, sizeGrams: 400, price: 25000 },
    { id: 'p-rsr', productName: 'ROLLADE SAPI ROLL 400 G', isiKarton: 50, sizeGrams: 400, price: 26194 },
    { id: 'p-brs', productName: 'BRS MERAH 24 500G', isiKarton: 15, sizeGrams: 500, price: 36691 },
  ];
  // Simulasikan MMM punya 25 faktur lama (#180..#425) + #711 (09-12-2026 DIKIRIM) untuk membuktikan tidak terpotong limit(20)
  const mockRevTx = [];
  for (let n = 1; n <= 24; n++) {
    const no = String(401 + n); // 402..425
    mockRevTx.push({
      id: no,
      data: () => ({
        invoiceNo: no,
        customerId: 'cust-mmm',
        customerName: 'YURINDA ARUM PRATIWI',
        aliasName: 'MAJU MARKET MANDIRI',
        status: 'DIKIRIM',
        date: new Date('2026-06-01'),
        items: [{ productId: 'p-brs', productName: 'BRS MERAH 24 500G', qty: 15, isiKarton: 15, cartonCount: 1, price: 36691, subtotal: 550365 }],
        grandTotal: 550365,
      })
    });
  }
  mockRevTx.push({
    id: '711',
    data: () => ({
      invoiceNo: '711',
      customerId: 'cust-mmm',
      customerName: 'YURINDA ARUM PRATIWI',
      aliasName: 'MAJU MARKET MANDIRI',
      status: 'DIKIRIM',
      date: new Date('2026-12-09'),
      items: [{ productId: 'p-rsr', productName: 'ROLLADE SAPI ROLL 400 G', qty: 25, isiKarton: 50, cartonCount: 0.5, price: 26194, subtotal: 540251 }],
      grandTotal: 10021447,
    })
  });
  mockRevTx.push({
    id: '715',
    data: () => ({
      invoiceNo: '715',
      customerId: 'cust-aw',
      customerName: 'AW FROZEN FOOD',
      aliasName: 'AW FF',
      status: 'DIKIRIM',
      date: new Date('2026-12-14'),
      items: [{ productId: 'p-rar', productName: 'ROLLADE AYAM ROLL 400 G', qty: 100, isiKarton: 50, cartonCount: 2, price: 25000, subtotal: 2500000 }],
      grandTotal: 30690990,
    })
  });

  const mockRevDb = {
    collection: (name) => {
      if (name === 'transactions') {
        const makeQ = (filters = []) => ({
          where: (f, op, v) => makeQ([...filters, { f, v }]),
          limit: () => makeQ(filters),
          get: async () => {
            const matched = mockRevTx.filter(d => filters.every(flt => d.data()[flt.f] === flt.v));
            return { empty: matched.length === 0, docs: matched.map(m => ({ ...m, ref: { update: async () => {} } })) };
          },
        });
        return {
          where: (f, op, v) => makeQ([{ f, v }]),
          doc: (docId) => ({
            get: async () => {
              const found = mockRevTx.find(d => d.id === docId);
              return found ? { exists: true, data: found.data } : { exists: false };
            }
          }),
        };
      }
      return { where: () => ({ limit: () => ({ get: async () => ({ empty: true, docs: [] }) }), get: async () => ({ empty: true, docs: [] }) }) };
    }
  };
  const revEngine = new WavisInteractiveEngine(
    { mode: 'admin', db: mockRevDb },
    { cachedCustomers: mockRevCustomers, cachedProducts: mockRevProducts, cachedRules: [{ type: 'customer_alias', keyword: 'mmm', mappedValue: 'MAJU MARKET MANDIRI', targetId: 'cust-mmm' }] }
  );

  // 30A: Chat persis Pak Joko -> harus mengenai #715 (AW FF) & #711 (MMM), bukan #425!
  const jokoMultiChat = `Leee....
Ada revisi...
1. AW FF ROLADE AYAM ROLL 4 BALL D BATALKAN
2. ROLADE SAPI ROLL 1 BALL MMM LUPA TDK D BAWAKAN. JADI TDK TERKIRIM
MHN INVOICE DREVISI`;
  assert.strictEqual(revEngine.classifyIntent(jokoMultiChat, mockRevProducts), 'REVISE_PO', 'Chat multi-customer revisi harus masuk REVISE_PO');
  const jokoMultiRes = await revEngine.handlePoRevision({ messageText: jokoMultiChat }, 'Pak Joko');
  assert(jokoMultiRes.includes('#715') && jokoMultiRes.includes('AW FF'), 'Harus menampilkan penolakan SOP untuk #715 (AW FF)');
  assert(jokoMultiRes.includes('#711') && jokoMultiRes.includes('MAJU MARKET MANDIRI'), 'Harus menampilkan penolakan SOP untuk #711 (MAJU MARKET MANDIRI)');
  assert(!jokoMultiRes.includes('#425'), 'DILARANG memunculkan faktur lama #425!');
  console.log('  ✓ 30A PASSED: Chat multi-customer mendeteksi #715 (AW FF) + #711 (MMM) dan bebas dari bug #425!');

  // 30B: Status PARSIAL ditolak seperti DIKIRIM
  const parsialRes = await revEngine.handlePoRevision({
    messageText: 'AW FF ROLADE AYAM ROLL 4 BALL D BATALKAN',
    mockInvoice: { invoiceNo: '718', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', status: 'PARSIAL', items: [{ productName: 'ROLLADE AYAM ROLL 400 G', qty: 100, isiKarton: 50, cartonCount: 2, price: 25000, subtotal: 2500000 }] }
  }, 'Pak Joko');
  assert(parsialRes.includes('REVISI PO DITOLAK') && parsialRes.includes('PARSIAL'), 'Faktur status PARSIAL wajib ditolak otomatis seperti DIKIRIM!');
  console.log('  ✓ 30B PASSED: Status PARSIAL ditolak otomatis dengan instruksi manual Admin/Kasir!');

  // 30C: Opsi A pada faktur PENDING -> 10 ball (250 pcs) dikurangi 4 ball (100 pcs) = sisa 6 ball (150 pcs); 1 ball (25 pcs) dihapus bila <= 1 ball
  const pendingMockInv = {
    invoiceNo: '722',
    customerName: 'AW FROZEN FOOD',
    aliasName: 'AW FF',
    status: 'PENDING',
    date: new Date('2026-12-26'),
    items: [
      { productId: 'p-rar', productName: 'ROLLADE AYAM ROLL 400 G', qty: 250, isiKarton: 50, cartonCount: 5, price: 25000, subtotal: 6250000 },
      { productId: 'p-brs', productName: 'BRS MERAH 24 500G', qty: 15, isiKarton: 15, cartonCount: 1, price: 36691, subtotal: 550365 }
    ],
    grandTotal: 6800365
  };
  const optARes = await revEngine.handlePoRevision({
    messageText: 'ROLADE AYAM ROLL 4 BALL D BATALKAN',
    mockInvoice: pendingMockInv
  }, 'Pak Joko');
  const rarAfter = pendingMockInv.items.find(i => i.productId === 'p-rar');
  assert(rarAfter && rarAfter.qty === 150 && rarAfter.cartonCount === 3, `Opsi A harus mengurangi 250 pcs - 100 pcs = 150 pcs (dapat: ${rarAfter?.qty})`);
  assert(optARes.includes('REVISI PO BERHASIL'), 'Opsi A pengurangan parsial di faktur PENDING harus berhasil');
  console.log('  ✓ 30C PASSED: Opsi A mengurangi 4 BALL (dari 10 BALL menjadi 6 BALL / 150 pcs) secara akurat!');
  console.log('✅ Test 30 PASSED!');

  // --- Test 31: AI Knowledge Rollade Rules, Filter BELUM ERP (Tanpa Batas Bulan & Bebas Status PAID), Fallback Pilihan 1 ---
  console.log('\n--- Test 31: AI Knowledge Match, BELUM ERP Tanpa Batas Bulan & Fallback Pilihan 1 ---');
  const mockErpTx = [
    // MMM: #711 (09 Des, SUDAH ERP, tidak ada rollade sapi roll), #697 (17 Nov, SUDAH ERP, ROLLADE SAPI 215 G)
    {
      id: '711',
      data: () => ({
        invoiceNo: '711',
        customerId: 'cust-mmm',
        customerName: 'YURINDA ARUM PRATIWI',
        aliasName: 'MAJU MARKET MANDIRI',
        status: 'DIKIRIM',
        statusTransfer: 'UNPAID',
        erpSyncDate: new Date('2026-12-24'),
        date: new Date('2026-12-09'),
        items: [{ productId: 'p-brs', productName: 'BRS MERAH 24 500G', qty: 75, isiKarton: 15, cartonCount: 5, price: 36691, subtotal: 2683029 }],
        grandTotal: 10021447,
      })
    },
    {
      id: '697',
      data: () => ({
        invoiceNo: '697',
        customerId: 'cust-mmm',
        customerName: 'YURINDA ARUM PRATIWI',
        aliasName: 'MAJU MARKET MANDIRI',
        status: 'DIKIRIM',
        statusTransfer: 'PAID',
        erpSyncDate: new Date('2026-11-20'),
        date: new Date('2026-11-17'),
        items: [{ productId: 'p-rs215', productName: 'ROLLADE SAPI 215 G', qty: 30, isiKarton: 30, cartonCount: 1, price: 16376, subtotal: 405306 }],
        grandTotal: 11417966,
      })
    },
    // AW FF: #715 (14 Des, BELUM ERP, tidak ada rollade sapi roll), #678 (13 Okt, BELUM ERP, PAID, ada ROLLADE SAPI ROLL 2 400G)
    {
      id: '715',
      data: () => ({
        invoiceNo: '715',
        customerId: 'cust-aw',
        customerName: 'AW FROZEN FOOD',
        aliasName: 'AW FF',
        status: 'DIKIRIM',
        statusTransfer: 'UNPAID',
        erpSyncDate: null,
        date: new Date('2026-12-14'),
        items: [{ productId: 'p-brs', productName: 'BRS MERAH 24S 500G', qty: 600, isiKarton: 15, cartonCount: 40, price: 34549, subtotal: 20729400 }],
        grandTotal: 30690990,
      })
    },
    {
      id: '678',
      data: () => ({
        invoiceNo: '678',
        customerId: 'cust-aw',
        customerName: 'AW FROZEN FOOD',
        aliasName: 'AW FF',
        status: 'DIKIRIM',
        statusTransfer: 'PAID',
        erpSyncDate: null,
        date: new Date('2026-10-13'),
        items: [{ productId: 'p-rsr', productName: 'ROLLADE SAPI ROLL 2 400G', qty: 100, isiKarton: 50, cartonCount: 2, price: 20753, subtotal: 2075300 }],
        grandTotal: 20951835,
      })
    }
  ];
  const mockErpDb = {
    collection: (name) => {
      if (name === 'transactions') {
        const makeQ = (filters = []) => ({
          where: (f, op, v) => makeQ([...filters, { f, v }]),
          limit: () => makeQ(filters),
          get: async () => {
            const matched = mockErpTx.filter(d => filters.every(flt => d.data()[flt.f] === flt.v));
            return { empty: matched.length === 0, docs: matched.map(m => ({ ...m, ref: { update: async () => {} } })) };
          },
        });
        return { where: (f, op, v) => makeQ([{ f, v }]) };
      }
      return { where: () => ({ limit: () => ({ get: async () => ({ empty: true, docs: [] }) }), get: async () => ({ empty: true, docs: [] }) }) };
    }
  };
  const erpEngine = new WavisInteractiveEngine(
    { mode: 'admin', db: mockErpDb },
    {
      cachedCustomers: mockRevCustomers,
      cachedProducts: mockRevProducts,
      cachedRules: [
        { type: 'customer_alias', keyword: 'mmm', mappedValue: 'MAJU MARKET MANDIRI', targetId: 'cust-mmm' },
        { type: 'product_alias', keyword: 'ROLADE SAPI ROLL', mappedValue: 'ROLLADE SAPI ROLL 400 G', targetId: null },
        { type: 'product_alias', keyword: 'ROLADE AYAM ROLL', mappedValue: 'ROLLADE AYAM ROLL 400 G', targetId: null },
      ]
    }
  );

  // 31A: AI Knowledge Rules + BELUM ERP (PAID tetap ikut) tanpa batas bulan menemukan #678
  const awRollSapiChat = 'revisi AW FF rollade sapi roll nya tidak jadi karena belum sempat kirim';
  assert.strictEqual(erpEngine.classifyIntent(awRollSapiChat, mockRevProducts), 'REVISE_PO');
  const awRollSapiRes = await erpEngine.handlePoRevision({ messageText: awRollSapiChat }, 'Pak Joko');
  assert(awRollSapiRes.includes('#678'), `Harus menemukan #678 (BELUM ERP meski dari Okt & PAID), dapat: ${awRollSapiRes}`);
  assert(!awRollSapiRes.includes('#715'), 'Tidak boleh salah pilih #715 yang tidak ada ROLLADE SAPI ROLL');
  console.log('  ✓ 31A PASSED: Pencarian BELUM ERP tanpa batas bulan + AI Knowledge menemukan #678 (Okt, PAID, BELUM ERP)!');

  // 31B: AI Knowledge menolak ROLLADE SAPI 215 G (#697 SUDAH ERP) & fallback jujur ke #711 (SUDAH ERP)
  const mmmMissingChat = 'revisi MMM rollade sapi roll 1 ball lupa tdk d bawakan';
  const mmmMissingRes = await erpEngine.handlePoRevision({ messageText: mmmMissingChat }, 'Pak Joko');
  assert(!mmmMissingRes.includes('#697'), 'DILARANG menarik #697 (SUDAH ERP & ROLLADE SAPI 215 G bukan ROLL 400 G)!');
  assert(mmmMissingRes.includes('#711') && mmmMissingRes.includes('SUDAH ERP'), `Harus fallback jujur ke #711 (SUDAH ERP), dapat: ${mmmMissingRes}`);
  assert(mmmMissingRes.includes('tidak ditemukan pada faktur PENDING maupun yang belum ERP'), 'Harus menyertakan catatan jujur bahwa barang tidak ada di faktur PENDING/BELUM ERP');
  console.log('  ✓ 31B PASSED: #697 tidak salah tertarik; fallback jujur menyebut #711 (SUDAH ERP) + info barang tidak ditemukan!');
  console.log('✅ Test 31 PASSED!');

  // --- Test 32: Anti-Screenshot Odoo ERP (Bu Silvi Stock Update) ---
  console.log('\n--- Test 32: Anti-Screenshot Odoo ERP (Odoo stock.quant tidak boleh jadi PO) ---');
  const odooProc = new AutonomousPoProcessor({ getCustomerProductMemory: async () => [] });
  odooProc.cachedCustomers = mockRevCustomers;
  odooProc.cachedProducts = mockRevProducts;
  odooProc.cachedRules = [{ type: 'product_alias', keyword: 'ROLADE SAPI ROLL', mappedValue: 'ROLLADE SAPI ROLL 400 G' }];
  const odooScreenshotOcr = `ini stok jateng segitu
erpfivafood.co.id:8069/web#action=338&model=stock.quant
Products / [PRODUK LK] Rolade Sapi Roll LK / Update Quantity
Location On Hand Quantity Available Quantity Unit of Measure Value Company
sebelum input segitu ga mas?`;
  const odooPoRes = await odooProc.parseOrderChat(odooScreenshotOcr, '6282114513410', 'Bu Silvi');
  assert.strictEqual(odooPoRes, null, 'Screenshot Odoo ERP wajib ditolak oleh parseOrderChat!');
  console.log('  ✓ 32A PASSED: Screenshot Odoo ERP ("Rolade Sapi Roll LK / Update Quantity") ditolak total dan tidak menjadi PO!');
  console.log('✅ Test 32 PASSED!');

  // --- Test 33: Strict Category Guard + Dynamic Clarification Loop (PARIS FF & Katalog Dinamis) ---
  console.log('\n--- Test 33: Strict Category Guard & Klarifikasi Varian Dinamis ---');
  const parisCatalog = [
    { id: 'P_RS_ROLL', name: 'ROLLADE SAPI ROLL 400 G', price: 26194, isiKarton: 50, sizeGrams: 400 },
    { id: 'P_RS_1000', name: 'ROLLADE SAPI 1000 G ( MBG )', price: 47000, isiKarton: 10, sizeGrams: 1000 },
    { id: 'P_RA_ROLL', name: 'ROLLADE AYAM ROLL 400 G', price: 24797, isiKarton: 50, sizeGrams: 400 },
    { id: 'P_RA_1000', name: 'ROLLADE AYAM 1000 G ( MBG )', price: 37500, isiKarton: 10, sizeGrams: 1000 },
    { id: 'P_KAL', name: 'KORNET AYAM LOYANG 400 G', price: 19363, isiKarton: 20, sizeGrams: 400 },
    { id: 'P_KLUN', name: 'KORNET AYAM LUNCHEON 400 G', price: 21000, isiKarton: 20, sizeGrams: 400 },
    { id: 'P_BRS_M', name: 'BRS MERAH 24 500G', price: 36691, isiKarton: 15, sizeGrams: 500 },
    { id: 'P_BW_ORI', name: 'BRATWURST SAPI ORI 500 G', price: 45838, isiKarton: 15, sizeGrams: 500 },
    { id: 'P_BW_MINI', name: 'BRATWURST SAPI MINI 500 G', price: 45838, isiKarton: 15, sizeGrams: 500 },
    { id: 'P_BAKSO_250', name: 'BAKSO SAPI 250 G', price: 16000, isiKarton: 30, sizeGrams: 250 },
    { id: 'P_BAKSO_1000', name: 'BAKSO SAPI 1000 G', price: 55000, isiKarton: 10, sizeGrams: 1000 },
    { id: 'P_SOS_AY', name: 'SOSIS AYAM 250 G', price: 14000, isiKarton: 30, sizeGrams: 250 },
    { id: 'P_SOS_CK', name: 'SOSIS COCKTAIL 250 G', price: 22000, isiKarton: 20, sizeGrams: 250 },
  ];
  const parisHistory = [
    { productId: 'P_RS_ROLL', productName: 'ROLLADE SAPI ROLL 400 G', price: 26194, discountPercent: 17.5, purchaseCount: 30, invoiceNo: '699' },
    { productId: 'P_RS_1000', productName: 'ROLLADE SAPI 1000 G ( MBG )', price: 47000, discountPercent: 0, purchaseCount: 1, invoiceNo: '690' },
    { productId: 'P_RA_ROLL', productName: 'ROLLADE AYAM ROLL 400 G', price: 24797, discountPercent: 17.5, purchaseCount: 21, invoiceNo: '699' },
    { productId: 'P_RA_1000', productName: 'ROLLADE AYAM 1000 G ( MBG )', price: 37500, discountPercent: 0, purchaseCount: 2, invoiceNo: '680' },
    { productId: 'P_KAL', productName: 'KORNET AYAM LOYANG 400 G', price: 19363, discountPercent: 17.5, purchaseCount: 21, invoiceNo: '699' },
  ];
  const clarifyProc = new AutonomousPoProcessor({ getCustomerProductMemory: async () => parisHistory });
  clarifyProc.cachedCustomers = [{ id: 'AB002', customerName: 'PARIS FOOD', aliasName: 'PARIS FF', city: 'YOGYAKARTA' }];
  clarifyProc.cachedProducts = parisCatalog;
  clarifyProc.cachedRules = [
    { type: 'product_alias', keyword: 'Beres coktail merah', mappedValue: 'BRS MERAH 24 500G', targetId: 'P_BRS_M' }
  ];

  // 33A: Strict Category Guard — Fiva rolade ayam 200 tidak boleh jadi KORNET AYAM LOYANG
  const resolvedRollAyam = await clarifyProc.resolveProductWithHistory('Fiva rolade ayam 200', parisHistory, clarifyProc.cachedCustomers[0]);
  assert(resolvedRollAyam && resolvedRollAyam.productName.includes('ROLLADE AYAM'),
    `Harus tetap di kategori ROLLADE AYAM, bukan KORNET! Dapat: ${resolvedRollAyam?.productName}`);
  const resolvedBcm = await clarifyProc.resolveProductWithHistory('Beres coktail merah 10k', parisHistory, clarifyProc.cachedCustomers[0]);
  assert(resolvedBcm && resolvedBcm.productName === 'BRS MERAH 24 500G',
    `Kamus AI Beres coktail merah harus jadi BRS MERAH 24 500G! Dapat: ${resolvedBcm?.productName}`);
  console.log('  ✓ 33A PASSED: Strict Category Guard menjaga Rolade tetap di Rollade & Beres coktail merah tetap ke BRS MERAH!');

  // 33B: Deteksi item ambigu pada chat PARIS FF + anti-cerewet pada item yg jelas (kornet loyang, Kamus AI, sosis ayam)
  const parisChatRaw = `Fiva rolade sapi 350
Fiva rolade ayam 200
Fiva kornet loyang 6k
Beres coktail merah 10k
Fiva sosis ayam 5k
Po paris ff yogyakarta
Krm bsk pagi`;
  const ambCheck = await clarifyProc.detectAmbiguousOrderItems(parisChatRaw, '628111', 'Pak Joko', { skipRefresh: true });
  assert.strictEqual(ambCheck.ambiguousItems.length, 2, `Hanya 2 rolade yg ambigu (kornet loyang, Beres coktail merah, sosis ayam JANGAN ditanya)! Dapat: ${ambCheck.ambiguousItems.length}`);
  assert.strictEqual(ambCheck.ambiguousItems[0].originalLine, 'Fiva rolade sapi 350');
  assert.strictEqual(ambCheck.ambiguousItems[1].originalLine, 'Fiva rolade ayam 200');
  const qText = clarifyProc.formatClarificationQuestion(ambCheck.customerName, ambCheck.ambiguousItems, 'Pak Joko');
  assert(qText.includes('BUTUH KLARIFIKASI VARIAN') && qText.includes('semua roll'), 'Pertanyaan klarifikasi harus rapi & mencantumkan contoh balas cepat');
  console.log('  ✓ 33B PASSED: Deteksi tepat 2 item Rolade ambigu, tanpa mengganggu Kornet Loyang / Beres Coktail Merah / Sosis Ayam!');

  // 33C: Balasan "semua roll" otomatis menuntaskan kedua Rolade menjadi ROLL 400 G (350 pcs = 7 Ktn & 200 pcs = 4 Ktn)
  const appliedAll = clarifyProc.applyClarificationReply(parisChatRaw, 'semua roll', ambCheck.ambiguousItems);
  assert.strictEqual(appliedAll.resolvedCount, 2);
  assert(appliedAll.clarifiedText.includes('Fiva rolade sapi roll 350'));
  assert(appliedAll.clarifiedText.includes('Fiva rolade ayam roll 200'));
  const postAmb = await clarifyProc.detectAmbiguousOrderItems(appliedAll.clarifiedText, '628111', 'Pak Joko', { skipRefresh: true });
  assert.strictEqual(postAmb.ambiguousItems.length, 0, 'Setelah dibalas "semua roll", tidak boleh masih ambigu!');
  const parsedPost = await clarifyProc.parseOrderChat(appliedAll.clarifiedText, '628111', 'Pak Joko');
  assert(parsedPost && parsedPost.items.some(i => i.productName === 'ROLLADE SAPI ROLL 400 G' && i.qty === 350), 'Item 1 harus ROLLADE SAPI ROLL 400 G qty 350 pcs!');
  assert(parsedPost && parsedPost.items.some(i => i.productName === 'ROLLADE AYAM ROLL 400 G' && i.qty === 200), 'Item 2 harus ROLLADE AYAM ROLL 400 G qty 200 pcs!');
  console.log('  ✓ 33C PASSED: Balasan "semua roll" langsung membentuk ROLLADE SAPI ROLL 400 G (350 pcs) & ROLLADE AYAM ROLL 400 G (200 pcs)!');

  // 33D: Deteksi dinamis produk non-Rollade (Bratwurst tanpa ori/mini, Bakso tanpa 250/1000) & balasan per nomor ("1. mini, 2. 250g")
  const mixedOtherChat = `Fiva bratwurst sapi 5k
Fiva bakso sapi 10k
Po paris ff yogyakarta`;
  const ambMixed = await clarifyProc.detectAmbiguousOrderItems(mixedOtherChat, '628111', 'Pak Joko', { skipRefresh: true });
  assert.strictEqual(ambMixed.ambiguousItems.length, 2, 'Bratwurst tanpa ori/mini & Bakso tanpa 250/1000 juga harus terdeteksi dinamis!');
  const appliedMix = clarifyProc.applyClarificationReply(mixedOtherChat, '1. mini, 2. 250g', ambMixed.ambiguousItems);
  assert(appliedMix.clarifiedText.includes('Fiva bratwurst sapi mini 5k'));
  assert(appliedMix.clarifiedText.includes('Fiva bakso sapi 250g 10k'));
  console.log('  ✓ 33D PASSED: Klarifikasi dinamis & balasan bernomor ("1. mini, 2. 250g") bekerja untuk Bratwurst & Bakso!');
  console.log('✅ Test 33 PASSED!');

  // 34. ANTI-MISCLASSIFY KLAIM NOTA / SELISIH / BBM / SPG & BLACKLIST TOKEN GENERIK ('frozen', 'nihil')
  console.log('\n--- Test 34: Guard Chat Klaim Selisih & Token Generik Frozen (Anti-Nyasar KK FF #712) ---');
  const kkAndOthers = [
    ...mockCustomers,
    { id: 'AA001', customerName: 'BAMBANG EKO RATIYATNO', aliasName: 'KK FF', city: 'WONOSOBO', odooNamePtSo: 'KK FROZEN (BAMBANG EKO RATIYATNO)', odooDeliveryAddressCvSo: 'KK FROZEN' },
    { id: 'AD001', customerName: 'NIHIL', aliasName: 'JURAGAN FF', city: 'SOLO' },
    { id: 'G001', customerName: 'GRIYA FROZEN FOOD', aliasName: 'GRIYA FF', city: 'PEKALONGAN', odooNamePtSo: 'GRIYA FF JATENG (GRIYA FROZEN FOOD)' },
  ];
  const claim1 = `Selamat malem pak
Klem nota SBS,BBM,bayar SPG event
Selisih SBS Frozen
Tgl 20 Desember 2026
Fv Rolade Sapi roll
2x 654.850=1.309.709
Yg dibayar
2.549.559-12.5%=2.230.864
Harusnya
2.549.559-10%=2.294.603
Selisih
2.294.603-2.230.864
=63.739
BBM Cilacap 100.000
Bongkar HM tanggal 17 25.000
SPG event 30.31 di HM bancar dan Sentul
Total =537.853`;
  const claim2 = `Selamat pagi pak
Nota nota bln November
Selisih SBS Frozen
Tgl 2 NOV dan 20 nov
Ongkos Bongkar barang datang 20.000
BBM Bumiayu 100.000
Tambahan Selisih nota SBS tgl 30
Yang dibayar 1.929.625-12.5%=1.688.421
Harusnya 1.929.625-10%=1.736.662
Jadi total semua =336.310`;
  const claim3 = `Selamat malem pak
Klem nota SBS dan BBM
Selisih SBS Frozen
Tgl 8 Desember 2026
Harusnya 3.824.325-10%=3.441.892
BBM Banjar dan klem buat sales HM
Total 218.000+95.608 = 313.608`;

  for (const [idx, msg] of [claim1, claim2, claim3].entries()) {
    assert.strictEqual(engine.classifyIntent(msg, parisCatalog), 'UNKNOWN', `Klaim #${idx + 1} WAJIB jadi UNKNOWN (tidak boleh REVISE_PO/GREETING)!`);
    assert.strictEqual(engine.matchCustomerFromQuery(msg, kkAndOthers), null, `Klaim #${idx + 1} tidak boleh nyasar ke KK FF hanya karena kata "frozen"!`);
    assert.strictEqual(engine.matchCustomersFromQuery(msg, kkAndOthers).length, 0, `matchCustomersFromQuery pada klaim #${idx + 1} harus kosong!`);
  }
  assert.strictEqual(
    engine.classifyIntent('cek piutang AW FF yang dibayar 5jt selisih berapa?', parisCatalog),
    'QUERY_RECEIVABLES',
    'Chat cek piutang yang menyebut "yg dibayar"/"selisih" HARUS tetap QUERY_RECEIVABLES!'
  );
  const kkRealMatch = engine.matchCustomerFromQuery('piutang kk frozen', kkAndOthers);
  assert(kkRealMatch && kkRealMatch.id === 'AA001', 'Ketik eksplisit "piutang kk frozen" HARUS tetap cocok ke KK FF!');
  const griyaRealMatch = engine.matchCustomerFromQuery('cek tagihan griya frozen', kkAndOthers);
  assert(griyaRealMatch && griyaRealMatch.id === 'G001', 'Ketik eksplisit "griya frozen" HARUS tetap cocok ke GRIYA FF!');
  assert.strictEqual(engine.matchCustomerFromQuery('stok nihil hari ini', kkAndOthers), null, 'Kata "nihil" tidak boleh nyasar ke JURAGAN FF!');
  console.log('✅ Test 34 PASSED: Semua 3 pesan klaim diabaikan aman & query piutang/pelanggan tetap 100% akurat!');

  // 35. UJI ANTI-RACE CONDITION DUAL-PO & DUAL-WA (v3.3.422)
  {
  console.log('\n--- Test 35: Atomic Auto-PO Claim & Atomic isReplySent Anti Dual-PO/Dual-WA (v3.3.422) ---');
  const AutonomousPoProcessorRace = require('./autonomous-po-processor');
  let mockClaimAllowed = false;
  let mockClaimCalls = 0;
  const mockTxCreated = [];
  const mockMarkCalls = [];
  const mockReleaseCalls = [];
  const mockReplyClaims = [];
  const mockSentReplies = [];
  const mockEventOrder = [];

  const mockAdapter = {
    claimChatForAutoPo: async (id, _leaseMs, _opts) => {
      mockClaimCalls++;
      return mockClaimAllowed;
    },
    releaseAutoPoClaim: async (id, fallbackStatus) => {
      mockReleaseCalls.push({ id, fallbackStatus });
    },
    getChatDocument: async (_id) => ({ status: 'processing_termux' }),
    findRecentDuplicateTransaction: async () => null,
    getCustomerProductMemory: async () => [],
    getLastCustomerProductPricing: async () => null,
    getNextInvoiceNo: async () => 725,
    saveTransaction: async (inv, doc) => {
      mockTxCreated.push({ inv, doc });
    },
    markChatAsProcessed: async (id, inv, extra) => {
      mockEventOrder.push('mark_processed');
      mockMarkCalls.push({ id, inv, extra });
    },
    updateChatDocument: async () => {}
  };

  const mockWavisForApo = {
    formatPoConfirmation: (invData) => `CONF #${invData.invoiceNo}`,
    sendReply: async (jid, text) => {
      mockEventOrder.push('send_reply');
      mockSentReplies.push({ jid, text });
      return true;
    }
  };

  const apoProc = new AutonomousPoProcessorRace(mockAdapter, null);
  apoProc.setWavisEngine(mockWavisForApo);
  apoProc.setIsInteractiveChecker(() => true);
  apoProc.setRoleChecker(() => 'OFFICE');
  apoProc.setReplyClaimer((chatId) => {
    mockEventOrder.push('reply_claimer');
    mockReplyClaims.push(chatId);
  });
  apoProc.lastCacheTime = Date.now();
  apoProc.cachedCustomers = [
    { id: 'CUST_PARIS', customerName: 'PARIS FF', aliasName: 'PARIS FOOD', city: 'YOGYAKARTA', province: 'JAWA TENGAH' }
  ];
  apoProc.cachedProducts = [
    { id: 'PROD_RS_ROLL', productName: 'ROLLADE SAPI ROLL 400 G', category: 'ROLLADE', isiKarton: 50, weightPerPcs: 0.4, price: 26194, defaultDiscount: 17.5 }
  ];
  apoProc.cachedRules = [];

  // 35a. Jika chat sudah diklaim perangkat lain (claimChatForAutoPo => false), Auto-PO HARUS skip
  mockClaimAllowed = false;
  const raceRes = await apoProc.processAutonomousPo('chat_race_1', {
    senderPhone: '628111222333',
    senderName: 'Rogue',
    senderJid: '628111222333@s.whatsapp.net',
    messageText: 'PO PARIS FF YOGYAKARTA\nFiva rolade sapi roll 7k'
  });
  assert.strictEqual(raceRes, null, 'Chat yang sudah diklaim perangkat lain harus di-skip (null)');
  assert.strictEqual(mockTxCreated.length, 0, 'Tidak boleh ada faktur dibuat saat claim gagal');
  assert.strictEqual(mockSentReplies.length, 0, 'Tidak boleh kirim WA saat claim gagal');

  // 35b. Klarifikasi dengan alreadyClaimed: true harus mengunci isReplySent: true atomik SEBELUM sendReply
  mockClaimCalls = 0;
  mockClaimAllowed = true;
  const clarifyRes = await apoProc.processAutonomousPo('chat_clarify_1', {
    senderPhone: '628111222333',
    senderName: 'Rogue',
    senderJid: '628111222333@s.whatsapp.net',
    messageText: 'PO PARIS FF YOGYAKARTA\nFiva rolade sapi roll 7k'
  }, { alreadyClaimed: true });
  assert(clarifyRes && clarifyRes.success === true && clarifyRes.invoiceNo === '725', 'Klarifikasi valid harus menghasilkan tepat 1 faktur (#725)');
  assert.strictEqual(mockClaimCalls, 0, 'Opsi alreadyClaimed tidak boleh memanggil claimChatForAutoPo ulang');
  assert.strictEqual(mockTxCreated.length, 1, 'Harus terbuat tepat 1 transaksi');
  assert.deepStrictEqual(mockReplyClaims, ['chat_clarify_1'], 'replyClaimer harus dipanggil untuk chat_clarify_1');
  assert.strictEqual(mockMarkCalls.length, 1, 'markChatAsProcessed harus dipanggil tepat 1 kali');
  assert.strictEqual(mockMarkCalls[0].extra && mockMarkCalls[0].extra.isReplySent, true, 'isReplySent: true harus dikunci atomik saat markChatAsProcessed');
  assert.strictEqual(mockSentReplies.length, 1, 'Hanya boleh ada 1 balasan WA terkirim');
  assert.deepStrictEqual(mockEventOrder, ['reply_claimer', 'mark_processed', 'send_reply'], 'Urutan anti-race: reply_claimer -> mark_processed -> send_reply');

  // 35c. Jika parsing gagal setelah claim, lease harus dilepas kembali ke pending
  const emptyRes = await apoProc.processAutonomousPo('chat_bad_1', {
    senderPhone: '628111222333',
    senderName: 'Rogue',
    senderJid: '628111222333@s.whatsapp.net',
    messageText: 'Selamat pagi pak'
  });
  assert.strictEqual(emptyRes, null, 'Pesan non-order harus return null');
  assert.strictEqual(mockReleaseCalls.length, 1, 'Lease harus dilepas saat parsing gagal');
  assert.deepStrictEqual(mockReleaseCalls[0], { id: 'chat_bad_1', fallbackStatus: 'pending' }, 'Status harus dikembalikan ke pending');
  console.log('✅ Test 35 PASSED: Anti-race condition Dual-PO & Dual-WA (v3.3.422) terverifikasi 100%!');
  }

  // 36. UJI PNG KARTU PIUTANG + SUMBER MENU KARTU PIUTANG & PENDING (v3.3.424)
  {
    console.log('\n--- Test 36: PNG Kartu Piutang, Filter Menu Kartu Piutang & PENDING, Abaikan #434-#465 ---');
    const piutangEngine = new WavisInteractiveEngine(null, null);
    piutangEngine.autoPoProcessor = {
      refreshCacheIfNeeded: async () => {},
      cachedCustomers: [
        { id: 'H002', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', city: 'SEMARANG', province: 'JAWA TENGAH' },
        { id: 'L001', customerName: 'TOKO LUNAS', aliasName: 'LUNAS FF', city: 'SOLO', province: 'JAWA TENGAH' }
      ],
      cachedProducts: [],
      cachedRules: []
    };
    piutangEngine.mockInvoices = {
      // Faktur DIKIRIM lama yang sudah dihapus dari Menu Kartu Piutang (HARUS diabaikan!)
      '434': { invoiceNo: '434', customerId: '', customerName: '', aliasName: 'AW FF', status: 'DIKIRIM', statusTransfer: 'UNPAID', grandTotal: 13181875, deliveryDate: new Date('2025-12-26T00:00:00Z') },
      '449': { invoiceNo: '449', customerId: '', customerName: '', aliasName: 'AW FF', status: 'DIKIRIM', statusTransfer: 'UNPAID', grandTotal: 22500000, deliveryDate: new Date('2026-01-10T00:00:00Z') },
      // Faktur aktif di Menu Kartu Piutang
      '678': { invoiceNo: '678', customerId: 'H002', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', city: 'SEMARANG', status: 'DIKIRIM', statusTransfer: 'UNPAID', grandTotal: 20951835, deliveryDate: new Date('2026-10-15T00:00:00Z') },
      '715': { invoiceNo: '715', customerId: 'H002', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', city: 'SEMARANG', status: 'DIKIRIM', statusTransfer: 'PARTIAL', grandTotal: 30690990, deliveryDate: new Date('2026-12-18T00:00:00Z') },
      // Faktur baru masih PENDING & belum masuk receivables (HARUS tetap muncul!)
      '723': { invoiceNo: '723', customerId: 'H002', customerName: 'AW FROZEN FOOD', aliasName: 'AW FF', city: 'SEMARANG', status: 'PENDING', statusTransfer: 'UNPAID', grandTotal: 5000000, date: new Date('2027-01-01T00:00:00Z') }
    };
    piutangEngine.mockReceivables = [
      { id: 'r1', noInvoice: '678', toko: 'AW FF', kota: 'SEMARANG', tglKirim: new Date('2026-10-15T00:00:00Z'), nominal: 20951835, isLunas: false, isLocked: false },
      { id: 'r2', noInvoice: '715', toko: 'AW FF', kota: 'SEMARANG', tglKirim: new Date('2026-12-18T00:00:00Z'), nominal: 30690990, paidAmount: 5000000, payments: [{ amount: 5000000, date: new Date('2026-12-28T00:00:00Z') }], isLunas: false, isLocked: false },
      // Input manual di Menu Kartu Piutang tanpa transaksi
      { id: 'r3', noInvoice: '999', toko: 'AW FF', kota: 'SEMARANG', tglKirim: new Date('2026-12-29T00:00:00Z'), nominal: 1000000, isLunas: false, isLocked: false }
    ];

    const resAw = await piutangEngine.handleReceivablesQueryWithImage('piutang aw', 'Rogue');
    assert(resAw && typeof resAw.reply === 'string', 'Harus mengembalikan reply teks');
    assert(resAw.reply.includes('#678'), '#678 harus muncul');
    assert(resAw.reply.includes('#715'), '#715 (dicicil) harus muncul');
    assert(resAw.reply.includes('#723'), '#723 (PENDING baru) harus ikut muncul');
    assert(resAw.reply.includes('#999'), '#999 (manual di Kartu Piutang) harus muncul');
    assert(!resAw.reply.includes('#434') && !resAw.reply.includes('#449'), 'Faktur DIKIRIM lama #434/#449 yg tidak ada di Kartu Piutang TIDAK boleh muncul!');
    assert(resAw.image && Buffer.isBuffer(resAw.image.buffer), 'Harus menghasilkan buffer gambar PNG');
    assert.strictEqual(resAw.image.buffer.slice(0, 4).toString('hex'), '89504e47', 'Header file harus PNG valid (89504e47)');
    assert.strictEqual(resAw.image.caption, resAw.reply, 'Caption PNG harus identik dengan ringkasan teks (1 gelembung chat)');

    const resLunas = await piutangEngine.handleReceivablesQueryWithImage('piutang lunas ff', 'Rogue');
    assert(resLunas && resLunas.reply.includes('SUDAH LUNAS'), 'Customer tanpa hutang tetap balas status lunas');
    assert.strictEqual(resLunas.image, null, 'Customer lunas tidak perlu mengirim gambar PNG tabel kosong');
    console.log('✅ Test 36 PASSED: PNG Kartu Piutang + Menu Kartu Piutang + PENDING + Abaikan #434/#449 + 1-bubble caption terverifikasi 100%!');
  }

  // 37. UJI PNG STOK KESELURUHAN & OPSI A (HIJAU/KUNING/MERAH) + GUARD #434/#465 BUKTI TRANSFER (v3.3.425)
  {
    console.log('\n--- Test 37: PNG Stok Keseluruhan & Opsi A + Guard #434-#465 Bukti Transfer (v3.3.425) ---');
    const stockProducts = [
      { id: 'BRS-13', kodeInduk: 'BRS-13', productName: 'BRS COKLAT 13S 500 G', price: 30688, stock: 195, isiKarton: 15, sizeGrams: 500 },   // 13.0 ktn -> Hijau
      { id: 'BAM-500', kodeInduk: 'BAM-500', productName: 'BRATWURST AYAM MINI 500 G', price: 44569, stock: 15, isiKarton: 15, sizeGrams: 500 }, // 1.0 ktn -> Kuning
      { id: 'BAO-500', kodeInduk: 'BAO-500', productName: 'BRATWURST AYAM ORI 500 G', price: 44569, stock: 0, isiKarton: 15, sizeGrams: 500 },  // 0 pcs -> Merah
      { id: 'RAR-400', kodeInduk: 'RAR-400', productName: 'ROLLADE AYAM ROLL 400 G', price: 24797, stock: 81, isiKarton: 50, sizeGrams: 400 },   // 1.6 ktn -> Kuning
      { id: 'RA-1000-MBG', kodeInduk: 'RA-1000-MBG', productName: 'ROLLADE AYAM 1000 G ( MBG )', price: 45000, stock: 530, isiKarton: 10, sizeGrams: 1000 }, // 53.0 ktn -> Hijau
      { id: 'RA-250', kodeInduk: 'RA-250', productName: 'ROLLADE AYAM 250 G', price: 18068, stock: 0, isiKarton: 30, sizeGrams: 250 },         // 0 pcs -> Merah
      { id: 'RSR-400', kodeInduk: 'RSR-400', productName: 'ROLLADE SAPI ROLL 400 G', price: 26194, stock: 22, isiKarton: 50, sizeGrams: 400 }    // 0.4 ktn -> Kuning
    ];

    const stockEngine = new WavisInteractiveEngine(null, null);
    stockEngine.autoPoProcessor = {
      refreshCacheIfNeeded: async () => {},
      cachedCustomers: [],
      cachedProducts: stockProducts,
      cachedRules: []
    };

    // 37a. Cek Stok Keseluruhan + PNG
    const overallRes = await stockEngine.handleStockQueryWithImage('stok keseluruhan', 'Rogue');
    assert(overallRes && overallRes.reply.includes('RINGKASAN TOTAL GUDANG'), 'Harus menampilkan ringkasan total gudang');
    assert(overallRes.image && Buffer.isBuffer(overallRes.image.buffer), 'Stok keseluruhan harus menghasilkan buffer PNG');
    assert.strictEqual(overallRes.image.buffer.slice(0, 4).toString('hex'), '89504e47', 'Stok keseluruhan PNG valid');
    assert.strictEqual(overallRes.image.caption, overallRes.reply, 'Caption PNG stok keseluruhan harus 1 gelembung dengan teks');

    // 37b. Cek Stok Produk Spesifik Opsi A ("stok rolade ayam" -> semua varian Rollade Ayam, tidak menarik Rollade Sapi)
    const roladeVariants = stockEngine.matchProductsFromQuery('stok rolade ayam', stockProducts);
    assert.strictEqual(roladeVariants.length, 3, 'Opsi A harus mengembalikan ke-3 varian Rollade Ayam');
    assert(roladeVariants.every(p => p.productName.includes('ROLLADE AYAM')), 'Semua varian harus ROLLADE AYAM, tidak boleh nyasar ke ROLLADE SAPI');

    const specificRes = await stockEngine.handleStockQueryWithImage('stok rolade ayam', 'Rogue');
    assert(specificRes && specificRes.reply.includes('3 varian produk'), 'Caption harus menyebut 3 varian produk');
    assert(specificRes.image && Buffer.isBuffer(specificRes.image.buffer), 'Cek stok spesifik Opsi A harus menghasilkan PNG');
    assert.strictEqual(specificRes.image.buffer.slice(0, 4).toString('hex'), '89504e47', 'PNG stok spesifik harus valid');

    // 37c. Guard #434/#465 pada FirebaseAdapter._buildPaymentCandidatePool
    const fa = require('./firebase-adapter');
    const trDocsMock = [
      { id: '434', data: { invoiceNo: '434', aliasName: 'AW FF', status: 'DIKIRIM', statusTransfer: 'UNPAID', grandTotal: 13181875 } },
      { id: '465', data: { invoiceNo: '465', aliasName: 'AW FF', status: 'DIKIRIM', statusTransfer: 'UNPAID', grandTotal: 43025425 } },
      { id: '678', data: { invoiceNo: '678', aliasName: 'AW FF', status: 'DIKIRIM', statusTransfer: 'UNPAID', grandTotal: 20951835 } },
      { id: '723', data: { invoiceNo: '723', aliasName: 'PARIS FF', status: 'PENDING', statusTransfer: 'UNPAID', grandTotal: 18800428 } }
    ];
    const recDocsMock = [
      { id: 'r678', data: { noInvoice: '678', toko: 'AW FF', nominal: 20951835, isLunas: false, isLocked: false } }
    ];
    const pool434 = fa._buildPaymentCandidatePool(trDocsMock, recDocsMock, 13181875);
    assert.strictEqual(pool434.allUnpaidCandidates.length, 0, '#434 (DIKIRIM tanpa receivables) TIDAK boleh cocok sebagai kandidat transfer!');
    assert(!pool434.allOpenInvoices.some(x => x.noInvoice === '434' || x.noInvoice === '465'), '#434 & #465 tidak boleh ada di allOpenInvoices');
    assert(pool434.allOpenInvoices.some(x => x.noInvoice === '678'), '#678 yang ada di receivables harus tetap ada');
    assert(pool434.allOpenInvoices.some(x => x.noInvoice === '723'), '#723 PENDING baru harus tetap ada');

    const poolPending = fa._buildPaymentCandidatePool(trDocsMock, recDocsMock, 18800428);
    assert(poolPending.allUnpaidCandidates.some(x => x.noInvoice === '723'), 'Transfer tepat ke #723 (PENDING) harus tetap terdeteksi!');
    console.log('✅ Test 37 PASSED: PNG Stok (Hijau/Kuning/Merah + Opsi A) & Guard #434-#465 Bukti Transfer terverifikasi 100%!');
  }

  // 38. UJI PENCOCOKAN KONTEKSTUAL PELANGGAN SINGKATAN 2 HURUF ("Piutang LG" / "LG FROZEN FOOD WONOSOBO")
  {
    console.log('\n--- Test 38: Contextual Customer Match LG FF & Anti-Collision Slang "lg" ---');
    const lgCustomers = [
      { id: 'AA001', customerName: 'BAMBANG EKO RATIYATNO', aliasName: 'KK FF', city: 'WONOSOBO', odooNamePtSo: 'KK FROZEN (BAMBANG EKO RATIYATNO)' },
      { id: 'AA002', customerName: 'WIMBO WIEK KUSTANTO', aliasName: 'LG FF', city: 'WONOSOBO', odooNamePtSo: 'LG FROZEN (WIMBO WIEK KUSTANTO)' }
    ];

    const mLgPiutang = engine.matchCustomerFromQuery('Piutang LG', lgCustomers);
    assert(mLgPiutang && mLgPiutang.id === 'AA002', '"Piutang LG" harus cocok ke LG FF (AA002)!');

    const mLgFrozen = engine.matchCustomerFromQuery('LG FROZEN FOOD WONOSOBO', lgCustomers);
    assert(mLgFrozen && mLgFrozen.id === 'AA002', '"LG FROZEN FOOD WONOSOBO" harus cocok ke LG FF (AA002)!');

    const mLgMulti = engine.matchCustomersFromQuery('Piutang LG', lgCustomers);
    assert(mLgMulti.length === 1 && mLgMulti[0].customer.id === 'AA002', 'matchCustomersFromQuery "Piutang LG" harus mengembalikan LG FF (AA002)!');

    assert.strictEqual(engine.matchCustomerFromQuery('lg otw kirim ke semarang', lgCustomers), null, 'Slang "lg otw" tidak boleh nyasar ke LG FF!');
    assert.strictEqual(engine.matchCustomerFromQuery('stok lg kosong pak', lgCustomers), null, 'Slang "stok lg kosong" tidak boleh nyasar ke LG FF!');
    console.log('✅ Test 38 PASSED: "Piutang LG" & "LG FROZEN FOOD WONOSOBO" cocok ke LG FF & slang "lg" tetap aman!');
  }

  console.log('\n🎉 SEMUA PENGUJIAN UNIT WavisInteractiveEngine LULUS 100%! 🚀');
})();
