/**
 * WAVIS INTERACTIVE ENGINE (Tahap 3)
 * L-W.A.V.I.S: Lucifax-Whatsapp Assistant Vision Interactive System
 * 
 * Modul cerdas interaktif lokal dua arah untuk membalas konfirmasi pesanan (PO),
 * melayani cek piutang, cek stok, dan memberikan bantuan saat admin sedang tidak standby.
 * 100% Native / Lokal tanpa ketergantungan API pihak ketiga.
 */

const WavisPdfGenerator = require('./wavis-pdf-generator');

function normalizeText(str) {
  return (str || '')
    .toLowerCase()
    .replace(/[^a-z0-9\s]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

const GENERIC_CUSTOMER_TOKENS = new Set([
  'jateng', 'jawa', 'tengah', 'cv', 'pt', 'ud', 'so', 'po', 'sj', 'ff', 'pfs',
  'toko', 'warung', 'kios', 'mart', 'minimarket', 'swalayan',
  'frozen', 'food', 'meat', 'supply', 'fiva', 'fivafood', 'nihil', 'ada',
  'pak', 'bu', 'ibu', 'mas', 'kak', 'mbak', 'bpk', 'om', 'dan', 'ke', 'di',
  'solo', 'surakarta', 'semarang', 'pekalongan', 'wonosobo', 'karanganyar',
  'yogyakarta', 'jogja', 'jepara', 'blora', 'kudus', 'purwodadi', 'boyolali',
  'klaten', 'batang', 'comal', 'purbalingga', 'wates', 'kebumen', 'magelang',
  'salatiga', 'kendal', 'banjar', 'cilacap', 'bumiayu', 'bancar', 'sentul',
  'colomadu', 'kulonprogo', 'banjarsari',
  'selisih', 'nota', 'klem', 'klaim', 'bbm', 'spg', 'tgl', 'nov', 'des',
  'november', 'desember', 'roll', 'rol', 'rollade', 'rolade', 'kornet',
  'sapi', 'ayam', 'ball', 'bal', 'total', 'event', 'ongkos', 'bongkar',
  'jadi', 'semua', 'datang', 'barang', 'tambahan', 'bayar', 'dibayar',
  'harusnya', 'yang', 'yg', 'buat', 'bikin', 'udah', 'sdh', 'sudah',
  'belum', 'blm', 'lagi', 'lg', 'sama', 'aja', 'saja', 'cuma', 'cuman', 'hanya',
]);

function isGenericCustomerToken(token) {
  const clean = normalizeText(token);
  return !clean || clean.length < 2 || GENERIC_CUSTOMER_TOKENS.has(clean);
}

function isNonOrderClaimOrCalcReport(rawText) {
  const raw = String(rawText || '');
  if (!raw.trim()) return false;
  const hasClaimOrCostCue =
    /\b(klem|klaim|nota\s*nota|ongkos\s*bongkar|biaya\s*bongkar|uang\s*bongkar|spg\s*event|bayar\s*spg|selisih\s+(?:nota|sbs|diskon|harga))\b/i.test(raw) ||
    (/\b(selisih|yang\s*dibayar|yg\s*dibayar)\b/i.test(raw) &&
      (/\b(harusnya|bbm|bongkar|spg|nota)\b/i.test(raw) || /-\s*\d+(?:[.,]\d+)?\s*%/.test(raw) || /=\s*[\d.,]+/.test(raw)));
  const hasMathFormula = /\d[\d.,]*\s*[-+%]\s*\d[\d.,]*\s*=/.test(raw);
  if (!hasClaimOrCostCue && !hasMathFormula) return false;
  if (/\b(?:revisi\s+(?:po|faktur|invoice|order|orderan|pesanan|#?\d{2,6})|batalkan\s+(?:po|faktur|invoice|pesanan)|hapus\s+item)\b/i.test(raw)) {
    return false;
  }
  return true;
}

/**
 * Ekstraktor Rentang Nominal Percakapan (Conversational Nominal Parser)
 * Mendeteksi pola "14jt an", "14 jutaan", "14.5jt", "nominal 14jt", dll.
 * Khusus pola "X jt an" / "X jutaan": mengunci kepala X juta (X.000.000 s/d X.999.999).
 */
function extractNominalRange(str) {
  if (!str) return null;
  const clean = normalizeText(str);

  const cleanPrefix = (s) => s.replace(/^(?:nominal|total|harga|sebesar|sekitar|senilai|kisaran|rp\.?)\s*/i, '').trim();

  // 1. Pola angka desimal + jt / juta (contoh: 14.5jt, 14,1 juta)
  const mDecimal = clean.match(/\b(?:nominal|total|harga|sebesar|sekitar|senilai|kisaran|rp|rp\.)?\s*(\d+[.,]\d+)\s*(?:jt|juta|million)\b/i);
  if (mDecimal) {
    const val = parseFloat(mDecimal[1].replace(',', '.'));
    if (!isNaN(val) && val > 0) {
      const target = val * 1000000;
      const rawText = mDecimal[0].trim();
      return {
        type: 'SPECIFIC_JUTA',
        target,
        min: target * 0.98,
        max: target * 1.02,
        rawText,
        cleanLabel: cleanPrefix(rawText),
        numberText: mDecimal[1]
      };
    }
  }

  // 2. Pola angka kepala + jt an / jutaan / juta (contoh: 14jt an, 14 jutaan, 14jt, 14 juta)
  const mJutaan = clean.match(/\b(?:nominal|total|harga|sebesar|sekitar|senilai|kisaran|rp|rp\.)?\s*(\d{1,4})\s*(?:jt\s*(?:an|-an)?|jutaan|juta\s*(?:an|-an)?)\b/i);
  if (mJutaan) {
    const base = parseInt(mJutaan[1], 10);
    if (!isNaN(base) && base > 0) {
      const min = base * 1000000;
      const max = min + 999999;
      const rawText = mJutaan[0].trim();
      return {
        type: 'HEAD_JUTAAN',
        base,
        min,
        max,
        rawText,
        cleanLabel: cleanPrefix(rawText),
        numberText: mJutaan[1]
      };
    }
  }

  // 3. Pola format nominal rupiah ribuan lengkap (contoh: nominal 14.182.350)
  const mFullNumber = clean.match(/\b(?:nominal|total|harga|sebesar|senilai|rp|rp\.)\s*[:=]?\s*(\d{1,3}(?:\.\d{3}){2,3}|\d{7,9})\b/i);
  if (mFullNumber) {
    const val = parseInt(mFullNumber[1].replace(/\./g, ''), 10);
    if (!isNaN(val) && val > 0) {
      const rawText = mFullNumber[0].trim();
      return {
        type: 'EXACT_AMOUNT',
        target: val,
        min: val * 0.99,
        max: val * 1.01,
        rawText,
        cleanLabel: cleanPrefix(rawText),
        numberText: mFullNumber[1]
      };
    }
  }

  return null;
}

/**
 * Ekstraktor Periode Bulan & Tahun (Month-Year Extractor)
 * Mendeteksi nama bulan (Indo/Inggris, singkatan), angka bulan (bulan 11), dan istilah relatif (bulan ini, bulan lalu).
 */
function extractMonthYear(str) {
  if (!str) return null;
  const clean = normalizeText(str);

  const monthNamesIndo = [
    'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
    'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'
  ];

  const now = new Date();
  let defaultYear = now.getFullYear();
  if (defaultYear < 2026) defaultYear = 2026;

  // 1. Cek tahun eksplisit (contoh: 2025, 2026, 2027)
  const mYear = clean.match(/\b(20\d{2})\b/);
  const targetYear = mYear ? parseInt(mYear[1], 10) : defaultYear;
  const resolveYearForMonth = (monthNum) => (!mYear && monthNum > (now.getMonth() + 1)) ? (defaultYear - 1) : targetYear;

  // 2. Cek istilah relatif (bulan ini, bulan lalu, bulan kemarin)
  if (/\b(?:bulan|bln)\s*ini\b/i.test(clean)) {
    const curMonth = (now.getMonth() + 1); // 1-12
    return {
      month: curMonth,
      year: targetYear,
      monthName: monthNamesIndo[curMonth - 1],
      rawText: 'bulan ini'
    };
  }

  if (/\b(?:bulan|bln)\s*(?:lalu|kemarin)\b/i.test(clean)) {
    let lastMonth = now.getMonth(); // 0 is previous month of Jan, etc.
    let yearForLast = targetYear;
    if (lastMonth === 0) {
      lastMonth = 12;
      yearForLast -= 1;
    }
    return {
      month: lastMonth,
      year: yearForLast,
      monthName: monthNamesIndo[lastMonth - 1],
      rawText: 'bulan lalu'
    };
  }

  // 3. Cek format nama bulan (prioritaskan nama panjang sebelum singkatan)
  const monthMap = [
    { regex: /\b(?:bulan|bln)?\s*(?:januari|january|jan)\b/i, month: 1 },
    { regex: /\b(?:bulan|bln)?\s*(?:februari|february|feb)\b/i, month: 2 },
    { regex: /\b(?:bulan|bln)?\s*(?:maret|march|mar)\b/i, month: 3 },
    { regex: /\b(?:bulan|bln)?\s*(?:april|apr)\b/i, month: 4 },
    { regex: /\b(?:bulan|bln)?\s*(?:mei|may)\b/i, month: 5 },
    { regex: /\b(?:bulan|bln)?\s*(?:juni|june|jun)\b/i, month: 6 },
    { regex: /\b(?:bulan|bln)?\s*(?:juli|july|jul)\b/i, month: 7 },
    { regex: /\b(?:bulan|bln)?\s*(?:agustus|august|agt|ags|aug)\b/i, month: 8 },
    { regex: /\b(?:bulan|bln)?\s*(?:september|sept|sep)\b/i, month: 9 },
    { regex: /\b(?:bulan|bln)?\s*(?:oktober|october|okt|oct)\b/i, month: 10 },
    { regex: /\b(?:bulan|bln)?\s*(?:november|nov)\b/i, month: 11 },
    { regex: /\b(?:bulan|bln)?\s*(?:desember|december|des|dec)\b/i, month: 12 },
  ];

  for (const m of monthMap) {
    const match = clean.match(m.regex);
    if (match) {
      return {
        month: m.month,
        year: resolveYearForMonth(m.month),
        monthName: monthNamesIndo[m.month - 1],
        rawText: match[0].trim()
      };
    }
  }

  // 4. Cek format angka bulan: "bulan 11", "bln 11", "bulan ke 11"
  const mNumericMonth = clean.match(/\b(?:bulan|bln)(?:\s*ke)?\s*(\d{1,2})\b/i);
  if (mNumericMonth) {
    const num = parseInt(mNumericMonth[1], 10);
    if (num >= 1 && num <= 12) {
      return {
        month: num,
        year: resolveYearForMonth(num),
        monthName: monthNamesIndo[num - 1],
        rawText: mNumericMonth[0].trim()
      };
    }
  }

  return null;
}

class WavisInteractiveEngine {
  constructor(firebaseAdapter, autoPoProcessor) {
    this.firebaseAdapter = firebaseAdapter;
    this.autoPoProcessor = autoPoProcessor;
    this.sockGetter = null;
    this.rawMessageStore = null;
    this.lastAdminActivityTime = 0;
  }

  setSocketGetter(fn) {
    this.sockGetter = fn;
  }

  setRawMessageStore(fn) {
    this.rawMessageStore = fn;
  }

  recordAdminActivity() {
    this.lastAdminActivityTime = Date.now();
  }

  isAdminStandby(thresholdMs = 3 * 60 * 1000) {
    return (Date.now() - this.lastAdminActivityTime) < thresholdMs;
  }

  /**
   * Generator Kalimat Penutup Interaktif Cerdas & Proaktif (AI Persona Assistant)
   * Menyediakan variasi pesan luwes, ramah, dan kontekstual agar tidak terkesan kaku seperti robot biasa.
   */
  generateSmartFooter(context, options = {}) {
    const { senderName = 'Kak', hasDebt = false, isReady = true, customerName = '', productName = '' } = options;

    let footers = [];

    switch (context) {
      case 'RECEIVABLES_WITH_DEBT':
        footers = [
          `💡 *Selagi Admin / Developer belum standby di tempat:*\nL-W.A.V.I.S siap bantu cek rincian faktur lain, cek ketersediaan stok barang, atau langsung proses draft PO baru. Ada yang ingin dicek lagi ${senderName}? 😊`,
          `💬 *Butuh rincian faktur tertentu atau mau titip konfirmasi pembayaran?*\nSilakan ketik nomor faktur atau kirim foto bukti transfer ke sini, nanti saya sinkronkan langsung ke sistem ya ${senderName}. 📝`,
          `📦 *Toko ini ada rencana ambil barang lagi?*\nL-W.A.V.I.S siap bantu cek stok barang yang sering diorder atau langsung siapkan draft pesanannya! ✨`,
          `🤝 *Ada yang bisa saya bantu lagi untuk operasional hari ini ${senderName}?*\nKetik saja nama barang untuk cek stok, atau nama toko lain untuk cek kartu piutangnya.`
        ];
        break;

      case 'RECEIVABLES_LUNAS':
        footers = [
          `🎉 *Toko ini berstatus bersih tanpa tunggakan!*\nSiap ambil barang lagi hari ini ${senderName}? Kirimkan list pesanannya atau ketik nama barang untuk cek stok, L-W.A.V.I.S buatkan fakturnya selagi Admin belum standby. ✨`,
          `✨ *Mau restok produk favorit untuk toko ini?*\nCukup ketik \`stok [nama barang]\` atau kirim format orderan di sini, sistem siap proses otomatis! 📦`,
          `🤝 *Senang melihat transaksi toko ini lancar!* 😊\nAda toko lain atau stok gudang yang ingin dicek lagi selagi Admin sedang tidak di tempat? Silakan ketik langsung ya ${senderName}.`
        ];
        break;

      case 'STOCK_SPECIFIC_READY':
        footers = [
          `📦 *Stok aman dan siap kirim!*\nMau langsung dibuatkan draft faktur penjualannya ${senderName}? Cukup kirim list ordernya di sini ya. Selagi Admin offline, L-W.A.V.I.S siap bantu! 😊`,
          `✨ Butuh cek ketersediaan produk lainnya atau mau sekalian cek kartu piutang toko tujuan pengiriman? Silakan ketik langsung ya ${senderName}. 💡`,
          `🤝 Ada produk lain yang ingin dicek juga selagi menunggu Admin online? Ketik saja nama produknya ya ${senderName}.`
        ];
        break;

      case 'STOCK_SPECIFIC_EMPTY':
        footers = [
          `⚠️ *Stok produk ini sedang kosong di gudang.*\nMau saya bantu cek produk alternatif yang serupa atau cek varian ukuran lain ${senderName}? Ketik nama produk alternatifnya ya. 🔍`,
          `📝 Ingin titip catatan kebutuhan restok produk ini untuk Admin / Developer? Ketik saja pesannya di sini, akan saya pastikan terbaca saat beliau aktif kembali ya! ✨`,
          `💡 Butuh cek stok barang lain yang saat ini ready di gudang? Ketik \`stok keseluruhan\` untuk melihat rangkuman produk siap kirim.`
        ];
        break;

      case 'STOCK_OVERALL':
        footers = [
          `📦 Ingin cek stok detail untuk produk tertentu atau mau langsung input orderan toko ${senderName}? Ketik \`stok [nama barang]\` atau kirimkan list ordernya ya! ✨`,
          `🤝 Selagi Admin / Developer sedang tidak standby, L-W.A.V.I.S siap melayani cek piutang toko atau pembuatan draft faktur. Ada hal operasional lain yang bisa saya bantu ${senderName}? 😊`,
          `💡 Butuh buat draft PO untuk toko tertentu? Langsung kirim format pesanannya di sini, sistem akan langsung memprosesnya otomatis!`
        ];
        break;

      case 'PO_CONFIRMATION':
        footers = [
          `ℹ️ *Layanan Operasional L-W.A.V.I.S:*\n• Faktur sudah aman masuk antrean kasir.\n• Selagi Admin belum standby, L-W.A.V.I.S siap bantu cek stok barang atau proses pesanan toko lainnya. Ada lagi yang ingin diproses ${senderName}? 😊`,
          `ℹ️ *Layanan Operasional L-W.A.V.I.S:*\n• Draft pesanan sudah tersimpan rapi di sistem.\n• Jika ada pesan personal atau catatan khusus untuk Admin, silakan ketik langsung ya, beliau akan membalas segera setelah aktif kembali! ✨`
        ];
        break;

      default:
        footers = [
          `🤝 *L-W.A.V.I.S siap siaga!* Selagi Admin belum standby di tempat, silakan manfaatkan layanan cek piutang, cek stok fisik, atau input PO kapan saja. Ada hal lain yang ingin dicek ${senderName}? 😊`,
          `💡 Ketik apa yang ${senderName} butuhkan: cek piutang toko, stok barang gudang, atau kirimkan list orderan. Saya siap bantu kelancaran operasional Anda!`
        ];
        break;
    }

    const selected = footers[Math.floor(Math.random() * footers.length)];
    return selected;
  }

  /**
   * Format Konfirmasi Faktur PO (Format 2-Baris Padat + Status Paid + GrandTotal)
   */
  formatPoConfirmation(invoiceData, senderName = 'Kak', options = {}) {
    const {
      invoiceNo,
      customerName,
      aliasName,
      city,
      province,
      date,
      status,
      statusTransfer,
      items = [],
      grandTotal = 0,
      note
    } = invoiceData;

    const title = options.title || 'PESAN OTOMATIS: L-W.A.V.I.S';
    const subtitle = options.subtitle || `Draft pesanan berhasil diproses ke sistem:`;
    const isRevised = !!options.isRevised;
    const isQuery = !!options.isQuery;

    const displayCust = aliasName ? `${aliasName} (${customerName})` : customerName;
    const cleanCity = city || 'SEMARANG';
    const cleanProv = province || 'JAWA TENGAH';
    
    // Format tanggal
    let tglStr = 'Hari ini';
    try {
      const d = date ? (date.toDate ? date.toDate() : new Date(date)) : new Date();
      const dd = String(d.getDate()).padStart(2, '0');
      const mm = String(d.getMonth() + 1).padStart(2, '0');
      const yyyy = d.getFullYear();
      tglStr = `${dd}-${mm}-${yyyy}`;
    } catch (_) {}

    // Helper isiKarton fallback
    const cachedProds = this.autoPoProcessor?.cachedProducts || [];
    const getIsiKtn = (it) => {
      if (typeof it.isiKarton === 'number' && it.isiKarton > 0) return it.isiKarton;
      if (cachedProds.length > 0) {
        const found = cachedProds.find(p => (it.productId && p.id === it.productId) || (it.productName && (p.productName === it.productName || p.name === it.productName)));
        if (found && found.isiKarton) return Number(found.isiKarton);
      }
      return 15;
    };

    // Hitung total karton (selaras dengan it.qty dan isiKarton)
    let totalCarton = 0;
    for (const it of items) {
      const pcsPerKtn = getIsiKtn(it);
      const safeQty = (typeof it.qty === 'number' && !isNaN(it.qty)) ? it.qty : 0;
      const ktn = (pcsPerKtn > 0 && safeQty > 0)
        ? (safeQty / pcsPerKtn)
        : ((typeof it.cartonCount === 'number' && !isNaN(it.cartonCount) && it.cartonCount > 0) ? it.cartonCount : 0);
      totalCarton += ktn;
    }

    const numberEmojis = ['1️⃣', '2️⃣', '3️⃣', '4️⃣', '5️⃣', '6️⃣', '7️⃣', '8️⃣', '9️⃣', '🔟'];

    let text = `🤖 *[${title}]*\n`;
    text += `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n`;
    text += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    text += `Halo ${senderName}! ${subtitle}\n\n`;
    text += `🏢 *Pelanggan:* ${displayCust}\n`;
    text += `📍 *Kota:* ${cleanCity}, ${cleanProv}\n`;
    text += `📄 *No. Invoice:* #${invoiceNo}\n`;
    text += `📅 *Tgl Invoice:* ${tglStr}\n`;
    text += `🚚 *Status Kirim:* ${status || 'PENDING'}\n`;
    text += `💳 *Status Paid:* ${statusTransfer || 'UNPAID'}\n\n`;
    text += `*DAFTAR BARANG (${items.length} Item):*\n`;
    text += `────────────────────\n`;

    items.forEach((it, idx) => {
      const num = idx < 10 ? numberEmojis[idx] : `${idx + 1}.`;
      const pName = it.productName || 'PRODUK';
      const weightStr = it.weightKg ? ` (${Number(it.weightKg).toFixed(2)} kg)` : '';
      const revisedTag = it._isAdded ? ' ➕ *(DITAMBAHKAN)*' : (it._isSwapped ? ' 🔄 *(DIGANTI)*' : (it._isRevised ? ' 🔄 *(DIREVISI)*' : ''));
      
      const pcsPerKtn = getIsiKtn(it);
      const safeQty = (typeof it.qty === 'number' && !isNaN(it.qty)) ? it.qty : 0;
      const ktnVal = (pcsPerKtn > 0 && safeQty > 0)
        ? Math.round(safeQty / pcsPerKtn * 10) / 10
        : ((typeof it.cartonCount === 'number' && !isNaN(it.cartonCount) && it.cartonCount > 0) ? it.cartonCount : null);
      const ktnStr = ktnVal ? `${ktnVal} Ktn` : `${safeQty} pcs`;
      const priceStr = Math.round(it.price || 0).toLocaleString('id-ID');
      
      let discStr = ' | Disc: -';
      if ((it.discountPercent && it.discountPercent > 0) || (it.discountAmount && it.discountAmount > 0)) {
        const pct = it.discountPercent ? `${it.discountPercent}%` : '';
        const amt = it.discountAmount ? `(-${Math.round(it.discountAmount).toLocaleString('id-ID')})` : '';
        discStr = ` | Disc ${pct} ${amt}`.trim();
      }

      const subtotalStr = Math.round(it.subtotal || 0).toLocaleString('id-ID');

      text += `${num} *${pName}*${weightStr}${revisedTag}\n`;
      text += `   ${ktnStr} (${safeQty} pcs) @${priceStr}${discStr} = *Rp ${subtotalStr}*\n\n`;
    });

    text += `────────────────────\n`;
    text += `📦 *GrandTotal Karton:* ${Math.round(totalCarton * 10) / 10} Ktn\n`;
    text += `💰 *GRAND TOTAL:* *Rp ${Math.round(grandTotal || 0).toLocaleString('id-ID')}*\n`;
    if (note && note.trim().length > 0) {
      text += `📝 *Catatan:* ${note.trim()}\n`;
    }
    text += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    text += `ℹ️ *Catatan Sistem:*\n`;
    if (isRevised) {
      text += `• Perubahan data barang dan total faktur telah tersinkronisasi otomatis.\n`;
      text += `• Status faktur tetap ${status || 'PENDING'} menunggu proses armada logistik.\n`;
      text += `• Jika ada pesan personal untuk Admin, beliau akan membalas segera setelah aktif kembali. 😊`;
    } else if (isQuery) {
      text += `• Data faktur diambil langsung dari Database Transaksi.\n`;
      text += `• Selagi Admin belum standby, L-W.A.V.I.S siap bantu cek stok barang atau proses pesanan lainnya. 😊`;
    } else {
      text += `• Faktur sudah aman masuk Database Transaksi.\n`;
      text += `• Jika ada pesan personal untuk Admin, beliau akan membalas segera setelah aktif kembali. 😊`;
    }

    return text;
  }

  /**
   * Memastikan Quoted Reply benar-benar merupakan revisi PO / Faktur,
   * bukan balasan obrolan biasa yang kebetulan memakai kata "cuman", "cuma", "saja", dll.
   */
  isQuotedPoRevisionCandidate(replyText, quotedMessageText = '', quotedInvoiceNo = null) {
    const t = String(replyText || '').trim();
    if (!t) return false;

    const revisionVerbRegex = /\b(revisi|ubah|ganti|tambah|tambahkan|tambahan|kurang|edit|batal|batalkan|update|hapus|dihapus|di\s*hapus|buang|dibuang|di\s*buang|hilangkan|dihilangkan|cancel|dicancel|coret|dicoret|ga\s*jadi|nggak\s*jadi|cuman|cuma|hanya|saja|sj|sja|harusnya)\b/i;
    if (!revisionVerbRegex.test(t)) return false;

    const hasExplicitRevisiWord = /\b(revisi)\b/i.test(t);
    const hasOrderContextInReply = /\b(po|order|orderan|pesanan|faktur|invoice|nota|item|barang|produk)\b/i.test(t) ||
      /(?:invoice|faktur|nota|po|#)\s*[:#.]?\s*\d{2,6}\b/i.test(t) ||
      /\b\d+(?:[.,]\d+)?\s*(?:k|ktn|krton|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)\b/i.test(t) ||
      /\b(rolade|rollade|kornet|sosis|baso|bakso|beres|beras|brs|nugget|tempura|siomay|otak|kaki\s*naga|scallop|miniku|bratwurst|bratwust|cocktail|burger|patty|dimsum)\b/i.test(t);

    if (hasExplicitRevisiWord || hasOrderContextInReply) {
      return true;
    }

    const q = String(quotedMessageText || '').trim();
    const hasQuotedPoContext = Boolean(quotedInvoiceNo) ||
      /L-W\.A\.V\.I\.S|No\.?\s*Invoice|DAFTAR BARANG|Draft pesanan/i.test(q) ||
      (
        /\b\d+(?:[.,]\d+)?\s*(?:k|ktn|krton|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)\b/i.test(q) &&
        /\b(rolade|rollade|kornet|sosis|baso|bakso|beres|beras|brs|nugget|tempura|siomay|otak|kaki\s*naga|scallop|miniku|bratwurst|bratwust|cocktail|burger|patty|dimsum|po|order|pesanan)\b/i.test(q)
      );

    return hasQuotedPoContext;
  }

  /**
   * Klasifikasi Maksud Chat (Intent Recognition Lokal)
   * Mendukung query piutang, stok, faktur/invoice, revisi PO, kirim file PDF, sapaan/menu, dan fallback cerdas.
   */
  classifyIntent(text, products = []) {
    const clean = normalizeText(text);
    if (!clean) return 'UNKNOWN';

    const isPdfRequest = /\b(?:file\s*pdf|format\s*pdf|dokumen\s*pdf|cetak\s*pdf|unduh\s*pdf|download\s*pdf|pdf)\b/i.test(clean);

    // 1. Cek Pola Tanya Piutang / Minta File Dokumen PDF Piutang
    const piutangPattern = /\b(piutang|utang|bon|tagihan|sisa tagihan|sisa piutang|belum bayar)\b/i;
    if (piutangPattern.test(clean)) {
      if (isPdfRequest) {
        return 'SEND_PDF_RECEIVABLES';
      }
      return 'QUERY_RECEIVABLES';
    }

    // 2. Cek Pola Tanya Stok & Permintaan Dokumen PDF Stok:
    const stockExplicitPattern = /\b(stok|stock|sisa berapa|sisa stok|info stok|cek stok)\b|\b(ada|masih ada)\s+(ga|gak|nggak|kah|blm|belum|ndak|ora)\b/i;
    const readyWithContextPattern = /\bready\s+(stok|stock|ga|gak|nggak|kah|ta|po|dong|blm|belum)\b|\b(stok|stock|masih|apakah|apa)\s+ready\b/i;

    if (stockExplicitPattern.test(clean) || readyWithContextPattern.test(clean) || (isPdfRequest && /\b(master barang|daftar barang|katalog|stok|stock|barang)\b/i.test(clean))) {
      if (isPdfRequest) {
        return 'SEND_PDF_STOCK';
      }
      return 'QUERY_STOCK';
    }

    // Jika pesan mengandung kata 'ready' standalone, cek apakah diikuti produk nyata dari katalog
    if (/\bready\b/i.test(clean) && Array.isArray(products) && products.length > 0) {
      const prod = this.matchProductFromQuery(clean, products);
      if (prod) {
        return 'QUERY_STOCK';
      }
    }

    // 2B. Guard laporan klaim nota / selisih diskon / ongkos bongkar / BBM / SPG event (BUKAN revisi PO / query faktur)
    if (isNonOrderClaimOrCalcReport(text)) {
      return 'UNKNOWN';
    }

    // 3. Cek Pola Revisi PO / Tukar Barang / Hapus Barang / Tambah Barang / Pembatalan Lapangan
    const revisionPattern = /\b(revisi|d\s*revisi|direvisi|ubah|ganti|tambah|tambahkan|tambahan|kurang|batal|d\s*batalkan|dibatalkan|edit|tukar|hapus|d\s*hapus|buang|hilangkan|cancel|coret)\b[\s\S]*?\b(po|order|pesanan|k|karton|ktn|krton|krt|dus|box|jadi|pcs|pack|pak|bal|ball|roll|rol|dengan|ke|saja|aja)\b|\b(revisi|d\s*revisi|direvisi|ubah|ganti|tukar|hapus|batalkan|d\s*batalkan|dibatalkan|tambah|tambahkan|tambahan)\s*(?:po|item|barang|orderan|tambahan)?\b|^(?:tolong\s+|mohon\s+)?(?:tambah|tambahkan|tambahan)\b|\b(?:di\s*ganti|d\s*ganti|di\s*tukar|d\s*tukar|di\s*hapus|d\s*hapus|hapus\s*saja|dihapus\s*saja|di\s*buang|buang\s*saja|dibuang\s*saja|di\s*batalkan|d\s*batalkan|di\s*tambah(?:kan)?|lupa\s+(?:tdk|tidak|gk|ga|nggak)\s+d?\s*bawakan|(?:jadi\s+)?(?:tdk|tidak|gk|ga|nggak)\s+(?:d?\s*)?(?:terkirim|kebawa|jadi)|belum\s+sempat\s+(?:d?\s*)?(?:kirim|terkirim|bawa|bawakan))\b|\b(cuman|cuma|hanya|saja|sj|sja|harusnya)\b[\s\S]*?\b(po|order|pesanan|item|barang|k|ktn|karton|dus|box|pcs|pack|pak|bal|ball|roll|rol)\b|\b(po|order|pesanan)\b[\s\S]*?\b(cuman|cuma|hanya|saja|sj|sja|harusnya)\b/i;
    if (revisionPattern.test(clean)) {
      return 'REVISE_PO';
    }

    // 4. Cek Pola Rekap / Daftar Faktur Bulanan, List PO Aktif & Query Faktur Satuan
    const hasMonth = Boolean(extractMonthYear(clean));
    const isListOrRekap = /\b(list|daftar|rekap|semua|histori|riwayat)\b/i.test(clean);
    const hasExplicitInvNumber = /(?:faktur|invoice|nota|po|#)\s*(?:no|nomor|nomer|#)?\s*\d{2,6}\b/i.test(clean);
    const hasNominalRange = Boolean(extractNominalRange(clean));
    const hasLatestKeyword = /\b(terakhir|terbaru|paling\s+baru)\b/i.test(clean);
    const invoicePattern = /\b(faktur|invoice|nota)\b|\b(?:data|cek|tampilkan|tapilkan|lihat|info|kirimkan)\s+po\b|\b(?:list|daftar)\s+po\b|\bpo\s*(?:no|nomor|nomer|#)?\s*\d{2,6}\b/i;

    if (invoicePattern.test(clean) || isPdfRequest || (isListOrRekap && hasMonth)) {
      if (/\b(revisi|d\s*revisi|direvisi|ubah|ganti|tambah|tambahkan|kurang|batal|d\s*batalkan|dibatalkan|edit|tukar|hapus|dihapus|di\s*hapus|d\s*hapus|buang|dibuang|cancel|coret|cuman|cuma|hanya|saja|sj|sja|harusnya)\b/i.test(clean)) {
        return 'REVISE_PO';
      }

      // Deteksi pernyataan operasional internal bukan pertanyaan faktur (misal: "Untuk aw blm sy cetak invoice nya")
      const isStatusStatementAboutInvoice = !hasExplicitInvNumber && !isPdfRequest && !clean.includes('?') && (
        /\b(?:blm|belum|sdh|sudah|udah|lg|lagi|mau|akan|sedang|ntar|nanti)\s+(?:sy|saya|aku|ku|kami|kita)\b/i.test(clean) ||
        /\b(?:blm|belum|sdh|sudah|udah)\s+(?:di\s*)?(?:cetak|print|ttd|tandatangan|stempel|kasih|kirim|bawa|input|simpan|taruh)\b/i.test(clean)
      ) && !/\b(?:cek|lihat|tampilkan|tapilkan|info|detail|data|mana|berapa|list|daftar|rekap)\b/i.test(clean);

      if (isStatusStatementAboutInvoice) {
        return 'UNKNOWN';
      }

      if (isPdfRequest) {
        return 'SEND_PDF_INVOICE';
      }

      // Opsi A: Jika menyebut bulan (contoh: "list faktur mmm bulan november", "rekap faktur aw ff bulan ini") -> Rekap Bulanan
      if (hasMonth) {
        return 'LIST_MONTHLY_INVOICES';
      }

      // Jika menunjuk 1 faktur spesifik (nomor faktur, kisaran nominal "14jt an", atau kata "terakhir") -> Detail 1 Faktur
      if (hasExplicitInvNumber || hasNominalRange || hasLatestKeyword) {
        return 'QUERY_INVOICE';
      }

      // Default untuk nama toko tanpa bulan & tanpa nomor ("List PO AW FF", "daftar faktur aw", "faktur AW FF") -> Semua PO Belum Tuntas 3 Syarat
      return 'LIST_OPEN_POS';
    }

    // 5. Cek Pola Sapaan / Menu Bantuan / Pertanyaan Kemampuan AI
    // PENTING: Jangan anggap sapaan/fallback jika pesan mengandung kuantiti barang atau instruksi kirim PO!
    const hasOrderPattern = /\b\d+\s*(?:k|ktn|karton|dus|box|bal|roll|rol|pack|pak|pcs|bj|biji)\b/i.test(clean) ||
      /\.{2,}\s*\d+\s*[a-z]/i.test(clean) ||
      /\b(?:krm|kirim)\s+(?:bsk|besok|hari\s*ini|pagi|siang|sore)\b/i.test(clean);

    if (!hasOrderPattern) {
      const greetingPattern = /\b(halo|hello|pagi|siang|sore|malam|assalamualaikum|bantuan|menu|wavis|hai|bisa apa|bisa bantu apa|tugasmu|fungsi wavis|siapa kamu|fitur|cara pakai|standby)\b/i;
      if (greetingPattern.test(clean)) {
        return 'GREETING_MENU';
      }

      // 6. Cek Pola Pertanyaan / Instruksi Operasional Umum (Smart Fallback agar bot TIDAK BISU)
      const inquiryPattern = /\b(apakah|bisa|bisakah|tolong|bagaimana|gimana|tampilkan|kirimkan|cek|info|tanya|minta|adakah)\b|\?/i;
      if (inquiryPattern.test(clean)) {
        return 'SMART_FALLBACK';
      }
    }

    return 'UNKNOWN';
  }

  _matchesCustomerRootAlias(clean, rootAlias, customer) {
    if (!clean || !rootAlias || rootAlias.length < 2) return null;
    const esc = rootAlias.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/\s+/g, '\\s+');
    const rootPattern = new RegExp('(^|\\s)(' + esc + ')(?=\\s|$)', 'i');
    const m = clean.match(rootPattern);
    if (!m) return null;

    if (!isGenericCustomerToken(rootAlias)) {
      return { token: m[2], pos: m.index };
    }

    // Jika rootAlias kebetulan bertabrakan dengan slang chat (misal "lg" dari "LG FF" vs slang "lagi"),
    // wajib ada konteks pelanggan (FF/Frozen/Kota) ATAU kata perintah transaksi/piutang tanpa diikuti predikat slang.
    const cityWords = normalizeText(customer?.city || '').split(/\s+/).filter(w => w.length >= 3);
    const cityRegexPart = cityWords.length > 0 ? '|' + cityWords.map(w => w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|') : '';
    const storeContextPat = new RegExp(`(?:^|\\s)(?:${esc})\\s+(?:ff|frozen|food|store|mart|market${cityRegexPart})(?=\\s|$)`, 'i');
    if (storeContextPat.test(clean)) {
      return { token: m[2], pos: m.index };
    }

    const afterPredicatePat = new RegExp(`(?:^|\\s)(?:${esc})\\s+(?:apa|di|ke|mau|otw|sibuk|kosong|habis|jalan|makan|tidur|kerja|rusak|error|proses|kirim|bongkar|event|ramai|sepi|tutup|buka|libur|masuk|keluar|cari|cek|bikin|buat|ada|ga|gak|nggak|ndak|ora|aja|saja|nih|dong|banget|bgt)\\b`, 'i');
    if (afterPredicatePat.test(clean)) {
      return null;
    }

    const queryContextPat = new RegExp(`\\b(?:piutang|utang|bon|tagihan|faktur|invoice|nota|po|order|pesanan|revisi|pdf|list|daftar|rekap|toko|customer|pelanggan|dari|untuk|kirim|kirimkan|cek|tampilkan|lihat)\\b[\\s\\S]*?(?:^|\\s)(?:${esc})(?=\\s|$)`, 'i');
    if (queryContextPat.test(clean)) {
      return { token: m[2], pos: m.index };
    }

    return null;
  }

  /**
   * Cari SEMUA Pelanggan yang Cocok dari Teks Query beserta token yang cocok (urut kemunculan)
   */
  matchCustomersFromQuery(text, customers) {
    const clean = normalizeText(text);
    if (!clean || !Array.isArray(customers) || customers.length === 0) return [];

    const matches = [];
    const seenIds = new Set();
    const recordMatch = (c, tokenText, pos) => {
      if (!c) return;
      const key = c.id || normalizeText(c.customerName || c.name || c.aliasName || '');
      if (!key) return;
      if (seenIds.has(key)) {
        const existing = matches.find(m => m.key === key);
        if (existing && tokenText && !existing.matchedTokens.includes(tokenText)) {
          existing.matchedTokens.push(tokenText);
        }
        return;
      }
      seenIds.add(key);
      matches.push({
        key,
        customer: c,
        matchedTokens: tokenText ? [tokenText] : [],
        pos: typeof pos === 'number' && pos >= 0 ? pos : 999999,
      });
    };

    const rules = this.autoPoProcessor?.cachedRules || [];
    for (const rule of rules) {
      if (rule.type === 'customer_alias') {
        const kw = normalizeText(rule.keyword || '');
        if (kw.length >= 2) {
          const kwPattern = new RegExp('(^|\\s)(' + kw.replace(/\s+/g, '\\s+') + ')(?=\\s|$)', 'i');
          const m = clean.match(kwPattern);
          if (m) {
            const normMapped = normalizeText(rule.mappedValue || '');
            const mappedParts = (rule.mappedValue || '')
              .replace(/[()]/g, ' ')
              .split(/\s+/)
              .map(p => normalizeText(p))
              .filter(p => p.length >= 2 && !['ff', 'frozen', 'food', 'toko', 'cv', 'pt', 'ud'].includes(p));

            const found = customers.find(c => {
              if (rule.targetId && c.id === rule.targetId) return true;
              const cName = normalizeText(c.customerName || c.name || '');
              const cAlias = normalizeText(c.aliasName || c.alias || '');
              if (cName === normMapped || cAlias === normMapped) return true;
              if (cName.length >= 2 && (normMapped.includes(cName) || cName.includes(normMapped))) return true;
              if (cAlias.length >= 2 && (normMapped.includes(cAlias) || cAlias.includes(normMapped))) return true;
              for (const mp of mappedParts) {
                if (cName.includes(mp) || cAlias.includes(mp)) return true;
              }
              return false;
            });
            if (found) recordMatch(found, m[2], m.index);
          }
        }
      }
    }

    const initialsBlacklist = ['pak', 'mas', 'kak', 'bu', 'ibu', 'om', 'dan', 'ke', 'di', 'ada', 'ff', 'pt', 'cv', 'ud', 'tdk', 'd', 'yg'];

    for (const c of customers) {
      const alias = normalizeText(c.aliasName || c.alias || '');
      const name = normalizeText(c.customerName || c.name || '');
      const getInitials = (s) => s.split(/\s+/).filter(w => w.length > 0 && !['ff', 'frozen', 'food', 'cv', 'pt', 'toko', 'ud'].includes(w)).map(w => w[0]).join('');
      const aliasInitials = getInitials(alias);
      const nameInitials = getInitials(name);

      if (aliasInitials.length >= 2 && !initialsBlacklist.includes(aliasInitials)) {
        const initPat = new RegExp('(^|\\s)(' + aliasInitials + ')(?=\\s|$)', 'i');
        const m = clean.match(initPat);
        if (m) recordMatch(c, m[2], m.index);
      }
      if (nameInitials.length >= 2 && !initialsBlacklist.includes(nameInitials)) {
        const initPat = new RegExp('(^|\\s)(' + nameInitials + ')(?=\\s|$)', 'i');
        const m = clean.match(initPat);
        if (m) recordMatch(c, m[2], m.index);
      }
    }

    for (const c of customers) {
      const alias = normalizeText(c.aliasName || c.alias || '');
      if (alias.length >= 2) {
        const aliasPattern = new RegExp('(^|\\s)(' + alias.replace(/\s+/g, '\\s+') + ')(?=\\s|$)', 'i');
        const m = clean.match(aliasPattern);
        if (m) recordMatch(c, m[2], m.index);

        const rootAlias = alias.replace(/\b(ff|frozen|food)\b/g, '').trim();
        const rootMatch = this._matchesCustomerRootAlias(clean, rootAlias, c);
        if (rootMatch) recordMatch(c, rootMatch.token, rootMatch.pos);
      }
      const odooMain = normalizeText(c.odooNamePtSo || c.odooDeliveryAddressCvSo || '').split('(')[0].trim();
      if (odooMain.includes(' ') && odooMain.length >= 5) {
        const odooMainPat = new RegExp('(^|\\s)(' + odooMain.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/\s+/g, '\\s+') + ')(?=\\s|$)', 'i');
        const mo = clean.match(odooMainPat);
        if (mo) recordMatch(c, mo[2], mo.index);
      }
    }

    for (const c of customers) {
      const name = normalizeText(c.customerName || c.name || '');
      if (name.length >= 3 && !isGenericCustomerToken(name)) {
        const idx = clean.indexOf(name);
        if (idx !== -1) recordMatch(c, name, idx);
      }
      const rootName = name.replace(/\b(ff|frozen|food|toko|cv|pt)\b/g, '').trim();
      if (!isGenericCustomerToken(rootName)) {
        const rootPattern = new RegExp('(^|\\s)(' + rootName.replace(/\s+/g, '\\s+') + ')(?=\\s|$)', 'i');
        const mr = clean.match(rootPattern);
        if (mr) recordMatch(c, mr[2], mr.index);
      }
    }

    matches.sort((a, b) => a.pos - b.pos);
    return matches;
  }

  /**
   * Cari Pelanggan yang Cocok dari Teks Query
   * Cerdas & memahami akronim/singkatan (SJJ, MMM, AFM), aturan AI Knowledge,
   * nama toko alias, nama legal, dan membersihkan stop-words percakapan.
   */
  matchCustomerFromQuery(text, customers) {
    const clean = normalizeText(text);
    if (!clean || !Array.isArray(customers) || customers.length === 0) return null;

    // 0. Cek Engine Self-Learning (ESL) rules dari ai_knowledge_rules (misal 'SJJ' -> 'SURYANTO WIBISONO WIBOWO' / 'AD008', 'Pak Nardi' -> 'NARDI FF (NARDI)')
    const rules = this.autoPoProcessor?.cachedRules || [];
    for (const rule of rules) {
      if (rule.type === 'customer_alias') {
        const kw = normalizeText(rule.keyword || '');
        if (kw.length >= 2) {
          const kwPattern = new RegExp('(^|\\s)' + kw.replace(/\s+/g, '\\s+') + '(\\s|$)', 'i');
          if (kwPattern.test(clean)) {
            const normMapped = normalizeText(rule.mappedValue || '');
            const mappedParts = (rule.mappedValue || '')
              .replace(/[()]/g, ' ')
              .split(/\s+/)
              .map(p => normalizeText(p))
              .filter(p => p.length >= 2 && !['ff', 'frozen', 'food', 'toko', 'cv', 'pt', 'ud'].includes(p));

            const found = customers.find(c => {
              if (rule.targetId && c.id === rule.targetId) return true;
              const cName = normalizeText(c.customerName || c.name || '');
              const cAlias = normalizeText(c.aliasName || c.alias || '');

              // Exact match
              if (cName === normMapped || cAlias === normMapped) return true;
              // Bidirectional inclusion
              if (cName.length >= 2 && (normMapped.includes(cName) || cName.includes(normMapped))) return true;
              if (cAlias.length >= 2 && (normMapped.includes(cAlias) || cAlias.includes(normMapped))) return true;

              // Mapped parts match (misal 'NARDI FF (NARDI)' -> mp 'nardi' cocok dengan cName / cAlias 'nardi')
              for (const mp of mappedParts) {
                if (cName.includes(mp) || cAlias.includes(mp)) return true;
              }
              return false;
            });
            if (found) return found;
          }
        }
      }
    }

    // Blacklist inisial yang bertabrakan dengan kata umum / sapaan / partikel bahasa Indonesia
    const initialsBlacklist = ['pak', 'mas', 'kak', 'bu', 'ibu', 'om', 'dan', 'ke', 'di', 'ada', 'ff', 'pt', 'cv', 'ud'];

    // 1. Cek Initials / Singkatan / Akronim Nama Toko (misal "SUMBER JADI JAYA" -> "SJJ", "MAJU MARKET MANDIRI" -> "MMM")
    for (const c of customers) {
      const alias = normalizeText(c.aliasName || c.alias || '');
      const name = normalizeText(c.customerName || c.name || '');

      const getInitials = (s) => s.split(/\s+/).filter(w => w.length > 0 && !['ff', 'frozen', 'food', 'cv', 'pt', 'toko', 'ud'].includes(w)).map(w => w[0]).join('');
      const aliasInitials = getInitials(alias);
      const nameInitials = getInitials(name);

      if (aliasInitials.length >= 2 && !initialsBlacklist.includes(aliasInitials)) {
        const initPat = new RegExp('(^|\\s)' + aliasInitials + '(\\s|$)', 'i');
        if (initPat.test(clean)) return c;
      }
      if (nameInitials.length >= 2 && !initialsBlacklist.includes(nameInitials)) {
        const initPat = new RegExp('(^|\\s)' + nameInitials + '(\\s|$)', 'i');
        if (initPat.test(clean)) return c;
      }

      // Cek odooNamePtSo / odooDeliveryAddressCvSo jika ada (abaikan token generik spt 'frozen', 'jateng', kota, dll.)
      const odoo = normalizeText(c.odooNamePtSo || c.odooDeliveryAddressCvSo || '');
      if (odoo.length >= 3) {
        const odooParts = odoo.split(/\s+/);
        for (const op of odooParts) {
          if (op.length >= 3 && !isGenericCustomerToken(op)) {
            const opPat = new RegExp('(^|\\s)' + op + '(\\s|$)', 'i');
            if (opPat.test(clean)) return c;
          }
        }
      }
    }

    // 2. Cek Exact Alias (e.g. 'aw ff', 'griya ff', 'afm', 'sumber jadi jaya')
    for (const c of customers) {
      const alias = normalizeText(c.aliasName || c.alias || '');
      if (alias.length >= 2) {
        const aliasPattern = new RegExp('(^|\\s)' + alias.replace(/\s+/g, '\\s+') + '(\\s|$)', 'i');
        if (aliasPattern.test(clean)) return c;

        // Root alias tanpa 'ff' / 'frozen food' (termasuk guard kontekstual untuk singkatan seperti "lg" -> "LG FF")
        const rootAlias = alias.replace(/\b(ff|frozen|food)\b/g, '').trim();
        if (this._matchesCustomerRootAlias(clean, rootAlias, c)) return c;
      }
      const odooMain = normalizeText(c.odooNamePtSo || c.odooDeliveryAddressCvSo || '').split('(')[0].trim();
      if (odooMain.includes(' ') && odooMain.length >= 5) {
        const odooMainPat = new RegExp('(^|\\s)' + odooMain.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/\s+/g, '\\s+') + '(\\s|$)', 'i');
        if (odooMainPat.test(clean)) return c;
      }
    }

    // 3. Cek Nama Pelanggan (e.g. 'aw frozen food', 'suryanto wibisono')
    for (const c of customers) {
      const name = normalizeText(c.customerName || c.name || '');
      if (name.length >= 3 && !isGenericCustomerToken(name) && clean.includes(name)) return c;
      const rootName = name.replace(/\b(ff|frozen|food|toko|cv|pt)\b/g, '').trim();
      if (!isGenericCustomerToken(rootName)) {
        const rootPattern = new RegExp('(^|\\s)' + rootName + '(\\s|$)', 'i');
        if (rootPattern.test(clean)) return c;
      }
    }

    // 4. Word overlap fallback (abaikan kata umum & stop words percakapan + token generik toko/kota)
    const stopWords = [
      'wavis', 'kirimkan', 'kirim', 'kartu', 'piutang', 'utang', 'bon', 'tagihan',
      'dari', 'untuk', 'toko', 'pelanggan', 'cek', 'lihat', 'tampilkan', 'buka',
      'minta', 'tolong', 'dong', 'saya', 'ingin', 'mau', 'mas', 'pak', 'kak',
      'nya', 'ya', 'info', 'siang', 'pagi', 'sore', 'malam', 'halo', 'assalamualaikum'
    ];
    const words = clean.split(/\s+/).filter(w => !stopWords.includes(w) && !isGenericCustomerToken(w) && w.length >= 2);
    for (const c of customers) {
      const name = normalizeText(c.customerName || c.name || '');
      const alias = normalizeText(c.aliasName || c.alias || '');
      const cWords = (name + ' ' + alias).split(/\s+/).filter(w => !isGenericCustomerToken(w));
      for (const qw of words) {
        if (cWords.includes(qw)) return c;
      }
    }

    return null;
  }

  /**
   * Cari Produk yang Cocok dari Teks Query
   */
  _scoreProductsForQuery(text, products) {
    let prep = String(text || '')
      .toLowerCase()
      .replace(/[•●○◦▪▫‣⁃]/g, ' ')
      .replace(/\b(\d+)\s*(gr|gram|g|kg)\b/gi, '$1 $2')
      .replace(/\b(fiva|fv)\b/gi, ' ')
      .replace(/\b(beres|beras)\b/gi, 'brs')
      .replace(/\bbratwust\b/gi, 'bratwurst')
      .replace(/\brolade\b/gi, 'rollade')
      .replace(/\b(?:cooktail|coctail|cocktil)\b/gi, 'cocktail');

    const clean = normalizeText(prep);
    if (!clean || !Array.isArray(products) || products.length === 0) return [];

    // Buang stop words & satuan gramatur
    const cleanWords = clean
      .replace(/\b(stok|stock|ready|sisa|berapa|ada|ga|gak|masih|ya|mas|pak|dong|gr|gram|g|kg|fiva|fv|keseluruhan|seluruh|semua|total|rekap|global|gudang|fisik|semuanya)\b/g, ' ')
      .replace(/\s+/g, ' ')
      .trim()
      .split(/\s+/)
      .filter(w => w.length >= 2 || /^\d+$/.test(w));

    if (cleanWords.length === 0) return null;

    const qHasBrs = cleanWords.includes('brs');
    const qHasRollade = cleanWords.includes('rollade');
    const qHasKornet = cleanWords.includes('kornet') || cleanWords.includes('cornet');
    const qHasBratwurst = cleanWords.includes('bratwurst');
    const qHasBakso = cleanWords.includes('bakso') || cleanWords.includes('baso');
    const qHasSosis = !qHasBrs && cleanWords.includes('sosis');

    const qHasMerah = cleanWords.includes('merah');
    const qHasCoklat = cleanWords.includes('coklat') || cleanWords.includes('cklt');
    const qHasAyam = cleanWords.includes('ayam') || cleanWords.includes('ay');
    const qHasSapi = cleanWords.includes('sapi') || cleanWords.includes('sp');
    const qHasOri = cleanWords.includes('ori') || cleanWords.includes('original');
    const qHasMini = cleanWords.includes('mini');
    const qHasRoll = cleanWords.includes('roll') || cleanWords.includes('rol');
    const qHasLoyang = cleanWords.includes('loyang');
    const qHasLuncheon = cleanWords.includes('luncheon');

    const qHas7 = cleanWords.includes('7') || cleanWords.includes('7s');
    const qHas13 = cleanWords.includes('13') || cleanWords.includes('13s');
    const qHas24 = cleanWords.includes('24') || cleanWords.includes('24s');

    const qWeights = cleanWords.filter(w => ['115', '215', '250', '400', '500', '1000'].includes(w));

    const scored = [];
    for (const p of products) {
      const rawPName = (p.productName || p.name || '').replace(/\b(\d+)\s*(gr|gram|g|kg)\b/gi, '$1 $2');
      const pName = normalizeText(rawPName);
      const pWords = pName.split(/\s+/);
      let score = 0;
      for (const qw of cleanWords) {
        if (pWords.includes(qw)) {
          score += 5;
        } else if (pName.includes(qw)) {
          score += 2;
        }
      }

      // Domain contrast penalty & bonus
      if (qHasBrs) {
        if (pWords.includes('brs') || pName.includes('brs')) score += 10;
        else score -= 15;
      }
      if (qHasRollade) {
        if (pWords.includes('rollade') || pName.includes('rollade')) score += 10;
        else score -= 20;
      }
      if (qHasKornet) {
        if (pWords.includes('kornet') || pName.includes('kornet')) score += 10;
        else score -= 20;
      }
      if (qHasBratwurst) {
        if (pWords.includes('bratwurst') || pName.includes('bratwurst')) score += 10;
        else score -= 20;
      }
      if (qHasBakso) {
        if (pWords.includes('bakso') || pName.includes('bakso')) score += 10;
        else score -= 20;
      }
      if (qHasSosis) {
        if (pWords.includes('sosis') || pName.includes('sosis')) score += 10;
        else score -= 20;
      }
      if (qHasMerah) {
        if (pWords.includes('merah') || pName.includes('merah')) score += 12;
        else if (pWords.includes('coklat') || pName.includes('coklat')) score -= 20;
      } else if (qHasCoklat || (qHasBrs && (qHasSapi || qHasOri))) {
        // Beres Sapi / Beres Ori tanpa "merah" -> BRS COKLAT
        if (pWords.includes('coklat') || pName.includes('coklat')) score += 12;
        else if (pWords.includes('merah') || pName.includes('merah')) score -= 18;
      }

      if (!qHasBrs) {
        if (qHasAyam) {
          if (pWords.includes('ayam') || pName.includes('ayam')) score += 10;
          else if (pWords.includes('sapi') || pName.includes('sapi')) score -= 15;
        }
        if (qHasSapi) {
          if (pWords.includes('sapi') || pName.includes('sapi')) score += 10;
          else if (pWords.includes('ayam') || pName.includes('ayam')) score -= 15;
        }
      } else {
        // Untuk BRS, "sapi" bukan pembeda antar BRS Merah/Coklat (tetap cocok ke BRS COKLAT)
        if (qHasAyam && pWords.includes('ayam')) score += 8;
      }

      if (qHasMini) {
        if (pWords.includes('mini')) score += 10;
        else if (pWords.includes('ori') || pWords.includes('original')) score -= 12;
      } else if (qHasOri) {
        if (pWords.includes('ori') || pWords.includes('original')) score += 10;
        else if (pWords.includes('mini')) score -= 12;
      }

      if (qHasRoll) {
        if (pWords.includes('roll') || pWords.includes('rol')) score += 10;
        else if (pWords.includes('loyang')) score -= 12;
      }
      if (qHasLoyang) {
        if (pWords.includes('loyang')) score += 10;
        else score -= 12;
      }
      if (qHasLuncheon) {
        if (pWords.includes('luncheon')) score += 10;
        else score -= 12;
      }

      // Size number contrast penalty & bonus (7 vs 13 vs 24)
      if (qHas7) {
        if (pWords.includes('7') || pWords.includes('7s') || /\b7s?\b/i.test(pName)) score += 20;
        if (pWords.includes('13') || pWords.includes('13s') || pWords.includes('24') || pWords.includes('24s') || pName.includes('13s') || pName.includes('24s')) score -= 30;
      }
      if (qHas13) {
        if (pWords.includes('13') || pWords.includes('13s') || /\b13s?\b/i.test(pName)) score += 20;
        if (pWords.includes('7') || pWords.includes('7s') || pWords.includes('24') || pWords.includes('24s') || pName.includes('7s') || pName.includes('24s')) score -= 30;
      }
      if (qHas24) {
        if (pWords.includes('24') || pWords.includes('24s') || /\b24s?\b/i.test(pName)) score += 20;
        if (pWords.includes('7') || pWords.includes('7s') || pWords.includes('13') || pWords.includes('13s') || pName.includes('7s') || pName.includes('13s')) score -= 30;
      }

      // Weight disambiguation (250g vs 400g vs 500g vs 1000g vs 115g)
      const pWeights = pWords.filter(w => ['115', '215', '250', '400', '500', '1000'].includes(w));
      if (qWeights.length > 0 && pWeights.length > 0) {
        const weightMatched = qWeights.some(w => pWeights.includes(w));
        score += weightMatched ? 15 : -25;
      }
      if (pName.includes('115') && !cleanWords.includes('115') && !cleanWords.includes('8')) {
        score -= 20;
      }

      if (score >= 5) {
        scored.push({ product: p, score });
      }
    }

    scored.sort((a, b) => b.score - a.score);
    return scored;
  }

  matchProductFromQuery(text, products) {
    const scored = this._scoreProductsForQuery(text, products);
    return scored.length > 0 ? scored[0].product : null;
  }

  /**
   * Cari SEMUA varian produk yang cocok dengan query (Opsi A - tampilkan semua varian sejenis di PNG cek stok)
   */
  matchProductsFromQuery(text, products) {
    const scored = this._scoreProductsForQuery(text, products);
    if (scored.length === 0) return [];
    const topScore = scored[0].score;
    const minAccept = Math.max(5, topScore - 3);
    const seenKeys = new Set();
    const results = [];
    for (const entry of scored) {
      if (entry.score < minAccept) break;
      const p = entry.product;
      const ki = String(p.kodeInduk || p.kode_induk || p.id || '').trim().toUpperCase();
      if (!ki || seenKeys.has(ki)) continue;
      seenKeys.add(ki);
      results.push(p);
    }
    return results;
  }

  /**
   * Menjawab Pertanyaan Piutang
   */
  /**
   * Mengumpulkan & menyinkronkan data Kartu Piutang satu pelanggan:
   * - Sumber utama status & daftar tagihan mengikuti koleksi `receivables` (Menu Kartu Piutang),
   *   diperkaya dengan status `PAID` / `isLocked` / `DIPINDAH` / retur dari `transactions`.
   * - Faktur baru berstatus `PENDING` (belum DIKIRIM & belum masuk `receivables`) tetap ikut dimunculkan.
   * - Faktur lama berstatus `DIKIRIM` yang sudah tidak ada di `receivables` (mis. #434/#436/#449/#465) DIABAIKAN aman.
   */
  async _collectReceivablesSummary(text) {
    await this.autoPoProcessor.refreshCacheIfNeeded();
    const customers = this.autoPoProcessor.cachedCustomers || [];
    const matchedCustomer = this.matchCustomerFromQuery(text, customers);
    if (!matchedCustomer) {
      return { matchedCustomer: null };
    }

    const custName = matchedCustomer.customerName || 'PELANGGAN';
    const alias = matchedCustomer.aliasName ? ` (${matchedCustomer.aliasName})` : '';
    const db = this.firebaseAdapter?.db || this.firebaseAdapter?.clientDb;

    let allCustomerTransactions = [];
    let receivablesDocs = [];

    if (!db && this.mockInvoices) {
      const cNameNorm = normalizeText(matchedCustomer.customerName || matchedCustomer.name || '');
      const cAliasNorm = normalizeText(matchedCustomer.aliasName || matchedCustomer.alias || '');
      allCustomerTransactions = Object.values(this.mockInvoices).filter(inv => {
        const invCust = normalizeText(inv.customerName || '');
        const invAlias = normalizeText(inv.aliasName || '');
        return (cNameNorm && (invCust.includes(cNameNorm) || cNameNorm.includes(invCust))) ||
               (cAliasNorm && (invAlias.includes(cAliasNorm) || cAliasNorm.includes(invAlias) || invCust.includes(cAliasNorm)));
      });
      if (Array.isArray(this.mockReceivables)) {
        const candNames = new Set([
          normalizeText(matchedCustomer.aliasName || ''),
          normalizeText(matchedCustomer.customerName || ''),
        ].filter(Boolean));
        receivablesDocs = this.mockReceivables.filter(r => candNames.has(normalizeText(r.toko || r.customerName || '')));
      }
    }

    const queryCol = async (colName, field, val) => {
      if (!val || !db) return [];
      if (this.firebaseAdapter?.mode === 'admin') {
        const snap = await db.collection(colName).where(field, '==', val).get();
        return snap.docs.map(d => ({ id: d.id, ...d.data() }));
      } else if (this.firebaseAdapter?.clientSdk) {
        const { collection, query, where, getDocs } = this.firebaseAdapter.clientSdk;
        const snap = await getDocs(query(collection(db, colName), where(field, '==', val)));
        return snap.docs.map(d => ({ id: d.id, ...d.data() }));
      }
      return [];
    };

    const queryIn = async (colName, field, vals) => {
      const cleanVals = Array.from(new Set((vals || []).filter(Boolean)));
      if (!db || cleanVals.length === 0) return [];
      const results = [];
      for (let i = 0; i < cleanVals.length; i += 10) {
        const chunk = cleanVals.slice(i, i + 10);
        if (this.firebaseAdapter?.mode === 'admin') {
          const snap = await db.collection(colName).where(field, 'in', chunk).get();
          snap.docs.forEach(d => results.push({ id: d.id, ...d.data() }));
        } else if (this.firebaseAdapter?.clientSdk) {
          const { collection, query, where, getDocs } = this.firebaseAdapter.clientSdk;
          const snap = await getDocs(query(collection(db, colName), where(field, 'in', chunk)));
          snap.docs.forEach(d => results.push({ id: d.id, ...d.data() }));
        }
      }
      return results;
    };

    if (db) {
      if (matchedCustomer.id) {
        allCustomerTransactions = await queryCol('transactions', 'customerId', matchedCustomer.id);
      }
      if (allCustomerTransactions.length === 0 && matchedCustomer.customerName) {
        allCustomerTransactions = await queryCol('transactions', 'customerName', matchedCustomer.customerName);
      }
      if (allCustomerTransactions.length === 0 && matchedCustomer.aliasName) {
        allCustomerTransactions = await queryCol('transactions', 'aliasName', matchedCustomer.aliasName);
      }

      // Ambil juga dokumen langsung dari koleksi `receivables` (Menu Kartu Piutang) agar input manual maupun tagihan resmi 100% sinkron
      const cAlias = (matchedCustomer.aliasName || '').trim();
      const cFull = (matchedCustomer.customerName || '').trim();
      const tokoCandidates = [
        cAlias,
        cFull,
        cAlias.toUpperCase(),
        cFull.toUpperCase(),
        cAlias && cFull ? `${cAlias} (${cFull})` : '',
        cAlias && cFull ? `${cFull} (${cAlias})` : '',
      ].filter(Boolean);
      receivablesDocs = await queryIn('receivables', 'toko', tokoCandidates);
    }

    // Gabungkan transactions + lookup map berdasarkan nomor invoice
    const txByCleanNo = {};
    allCustomerTransactions.forEach(tr => {
      const k = String(tr.invoiceNo || tr.id || '').replace(/#/g, '').trim();
      if (k) txByCleanNo[k] = tr;
    });

    // Jika ada noInvoice dari `receivables` yang belum termuat di allCustomerTransactions (mis. customerId kosong / manual), cek transactions-nya
    if (db && receivablesDocs.length > 0) {
      const missingInvKeys = receivablesDocs
        .map(r => String(r.noInvoice || '').replace(/#/g, '').trim())
        .filter(k => k && !txByCleanNo[k]);
      if (missingInvKeys.length > 0) {
        const extraTxs = await queryIn('transactions', 'invoiceNo', missingInvKeys);
        extraTxs.forEach(tr => {
          const k = String(tr.invoiceNo || tr.id || '').replace(/#/g, '').trim();
          if (k && !txByCleanNo[k]) {
            txByCleanNo[k] = tr;
            allCustomerTransactions.push(tr);
          }
        });
      }
    }

    // Urutkan transaksi dari yang terbaru ke terlama untuk pencarian pembayaran terakhir
    allCustomerTransactions.sort((a, b) => {
      const getSec = (x) => {
        if (!x) return 0;
        if (x.date?._seconds) return x.date._seconds;
        if (x.date?.toDate) return x.date.toDate().getTime() / 1000;
        if (x.createdAt?._seconds) return x.createdAt._seconds;
        return new Date(x.date || x.createdAt || 0).getTime() / 1000;
      };
      return getSec(b) - getSec(a);
    });

    // Bangun receivablesMap dari helper + overlay hasil query langsung Menu Kartu Piutang
    const receivablesMap = await this._fetchReceivablesByInvoiceMap(db, allCustomerTransactions);
    receivablesDocs.forEach(r => {
      const k = String(r.noInvoice || '').replace(/#/g, '').trim();
      if (k) receivablesMap[k] = r;
    });

    // Gabungkan semua sumber kandidat piutang:
    // 1) Semua faktur yang ada di Menu Kartu Piutang (receivablesMap), diperkaya dengan data transaksi jika ada
    // 2) Faktur baru berstatus bukan 'DIKIRIM' (termasuk PENDING / PARSIAL) yang belum tersinkron ke Menu Kartu Piutang
    // -> Faktur lama 'DIKIRIM' yang sudah tidak ada di `receivables` TIDAK ikut dimasukkan!
    const hasReceivablesTruth = Boolean(db || Array.isArray(this.mockReceivables));
    const candidateMap = {};

    if (hasReceivablesTruth) {
      // A. Dari Menu Kartu Piutang (receivables)
      Object.entries(receivablesMap).forEach(([cleanNo, rec]) => {
        if (!cleanNo || !rec) return;
        if (txByCleanNo[cleanNo]) {
          candidateMap[cleanNo] = txByCleanNo[cleanNo];
        } else {
          candidateMap[cleanNo] = {
            id: `rec_${rec.id || cleanNo}`,
            invoiceNo: cleanNo,
            customerName: rec.toko || custName,
            aliasName: matchedCustomer.aliasName || rec.toko || '',
            city: rec.kota || matchedCustomer.city || 'SEMARANG',
            deliveryDate: rec.tglKirim || null,
            date: rec.tglKirim || rec.createdAt || null,
            grandTotal: Number(rec.nominal) || 0,
            returnAmount: Number(rec.returnAmount) || 0,
            status: 'DIKIRIM',
            statusTransfer: rec.isLunas ? 'PAID' : 'UNPAID',
            isLocked: Boolean(rec.isLocked),
            note: rec.keterangan || '',
            _fromReceivablesOnly: true
          };
        }
      });

      // B. Dari Transaksi yang masih PENDING / belum DIKIRIM (meskipun belum ada di `receivables`)
      allCustomerTransactions.forEach(tr => {
        const cleanNo = String(tr.invoiceNo || tr.id || '').replace(/#/g, '').trim();
        if (!cleanNo || candidateMap[cleanNo]) return;
        const st = String(tr.status || '').toUpperCase();
        if (st !== 'DIKIRIM') {
          candidateMap[cleanNo] = tr;
        }
      });
    } else {
      allCustomerTransactions.forEach(tr => {
        const cleanNo = String(tr.invoiceNo || tr.id || '').replace(/#/g, '').trim();
        if (cleanNo) candidateMap[cleanNo] = tr;
      });
    }

    const candidateInvoices = Object.values(candidateMap);

    // Filter hanya faktur belum lunas & dicicil (abaikan DIPINDAH / LOCKED / PAID / tagihan <= 0)
    const unpaidInvoices = candidateInvoices
      .filter(inv => {
        if (inv.isLocked === true) return false;
        const status = (inv.status || '').toUpperCase();
        const note = (inv.note || '').toUpperCase();
        const isMoved = status === 'DIPINDAH' ||
          note.startsWith('DIPINDAH') ||
          Boolean(inv.movedToInvoice) ||
          (Array.isArray(inv.movedItems) && inv.movedItems.length > 0) ||
          (Number(inv.grandTotal) || 0) <= 0;
        if (isMoved) return false;
        const paySummary = this._resolveInvoicePaymentSummary(inv, receivablesMap);
        return !paySummary.isLocked && !paySummary.isPaid && paySummary.netTotal > 0 && paySummary.remaining > 1;
      })
      .map(inv => {
        const paySummary = this._resolveInvoicePaymentSummary(inv, receivablesMap);
        const rec = paySummary.rec;
        const paymentDates = [];
        if (rec && Array.isArray(rec.payments)) {
          rec.payments.forEach(p => { if (p?.date) paymentDates.push(p.date); });
        } else if (inv.transferBankDetails?.transferDate || inv.transferDate) {
          paymentDates.push(inv.transferBankDetails?.transferDate || inv.transferDate);
        }
        return {
          ...inv,
          _resolvedNetTotal: paySummary.netTotal,
          _resolvedPaid: paySummary.paid,
          _resolvedRemaining: paySummary.remaining,
          _paymentDates: paymentDates
        };
      });

    // Urutkan faktur dari nomor invoice terkecil ke terbesar
    unpaidInvoices.sort((a, b) => {
      const numA = parseInt(String(a.invoiceNo || a.id || '').replace(/\D/g, ''), 10) || 0;
      const numB = parseInt(String(b.invoiceNo || b.id || '').replace(/\D/g, ''), 10) || 0;
      return numA - numB;
    });

    const totalRemaining = unpaidInvoices.reduce((acc, inv) => acc + (inv._resolvedRemaining || 0), 0);

    // Cari info cicilan / pembayaran terakhir yang valid (dari gabungan transactions + candidateMap berbayar)
    const paySearchPool = [...allCustomerTransactions];
    receivablesDocs.forEach(r => {
      const k = String(r.noInvoice || '').replace(/#/g, '').trim();
      if (k && !txByCleanNo[k] && (r.isLunas || Number(r.paidAmount) > 0 || (Array.isArray(r.payments) && r.payments.length > 0))) {
        paySearchPool.push({
          invoiceNo: k,
          date: r.tglKirim || r.createdAt || null,
          isLocked: Boolean(r.isLocked),
          statusTransfer: r.isLunas ? 'PAID' : 'PARTIAL',
          paidAmount: r.paidAmount || 0,
        });
      }
    });
    const lastPaymentInfo = this._findLastValidPaymentInfo(paySearchPool, receivablesMap);

    return {
      matchedCustomer,
      custName,
      alias,
      allCustomerTransactions,
      receivablesMap,
      unpaidInvoices,
      totalRemaining,
      lastPaymentInfo
    };
  }

  _formatReceivablesTextSummary({ matchedCustomer, custName, alias, unpaidInvoices, totalRemaining, lastPaymentInfo }, senderName = 'Kak') {
    if (!matchedCustomer) {
      return `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `Halo ${senderName}! Untuk mengecek kartu piutang, mohon sebutkan nama toko / pelanggannya ya.\n\n` +
        `💡 *Contoh:* ketik \`piutang AFM\` atau \`tagihan Maju Market\`.`;
    }

    const formatPayDate = (dates) => {
      for (const raw of (dates || [])) {
        if (!raw) continue;
        if (typeof raw === 'string') {
          const trimmed = raw.trim();
          if (/^\d{2}\/\d{2}\/\d{4}/.test(trimmed)) return ` (Tgl: ${trimmed})`;
          const d = new Date(trimmed);
          if (!isNaN(d.getTime())) {
            return ` (Tgl: ${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()})`;
          }
        } else if (raw?._seconds) {
          const d = new Date(raw._seconds * 1000);
          if (!isNaN(d.getTime())) {
            return ` (Tgl: ${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()})`;
          }
        } else if (typeof raw?.toDate === 'function') {
          const d = raw.toDate();
          if (d && !isNaN(d.getTime())) {
            return ` (Tgl: ${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()})`;
          }
        }
      }
      return '';
    };

    let lastPayStr = '-';
    if (lastPaymentInfo && lastPaymentInfo.amount > 0) {
      const tgl = formatPayDate(lastPaymentInfo.dates);
      const bName = lastPaymentInfo.bank ? ` via ${lastPaymentInfo.bank}` : '';
      lastPayStr = `Rp ${Math.round(lastPaymentInfo.amount || 0).toLocaleString('id-ID')}${tgl}${bName}`;
    }

    let resText = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    resText += `Halo ${senderName}! Berikut ringkasan kartu piutang untuk *${custName}${alias}*:\n\n`;
    resText += `💳 *Total Sisa Piutang:* *Rp ${Math.round(totalRemaining || 0).toLocaleString('id-ID')}*\n`;
    resText += `📑 *Jumlah Faktur Belum Lunas:* ${unpaidInvoices.length} Invoice\n`;
    resText += `🗓️ *Cicilan / Pembayaran Terakhir:* ${lastPayStr}\n\n`;

    if (unpaidInvoices.length > 0) {
      resText += `*Daftar Faktur Belum Lunas:*\n`;
      unpaidInvoices.forEach((inv) => {
        const netTotal = inv._resolvedNetTotal || 0;
        const paid = inv._resolvedPaid || 0;
        const remRound = Math.round(inv._resolvedRemaining || 0);
        if (paid > 0) {
          resText += `• #${inv.invoiceNo || inv.id}: *Sisa Rp ${remRound.toLocaleString('id-ID')}* _(Tagihan Rp ${Math.round(netTotal).toLocaleString('id-ID')}, Terbayar Rp ${Math.round(paid).toLocaleString('id-ID')})_\n`;
        } else {
          resText += `• #${inv.invoiceNo || inv.id}: Sisa Rp ${remRound.toLocaleString('id-ID')}\n`;
        }
      });
    } else {
      resText += `🎉 *STATUS: SEMUA FAKTUR SUDAH LUNAS!* ✅\n`;
      resText += `Alhamdulillah, toko ini tidak memiliki sisa tunggakan tagihan saat ini.\n`;
    }

    resText += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    const footerCtx = unpaidInvoices.length > 0 ? 'RECEIVABLES_WITH_DEBT' : 'RECEIVABLES_LUNAS';
    resText += this.generateSmartFooter(footerCtx, { senderName, hasDebt: unpaidInvoices.length > 0, customerName: custName });
    return resText;
  }

  async handleReceivablesQuery(text, senderName = 'Kak') {
    try {
      const summary = await this._collectReceivablesSummary(text);
      return this._formatReceivablesTextSummary(summary, senderName);
    } catch (e) {
      console.error('[WAVIS RECEIVABLES ERROR]', e.message);
      return `🤖 *[L-W.A.V.I.S]*\nMaaf ${senderName}, terjadi kendala saat membaca database piutang. Silakan ulangi sesaat lagi ya.`;
    }
  }

  /**
   * Menjawab Pertanyaan Kartu Piutang dengan Foto PNG Resmi + Ringkasan Teks sebagai Caption (1 Gelembung Chat)
   */
  async handleReceivablesQueryWithImage(text, senderName = 'Kak') {
    try {
      const summary = await this._collectReceivablesSummary(text);
      const replyText = this._formatReceivablesTextSummary(summary, senderName);

      if (!summary.matchedCustomer || !summary.unpaidInvoices || summary.unpaidInvoices.length === 0) {
        return { reply: replyText, image: null };
      }

      let pngBuffer = null;
      try {
        pngBuffer = await WavisPdfGenerator.generateReceivablesPng({
          customer: summary.matchedCustomer,
          unpaidInvoices: summary.unpaidInvoices,
          totalDebt: summary.totalRemaining,
        });
      } catch (pngErr) {
        console.warn('[WAVIS RECEIVABLES PNG WARN]', pngErr.message);
      }

      if (!pngBuffer) {
        return { reply: replyText, image: null };
      }

      const safeAlias = (summary.matchedCustomer.aliasName || summary.matchedCustomer.customerName || 'Customer')
        .replace(/[^a-zA-Z0-9]/g, '_');

      return {
        reply: replyText,
        image: {
          buffer: pngBuffer,
          mimetype: 'image/png',
          fileName: `Kartu_Piutang_${safeAlias}.png`,
          caption: replyText,
        },
      };
    } catch (e) {
      console.error('[WAVIS RECEIVABLES WITH IMAGE ERROR]', e.message);
      return {
        reply: `🤖 *[L-W.A.V.I.S]*\nMaaf ${senderName}, terjadi kendala saat membaca database piutang. Silakan ulangi sesaat lagi ya.`,
        image: null,
      };
    }
  }

  async _collectStockSummary(text, senderName = 'Kak') {
    await this.autoPoProcessor.refreshCacheIfNeeded(true);
    const products = this.autoPoProcessor.cachedProducts || [];
    const clean = normalizeText(text);

    // 1. Cek Pertanyaan STOK KESELURUHAN / TOTAL GUDANG
    const isOverall = /\b(keseluruhan|seluruh|semua|total|rekap|global|gudang fisik|fisik gudang|semuanya)\b/i.test(clean);
    if (isOverall && products.length > 0) {
      // Kelompokkan produk berdasarkan kodeInduk agar produk fisik yang sama tidak dihitung dobel
      // (contoh: KAL-400 & KAL-400-2 memiliki fisik sama 480 pcs / 24 ktn, hanya beda tier harga)
      const parentGroups = new Map();
      for (const p of products) {
        const ki = (p.kodeInduk || p.kode_induk || p.id || '').trim().toUpperCase();
        if (!parentGroups.has(ki)) {
          parentGroups.set(ki, []);
        }
        parentGroups.get(ki).push(p);
      }

      let totalPcs = 0;
      let totalKtn = 0;
      const readyList = [];
      const emptyList = [];
      const dedupProducts = [];

      for (const [ki, variantList] of parentGroups.entries()) {
        const primaryProd = variantList.find(v => !String(v.id || '').endsWith('-2') && !String(v.id || '').endsWith('-3')) || variantList[0];
        dedupProducts.push(primaryProd);
        const stock = Number(primaryProd.stock) || 0;
        const isi = Number(primaryProd.isiKarton) || 15;
        const ktn = isi > 0 ? (stock / isi) : 0;

        totalPcs += stock;
        totalKtn += ktn;

        let displayName = primaryProd.productName || primaryProd.name || ki;
        if (displayName.includes(' 2 400G')) displayName = displayName.replace(' 2 400G', ' 400 G');
        if (displayName.includes(' 2 500G')) displayName = displayName.replace(' 2 500G', ' 500 G');

        const prices = Array.from(new Set(variantList.map(v => Number(v.price) || 0).filter(pr => pr > 0))).sort((a, b) => a - b);
        let priceStr = '';
        if (prices.length === 1) {
          priceStr = `Rp ${Math.round(prices[0]).toLocaleString('id-ID')}`;
        } else if (prices.length > 1) {
          priceStr = `Rp ${Math.round(prices[0]).toLocaleString('id-ID')} - Rp ${Math.round(prices[prices.length - 1]).toLocaleString('id-ID')}`;
        }

        if (stock > 0) {
          readyList.push({
            name: displayName,
            stock,
            ktn,
            priceStr
          });
        } else {
          emptyList.push({ name: displayName });
        }
      }

      readyList.sort((a, b) => b.stock - a.stock);

      let resText = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
      resText += `Halo ${senderName}! Berikut rekap ketersediaan stok fisik gudang saat ini:\n\n`;
      resText += `📊 *RINGKASAN TOTAL GUDANG:*\n`;
      resText += `• Total Produk Terdaftar: ${products.length} SKU (${parentGroups.size} Produk Induk Fisik)\n`;
      resText += `• Total Fisik Gudang: *~${Math.round(totalKtn)} Karton* (${totalPcs.toLocaleString('id-ID')} pcs)\n`;
      resText += `• Produk Fisik Ready: *${readyList.length} Item*\n`;
      resText += `• Produk Fisik Kosong: *${emptyList.length} Item*\n\n`;

      if (readyList.length > 0) {
        resText += `📦 *Top ${Math.min(5, readyList.length)} Produk Paling Ready:*\n`;
        const numEmojis = ['1️⃣', '2️⃣', '3️⃣', '4️⃣', '5️⃣'];
        readyList.slice(0, 5).forEach((p, idx) => {
          const emoji = numEmojis[idx] || `${idx + 1}.`;
          const prc = p.priceStr ? ` @${p.priceStr}` : '';
          resText += `${emoji} *${p.name}*\n   ↳ ${Math.round(p.ktn * 10) / 10} Ktn (${p.stock.toLocaleString('id-ID')} pcs)${prc}\n`;
        });
      }

      resText += `\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
      resText += this.generateSmartFooter('STOCK_OVERALL', { senderName });

      return {
        replyText: resText,
        pngProducts: dedupProducts,
        isOverall: true,
        filterLabel: ''
      };
    }

    // 2. Cek Produk Spesifik (Opsi A: tampilkan semua varian sejenis yang cocok)
    const matchingVariants = this.matchProductsFromQuery(text, products);

    if (matchingVariants.length === 0) {
      const notFoundText = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `Halo ${senderName}! Untuk mengecek stok gudang, mohon sebutkan nama produknya ya.\n\n` +
        `💡 *Contoh:* ketik \`stok bratwurst mini\` atau \`ready beres merah 24\`.\n` +
        `ℹ️ Atau ketik \`stok keseluruhan\` untuk melihat rekap total gudang.`;
      return { replyText: notFoundText, pngProducts: [], isOverall: false, filterLabel: '' };
    }

    const matchedProduct = matchingVariants[0];
    const pName = matchedProduct.productName || matchedProduct.name || 'PRODUK';
    const isiKtn = Number(matchedProduct.isiKarton) || 15;
    const stockPcs = Number(matchedProduct.stock) || 0;
    const stockKtn = isiKtn > 0 ? (stockPcs / isiKtn) : 0;
    const roundedKtn = Math.round(stockKtn * 10) / 10;
    const price = Number(matchedProduct.price) || 0;

    let resText = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    if (matchingVariants.length > 1) {
      resText += `Halo ${senderName}! Ditemukan *${matchingVariants.length} varian produk* yang sesuai:\n\n`;
      matchingVariants.forEach((vp, idx) => {
        const vName = vp.productName || vp.name || 'PRODUK';
        const vIsi = Number(vp.isiKarton) || 15;
        const vPcs = Number(vp.stock) || 0;
        const vKtn = Math.round((vIsi > 0 ? vPcs / vIsi : 0) * 10) / 10;
        const badge = vPcs <= 0 ? '🔴 Habis' : (vKtn < 5 ? '🟡 Menipis' : '🟢 Aman');
        resText += `${idx + 1}. *${vName}*\n   ↳ ${vKtn} Ktn (${vPcs.toLocaleString('id-ID')} pcs) • ${badge}\n`;
      });
      resText += `\n`;
    } else {
      resText += `Halo ${senderName}! Informasi stok gudang untuk *${pName}*:\n\n`;
      resText += `📦 *Sisa Stok Gudang:* *${roundedKtn} Karton* (${stockPcs.toLocaleString('id-ID')} pcs)\n`;
      resText += `💰 *Harga Standar:* Rp ${Math.round(price).toLocaleString('id-ID')} / pcs\n`;
      resText += `🏷️ *Status:* ${stockPcs > 0 ? '✅ Ready / Siap Kirim' : '⚠️ Stok Kosong / Habis'}\n\n`;
    }
    resText += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    const hasAnyReady = matchingVariants.some(vp => (Number(vp.stock) || 0) > 0);
    const stockFooterCtx = hasAnyReady ? 'STOCK_SPECIFIC_READY' : 'STOCK_SPECIFIC_EMPTY';
    resText += this.generateSmartFooter(stockFooterCtx, { senderName, isReady: hasAnyReady, productName: pName });

    const cleanFilterLabel = normalizeText(text)
      .replace(/\b(stok|stock|ready|sisa|berapa|ada|ga|gak|masih|ya|mas|pak|dong)\b/g, ' ')
      .replace(/\s+/g, ' ')
      .trim()
      .toUpperCase();

    return {
      replyText: resText,
      pngProducts: matchingVariants,
      isOverall: false,
      filterLabel: cleanFilterLabel || pName
    };
  }

  /**
   * Menjawab Pertanyaan Stok
   * Cerdas: mendukung pertanyaan stok produk spesifik maupun stok keseluruhan gudang.
   */
  async handleStockQuery(text, senderName = 'Kak') {
    const summary = await this._collectStockSummary(text, senderName);
    return summary.replyText;
  }

  /**
   * Menjawab Pertanyaan Stok dengan Foto PNG Tabel Master Barang + Caption Teks (1 Gelembung Chat)
   */
  async handleStockQueryWithImage(text, senderName = 'Kak') {
    try {
      const summary = await this._collectStockSummary(text, senderName);
      if (!summary.pngProducts || summary.pngProducts.length === 0) {
        return { reply: summary.replyText, image: null };
      }

      let pngBuffer = null;
      try {
        pngBuffer = await WavisPdfGenerator.generateStockPng(summary.pngProducts, {
          subtitle: summary.isOverall ? '' : summary.filterLabel,
        });
      } catch (pngErr) {
        console.warn('[WAVIS STOCK PNG WARN]', pngErr.message);
      }

      if (!pngBuffer) {
        return { reply: summary.replyText, image: null };
      }

      let dateFileStr = 'today';
      try {
        const d = new Date();
        dateFileStr = `${d.getFullYear()}${String(d.getMonth() + 1).padStart(2, '0')}${String(d.getDate()).padStart(2, '0')}`;
      } catch (_) {}

      const fileName = summary.isOverall
        ? `Stok_Keseluruhan_${dateFileStr}.png`
        : `Cek_Stok_${(summary.filterLabel || 'Produk').replace(/[^a-zA-Z0-9]+/g, '_').replace(/^_|_$/g, '')}_${dateFileStr}.png`;

      return {
        reply: summary.replyText,
        image: {
          buffer: pngBuffer,
          mimetype: 'image/png',
          fileName,
          caption: summary.replyText,
        },
      };
    } catch (err) {
      console.error('[WAVIS STOCK WITH IMAGE ERROR]', err.message);
      return {
        reply: `🤖 *[L-W.A.V.I.S]*\nMaaf ${senderName}, terjadi kendala saat mengecek stok gudang. Silakan ulangi sesaat lagi ya.`,
        image: null,
      };
    }
  }

  /**
   * Menjawab Sapaan & Menampilkan Menu Edukasi
   */
  handleGreetingMenu(senderName = 'Kak') {
    let resText = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    resText += `Halo ${senderName}! 👋\n\n`;
    resText += `Admin / Developer saat ini sedang tidak standby di tempat.\n`;
    resText += `Namun jangan khawatir! Selagi menunggu beliau online, *L-W.A.V.I.S* siap membantu memastikan seluruh urusan operasional Anda tetap berjalan lancar dan cepat.\n\n`;
    resText += `*LAYANAN YANG BISA SAYA PROSES OTOMATIS:*\n`;
    resText += `📝 *1. Buat Pesanan Baru (PO)*\n`;
    resText += `   ↳ Langsung kirim list order toko di sini, draft faktur akan langsung dibuatkan otomatis & masuk antrean kasir.\n\n`;
    resText += `💳 *2. Cek Kartu Piutang / Unduh PDF Piutang*\n`;
    resText += `   ↳ Ketik: \`piutang [nama toko]\` atau \`kirimkan file pdf piutang [nama toko]\`.\n\n`;
    resText += `📦 *3. Cek Stok Barang Gudang*\n`;
    resText += `   ↳ Ketik: \`stok [nama barang]\` (contoh: *stok bratwurst mini*)\n`;
    resText += `   ↳ Atau ketik: \`stok keseluruhan\` untuk melihat rekap total gudang.\n\n`;
    resText += `🔄 *4. Revisi PO (Khusus Status PENDING)*\n`;
    resText += `   ↳ Quote/balas pesanan dengan: \`revisi PO [nama barang] jadi [jumlah] karton\`\n`;
    resText += `   ↳ Atau tukar barang: \`revisi [nama barang] di ganti [barang baru] [jumlah] karton\`.\n\n`;
    resText += `📄 *5. Cek Rincian Faktur / Invoice (Unduh Dokumen PDF)*\n`;
    resText += `   ↳ Ketik: \`faktur [nomor]\` atau \`kirimkan file pdf PO nomor [nomor]\`.\n\n`;
    resText += `────────────────────────────\n`;
    resText += `Ada hal operasional yang ingin dicek hari ini ${senderName}? Silakan ketik langsung ya! Untuk pesan pribadi, Admin akan tetap membalas segera setelah aktif kembali. 😊`;

    return resText;
  }

  /**
   * Helper Resolusi Faktur Cerdas Bertingkat:
   * Level 1: Eksplisit nomor faktur (#700, 697)
   * Level 2: Pelanggan + Rentang Nominal "X jt an" (contoh: 'AW FF nominal 14jt an' -> Faktur #665)
   * Level 3: Pelanggan saja (contoh: 'shafa ff' -> Faktur terakhir toko tersebut)
   */
  async resolveInvoiceData(text, senderName = 'Kak', payload = null) {
    const clean = normalizeText(text);

    // 0. Ekstraksi rentang nominal jika pengguna mencari berdasarkan kisaran uang (misal '14jt an')
    const nominalRange = extractNominalRange(clean);

    // Bersihkan pola nominal dari teks saat mencari nomor faktur agar '14' dari '14jt an' tidak dianggap sebagai nomor faktur #14
    let cleanForNo = clean;
    if (nominalRange) {
      cleanForNo = clean.replace(/\b(?:nominal|total|harga|sebesar|sekitar|senilai|kisaran|rp|rp\.)?\s*\d+(?:[.,]\d+)?\s*(?:jt|juta|jutaan)\s*(?:an|-an)?\b/gi, ' ');
    }

    const regexPrefix = /(?:faktur|invoice|nota|po|nomor|nomer|#)\s*[:#.]?\s*([a-zA-Z]{1,3}\d{1,6})\b/i;
    const regexDistance = /(?:faktur|invoice|nota|po).*?\b(\d{2,8})\b/i;
    const regexAnyNumber = /\b(\d{2,8})\b/;
    const match = cleanForNo.match(regexPrefix) || cleanForNo.match(regexDistance) || cleanForNo.match(regexAnyNumber);

    let explicitInvNo = match && match[1] ? match[1].replace(/^[#]/, '').trim() : null;

    if (!explicitInvNo && payload && payload.quotedMessageText) {
      const qMatch = payload.quotedMessageText.match(/(?:invoice|faktur|nota|po|#)\s*[:#.]?\s*(\d{2,6})/i);
      if (qMatch) explicitInvNo = qMatch[1];
    }

    const db = this.firebaseAdapter?.db || this.firebaseAdapter?.clientDb;

    // LEVEL 1: Jika ada nomor faktur eksplisit (dan BUKAN query pencarian nominal toko)
    if (explicitInvNo && !nominalRange) {
      let invData = null;
      if (!db && this.mockInvoices) {
        invData = this.mockInvoices[explicitInvNo] || null;
      }
      if (!invData && db && this.firebaseAdapter?.mode === 'admin') {
        const snap = await db.collection('transactions').doc(explicitInvNo).get();
        if (snap.exists) invData = snap.data();
        else {
          const qSnap = await db.collection('transactions').where('invoiceNo', '==', explicitInvNo).limit(1).get();
          if (!qSnap.empty) invData = qSnap.docs[0].data();
        }
      } else if (!invData && db && this.firebaseAdapter?.clientSdk) {
        const { doc, getDoc, collection, query, where, getDocs, limit } = this.firebaseAdapter.clientSdk;
        const snap = await getDoc(doc(db, 'transactions', explicitInvNo));
        if (snap.exists()) invData = snap.data();
        else {
          const qSnap = await getDocs(query(collection(db, 'transactions'), where('invoiceNo', '==', explicitInvNo), limit(1)));
          if (!qSnap.empty) invData = qSnap.docs[0].data();
        }
      }

      if (invData) {
        if (!invData.invoiceNo) invData.invoiceNo = explicitInvNo;
        return { invData, invNo: explicitInvNo, nominalRange: null, matchedCustomer: null };
      }

      // Jika nomor faktur eksplisit dicari tapi tidak ada di database
      return {
        notFoundMessage: `🤖 *[L-W.A.V.I.S]*\n` +
          `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
          `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
          `Halo ${senderName}! Data Faktur / Invoice *#${explicitInvNo}* tidak ditemukan di dalam sistem database. ❌\n\n` +
          `Mohon periksa kembali nomor fakturnya ya! Jika butuh bantuan lebih lanjut, Admin akan siap membantu setelah aktif kembali. 😊`
      };
    }

    // LEVEL 2 & 3: Pencarian Berdasarkan Pelanggan (dengan atau tanpa rentang nominal)
    await this.autoPoProcessor?.refreshCacheIfNeeded?.();
    const customers = this.autoPoProcessor?.cachedCustomers || [];
    const matchedCustomer = this.matchCustomerFromQuery(clean, customers);

    if (!matchedCustomer) {
      return {
        notFoundMessage: `🤖 *[L-W.A.V.I.S]*\n` +
          `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
          `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
          `Halo ${senderName}! Untuk menampilkan atau mengirimkan file PDF faktur, silakan sebutkan nomor faktur atau nama tokonya ya. 😊\n\n` +
          `💡 *Contoh:*\n` +
          `• Ketik nomor: \`pdf 700\` atau \`faktur 697\`\n` +
          `• Ketik nama toko: \`pdf shafa ff\` (faktur terakhir)\n` +
          `• Cari toko + nominal: \`pdf AW FF nominal 14jt an\``
      };
    }

    // Ambil seluruh transaksi milik pelanggan ini
    let allCustomerTransactions = [];
    if (!db && this.mockInvoices) {
      const cNameNorm = normalizeText(matchedCustomer.customerName || matchedCustomer.name || '');
      const cAliasNorm = normalizeText(matchedCustomer.aliasName || matchedCustomer.alias || '');
      allCustomerTransactions = Object.values(this.mockInvoices).filter(inv => {
        const invCust = normalizeText(inv.customerName || '');
        const invAlias = normalizeText(inv.aliasName || '');
        return (cNameNorm && (invCust.includes(cNameNorm) || cNameNorm.includes(invCust))) ||
               (cAliasNorm && (invAlias.includes(cAliasNorm) || cAliasNorm.includes(invAlias) || invCust.includes(cAliasNorm)));
      });
    }

    if (db) {
      const queryCol = async (field, val) => {
        if (!val) return [];
        if (this.firebaseAdapter.mode === 'admin') {
          const snap = await db.collection('transactions').where(field, '==', val).get();
          return snap.docs.map(d => ({ id: d.id, ...d.data() }));
        } else if (this.firebaseAdapter.clientSdk) {
          const { collection, query, where, getDocs } = this.firebaseAdapter.clientSdk;
          const snap = await getDocs(query(collection(db, 'transactions'), where(field, '==', val)));
          return snap.docs.map(d => ({ id: d.id, ...d.data() }));
        }
        return [];
      };

      if (matchedCustomer.id) {
        allCustomerTransactions = await queryCol('customerId', matchedCustomer.id);
      }
      if (allCustomerTransactions.length === 0 && matchedCustomer.customerName) {
        allCustomerTransactions = await queryCol('customerName', matchedCustomer.customerName);
      }
    }

    // Urutkan transaksi dari yang paling baru
    allCustomerTransactions.sort((a, b) => {
      const getTs = (inv) => {
        if (inv.createdAt?.toDate) return inv.createdAt.toDate().getTime();
        if (inv.createdAt) return new Date(inv.createdAt).getTime();
        if (inv.tgl) {
          const parts = String(inv.tgl).split('-');
          if (parts.length === 3) return new Date(`${parts[2]}-${parts[1]}-${parts[0]}`).getTime();
        }
        const no = parseInt(String(inv.invoiceNo || inv.id || '0').replace(/\D/g, ''), 10);
        return no || 0;
      };
      return getTs(b) - getTs(a);
    });

    const custDisplayName = matchedCustomer.aliasName || matchedCustomer.customerName || 'Pelanggan';

    if (allCustomerTransactions.length === 0) {
      return {
        notFoundMessage: `🤖 *[L-W.A.V.I.S]*\n` +
          `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
          `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
          `Halo ${senderName}! Belum ada riwayat transaksi atau faktur untuk *${custDisplayName}* di dalam sistem database. ℹ️`
      };
    }

    // Abaikan faktur DIPINDAH / Rp 0 pada pencarian tingkat pelanggan (kecuali semua faktur memang DIPINDAH)
    const activeCustomerTransactions = allCustomerTransactions.filter(inv => {
      const st = String(inv.status || '').toUpperCase();
      const note = String(inv.note || '').toUpperCase();
      const isMoved = st === 'DIPINDAH' || note.startsWith('DIPINDAH') || Boolean(inv.movedToInvoice) || (Number(inv.grandTotal) || 0) <= 0;
      return !isMoved;
    });
    const searchableTransactions = activeCustomerTransactions.length > 0 ? activeCustomerTransactions : allCustomerTransactions;

    // LEVEL 2: Pencarian Berdasarkan Rentang Nominal ("14jt an")
    if (nominalRange) {
      const matches = searchableTransactions.filter(inv => {
        const total = Number(inv.grandTotal) || 0;
        return total >= nominalRange.min && total <= nominalRange.max;
      });

      if (matches.length === 0) {
        const latest = searchableTransactions[0];
        const latestNominal = Math.round(latest.grandTotal || 0).toLocaleString('id-ID');
        return {
          notFoundMessage: `🤖 *[L-W.A.V.I.S]*\n` +
            `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
            `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
            `Halo ${senderName}! Tidak ditemukan faktur untuk *${custDisplayName}* di kisaran *${nominalRange.cleanLabel || nominalRange.rawText}* (Rp ${Math.round(nominalRange.min).toLocaleString('id-ID')} s/d Rp ${Math.round(nominalRange.max).toLocaleString('id-ID')}). ❌\n\n` +
            `💡 *Faktur terakhir ${custDisplayName}:* Faktur *#${latest.invoiceNo || latest.id}* (Total: Rp ${latestNominal}, Tgl: ${latest.tgl || '-'}).`
        };
      }

      // Ambil faktur paling baru yang memenuhi rentang nominal
      const selected = matches[0];
      const invNo = selected.invoiceNo || selected.id;
      if (!selected.invoiceNo) selected.invoiceNo = invNo;
      return { invData: selected, invNo, nominalRange, matchedCustomer, matchCount: matches.length };
    }

    // LEVEL 3: Ambil Faktur Paling Terakhir Toko Tersebut (misal 'pdf shafa ff')
    const latest = searchableTransactions[0];
    const invNo = latest.invoiceNo || latest.id;
    if (!latest.invoiceNo) latest.invoiceNo = invNo;
    return { invData: latest, invNo, nominalRange: null, matchedCustomer, isLatestForCustomer: true };
  }

  /**
   * Menangani Permintaan "List PO [Nama Toko]"
   * Menampilkan seluruh PO yang BELUM memenuhi semua 3 syarat (Kirim: DIKIRIM, Bayar: PAID, ERP: Sudah ERP).
   * Faktur yang sudah memenuhi semua 3 syarat (dan faktur DIPINDAH) otomatis tidak ditampilkan.
   */
  async handleOpenPoListQuery(text, senderName = 'Kak') {
    try {
      const clean = normalizeText(text);

      await this.autoPoProcessor?.refreshCacheIfNeeded?.();
      const customers = this.autoPoProcessor?.cachedCustomers || [];
      const matchedCustomer = this.matchCustomerFromQuery(clean, customers);

      if (!matchedCustomer) {
        return `🤖 *[LIST PO AKTIF: L-W.A.V.I.S]*\n` +
          `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
          `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
          `Halo ${senderName}! Untuk melihat daftar PO yang masih berjalan (belum dikirim / belum lunas / belum ERP), mohon sebutkan nama tokonya ya. 😊\n\n` +
          `💡 *Contoh:* \`List PO AW FF\` atau \`List PO AFM\`.`;
      }

      const db = this.firebaseAdapter?.db || this.firebaseAdapter?.clientDb;
      let allCustomerTransactions = [];

      if (!db && this.mockInvoices) {
        const cNameNorm = normalizeText(matchedCustomer.customerName || matchedCustomer.name || '');
        const cAliasNorm = normalizeText(matchedCustomer.aliasName || matchedCustomer.alias || '');
        allCustomerTransactions = Object.values(this.mockInvoices).filter(inv => {
          const invCust = normalizeText(inv.customerName || '');
          const invAlias = normalizeText(inv.aliasName || '');
          return (cNameNorm && (invCust.includes(cNameNorm) || cNameNorm.includes(invCust))) ||
                 (cAliasNorm && (invAlias.includes(cAliasNorm) || cAliasNorm.includes(invAlias) || invCust.includes(cAliasNorm)));
        });
      }

      if (db) {
        const queryCol = async (field, val) => {
          if (!val) return [];
          if (this.firebaseAdapter.mode === 'admin') {
            const snap = await db.collection('transactions').where(field, '==', val).get();
            return snap.docs.map(d => ({ id: d.id, ...d.data() }));
          } else if (this.firebaseAdapter.clientSdk) {
            const { collection, query, where, getDocs } = this.firebaseAdapter.clientSdk;
            const snap = await getDocs(query(collection(db, 'transactions'), where(field, '==', val)));
            return snap.docs.map(d => ({ id: d.id, ...d.data() }));
          }
          return [];
        };

        if (matchedCustomer.id) {
          allCustomerTransactions = await queryCol('customerId', matchedCustomer.id);
        }
        if (allCustomerTransactions.length === 0 && matchedCustomer.customerName) {
          allCustomerTransactions = await queryCol('customerName', matchedCustomer.customerName);
        }
        if (allCustomerTransactions.length === 0 && matchedCustomer.aliasName) {
          allCustomerTransactions = await queryCol('aliasName', matchedCustomer.aliasName);
        }
      }

      const custDisplayName = matchedCustomer.aliasName
        ? `${matchedCustomer.aliasName} (${matchedCustomer.customerName})`
        : (matchedCustomer.customerName || 'Pelanggan');
      const custShortName = matchedCustomer.aliasName || matchedCustomer.customerName || 'Pelanggan';

      const openInvoices = [];
      for (const inv of allCustomerTransactions) {
        if (inv.isLocked === true) continue;
        const shipStatus = String(inv.status || 'PENDING').toUpperCase();
        const note = String(inv.note || '').toUpperCase();
        const grandTotal = Number(inv.grandTotal) || 0;
        const isMoved = shipStatus === 'DIPINDAH' || note.startsWith('DIPINDAH') || Boolean(inv.movedToInvoice) || grandTotal <= 0;
        if (isMoved) continue;

        const paidStatus = String(inv.statusTransfer || 'UNPAID').toUpperCase();
        const hasErp = Boolean(inv.erpSyncDate);

        const isAllDone = (shipStatus === 'DIKIRIM') && (paidStatus === 'PAID') && hasErp;
        if (isAllDone) continue;

        openInvoices.push({
          invoiceNo: String(inv.invoiceNo || inv.id || '').replace(/^#/, ''),
          grandTotal,
          shipStatus,
          paidStatus,
          erpStatus: hasErp ? 'Sudah ERP' : 'Belum ERP',
        });
      }

      openInvoices.sort((a, b) => {
        const na = parseInt(a.invoiceNo.replace(/\D/g, ''), 10) || 0;
        const nb = parseInt(b.invoiceNo.replace(/\D/g, ''), 10) || 0;
        if (na !== nb) return na - nb;
        return a.invoiceNo.localeCompare(b.invoiceNo);
      });

      if (openInvoices.length === 0) {
        return `🤖 *[LIST PO AKTIF: L-W.A.V.I.S]*\n` +
          `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
          `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
          `🏢 *${custDisplayName}*\n\n` +
          `✅ Semua PO untuk *${custShortName}* sudah berstatus lengkap (*DIKIRIM*, *PAID*, dan *Sudah ERP*)!\n` +
          `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
          `ℹ️ _Faktur yang sudah memenuhi ke-3 syarat tersebut otomatis tidak ditampilkan di sini._`;
      }

      const fmtRp = (v) => `Rp ${Math.round(Number(v) || 0).toLocaleString('id-ID')}`;
      let totalOpenNominal = 0;

      let res = `🤖 *[LIST PO AKTIF: L-W.A.V.I.S]*\n`;
      res += `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n`;
      res += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
      res += `🏢 *${custDisplayName}*\n`;
      res += `Ditemukan *${openInvoices.length} PO* yang belum tuntas penuh:\n\n`;

      openInvoices.forEach((po, idx) => {
        totalOpenNominal += po.grandTotal;
        res += `${idx + 1}. *#${po.invoiceNo}* | ${fmtRp(po.grandTotal)}\n`;
        res += `   ↳ ${po.shipStatus} | ${po.paidStatus} | ${po.erpStatus}\n`;
      });

      res += `────────────────────\n`;
      res += `💰 *Total Nominal PO Aktif:* ${fmtRp(totalOpenNominal)}\n`;
      res += `ℹ️ _Faktur yang sudah DIKIRIM + PAID + Sudah ERP otomatis tidak ditampilkan._\n`;
      res += `💡 _Ketik \`faktur [nomor]\` untuk melihat rincian barang, atau \`pdf [nomor]\` untuk unduh file PDF._`;
      return res;
    } catch (err) {
      console.error('[L-W.A.V.I.S OPEN PO LIST ERROR]', err.message);
      return `⚠️ Maaf ${senderName}, terjadi kendala saat mengambil daftar PO aktif: ${err.message}`;
    }
  }

  /**
   * Menampilkan Data Faktur / Invoice Spesifik (#693, #697, #699, dll)
   * Mendukung pencarian via nomor faktur, nama toko, maupun rentang nominal.
   */
  async handleInvoiceQuery(text, senderName = 'Kak') {
    try {
      const clean = normalizeText(text);
      const isListOrRekap = /\b(list|daftar|rekap|semua|histori|riwayat)\b/i.test(clean);
      const hasMonth = Boolean(extractMonthYear(clean));

      // Jika query adalah rekap bulanan atau daftar faktur toko (dan bukan nomor faktur tunggal)
      const hasExplicitNo = /(?:faktur|invoice|nota|po|#)\s*[:#.]?\s*(\d{2,6})\b/i.test(clean);
      if ((isListOrRekap || hasMonth) && !hasExplicitNo) {
        return await this.handleMonthlyInvoicesQuery(text, senderName);
      }

      const resolved = await this.resolveInvoiceData(text, senderName);
      if (resolved.notFoundMessage) {
        return resolved.notFoundMessage;
      }

      const { invData, invNo, nominalRange, matchedCustomer, isLatestForCustomer } = resolved;
      let title = 'DETAIL FAKTUR: L-W.A.V.I.S';
      let subtitle = `Berikut rincian data Faktur #${invNo} yang tercatat di sistem:`;
      if (nominalRange) {
        const nomLabel = nominalRange.cleanLabel || nominalRange.rawText;
        title = `DETAIL FAKTUR (${nomLabel.toUpperCase()}): L-W.A.V.I.S`;
        subtitle = `Ditemukan Faktur #${invNo} cocok untuk ${(matchedCustomer?.aliasName || matchedCustomer?.customerName || '').toUpperCase()} (${nomLabel}):`;
      } else if (isLatestForCustomer && matchedCustomer) {
        title = `FAKTUR TERAKHIR (${(matchedCustomer.aliasName || matchedCustomer.customerName).toUpperCase()}): L-W.A.V.I.S`;
        subtitle = `Berikut rincian Faktur #${invNo} paling terakhir untuk ${(matchedCustomer.aliasName || matchedCustomer.customerName).toUpperCase()}:`;
      }

      return this.formatPoConfirmation(invData, senderName, {
        title,
        subtitle,
        isQuery: true
      });
    } catch (err) {
      console.error('[L-W.A.V.I.S QUERY INVOICE ERROR]', err.message);
      return `⚠️ Maaf ${senderName}, terjadi kendala saat mengambil data faktur: ${err.message}`;
    }
  }

  /**
   * Menangani Permintaan Rekap / Daftar Faktur Bulanan per Toko
   * Contoh: "list faktur mmm bulan november", "rekap faktur aw ff bulan ini"
   */
  async handleMonthlyInvoicesQuery(text, senderName = 'Kak') {
    const clean = normalizeText(text);

    // 1. Ekstraksi Toko
    await this.autoPoProcessor?.refreshCacheIfNeeded?.();
    const customers = this.autoPoProcessor?.cachedCustomers || [];
    const matchedCustomer = this.matchCustomerFromQuery(clean, customers);

    if (!matchedCustomer) {
      return `🤖 *[L-W.A.V.I.S]*\n` +
        `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
        `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `Halo ${senderName}! Untuk melihat rekap atau daftar faktur bulanan, mohon sebutkan nama tokonya ya. 😊\n\n` +
        `💡 *Contoh:* ketik \`list faktur mmm bulan november\` atau \`rekap faktur aw ff bulan ini\`.`;
    }

    // 2. Ekstraksi Periode Bulan & Tahun
    const monthNamesIndo = [
      'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
      'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'
    ];
    const now = new Date();
    const curYear = now.getFullYear() < 2026 ? 2026 : now.getFullYear();

    const monthYear = extractMonthYear(clean) || {
      month: now.getMonth() + 1,
      year: curYear,
      monthName: monthNamesIndo[now.getMonth()],
      rawText: 'bulan ini'
    };

    const targetMonth = monthYear.month;
    const targetYear = monthYear.year;
    const targetMonthName = monthYear.monthName;

    const db = this.firebaseAdapter?.db || this.firebaseAdapter?.clientDb;
    let allCustomerTransactions = [];

    // Ambil transaksi customer dari mockInvoices (untuk unit test) atau Firestore
    if (!db && this.mockInvoices) {
      const cNameNorm = normalizeText(matchedCustomer.customerName || matchedCustomer.name || '');
      const cAliasNorm = normalizeText(matchedCustomer.aliasName || matchedCustomer.alias || '');
      allCustomerTransactions = Object.values(this.mockInvoices).filter(inv => {
        const invCust = normalizeText(inv.customerName || '');
        const invAlias = normalizeText(inv.aliasName || '');
        return (cNameNorm && (invCust.includes(cNameNorm) || cNameNorm.includes(invCust))) ||
               (cAliasNorm && (invAlias.includes(cAliasNorm) || cAliasNorm.includes(invAlias) || invCust.includes(cAliasNorm)));
      });
    }

    if (db) {
      const queryCol = async (field, val) => {
        if (!val) return [];
        if (this.firebaseAdapter.mode === 'admin') {
          const snap = await db.collection('transactions').where(field, '==', val).get();
          return snap.docs.map(d => ({ id: d.id, ...d.data() }));
        } else if (this.firebaseAdapter.clientSdk) {
          const { collection, query, where, getDocs } = this.firebaseAdapter.clientSdk;
          const snap = await getDocs(query(collection(db, 'transactions'), where(field, '==', val)));
          return snap.docs.map(d => ({ id: d.id, ...d.data() }));
        }
        return [];
      };

      if (db) {
        if (matchedCustomer.id) {
          allCustomerTransactions = await queryCol('customerId', matchedCustomer.id);
        }
        if (allCustomerTransactions.length === 0 && matchedCustomer.customerName) {
          allCustomerTransactions = await queryCol('customerName', matchedCustomer.customerName);
        }
        if (allCustomerTransactions.length === 0 && matchedCustomer.aliasName) {
          allCustomerTransactions = await queryCol('aliasName', matchedCustomer.aliasName);
        }
      }
    }

    const custDisplayName = matchedCustomer.aliasName ? `${matchedCustomer.aliasName} (${matchedCustomer.customerName})` : (matchedCustomer.customerName || 'Pelanggan');
    const custShortName = matchedCustomer.aliasName || matchedCustomer.customerName || 'Pelanggan';

    // Helper parsing tanggal invoice
    const parseInvoiceDate = (inv) => {
      if (inv.date?.toDate) return inv.date.toDate();
      if (inv.date instanceof Date) return inv.date;
      if (typeof inv.date === 'string' && inv.date) {
        const d = new Date(inv.date);
        if (!isNaN(d.getTime())) return d;
      }
      if (inv.createdAt?.toDate) return inv.createdAt.toDate();
      if (inv.createdAt instanceof Date) return inv.createdAt;
      if (typeof inv.createdAt === 'string' && inv.createdAt) {
        const d = new Date(inv.createdAt);
        if (!isNaN(d.getTime())) return d;
      }
      if (inv.tgl && typeof inv.tgl === 'string') {
        const parts = inv.tgl.split('-');
        if (parts.length === 3) {
          const d = new Date(`${parts[2]}-${parts[1]}-${parts[0]}`);
          if (!isNaN(d.getTime())) return d;
        }
      }
      return null;
    };

    // Filter transaksi yang sesuai target bulan & tahun (abaikan DIPINDAH)
    const monthlyInvoices = allCustomerTransactions.filter(inv => {
      const st = String(inv.status || '').toUpperCase();
      const note = String(inv.note || '').toUpperCase();
      const isMoved = st === 'DIPINDAH' || note.startsWith('DIPINDAH') || Boolean(inv.movedToInvoice) || (Number(inv.grandTotal) || 0) <= 0;
      if (isMoved) return false;
      const d = parseInvoiceDate(inv);
      if (!d) return false;
      return (d.getMonth() + 1) === targetMonth && d.getFullYear() === targetYear;
    });

    // Urutkan transaksi dari yang paling baru
    monthlyInvoices.sort((a, b) => {
      const da = parseInvoiceDate(a) || new Date(0);
      const db = parseInvoiceDate(b) || new Date(0);
      return db.getTime() - da.getTime();
    });

    // Jika tidak ada transaksi di bulan tersebut
    if (monthlyInvoices.length === 0) {
      const validCustomerTxs = allCustomerTransactions.filter(inv => {
        const st = String(inv.status || '').toUpperCase();
        const note = String(inv.note || '').toUpperCase();
        return !(st === 'DIPINDAH' || note.startsWith('DIPINDAH') || Boolean(inv.movedToInvoice) || (Number(inv.grandTotal) || 0) <= 0);
      });
      validCustomerTxs.sort((a, b) => {
        const da = parseInvoiceDate(a) || new Date(0);
        const db = parseInvoiceDate(b) || new Date(0);
        return db.getTime() - da.getTime();
      });
      const lastInv = validCustomerTxs[0];
      let lastInvInfo = '';
      if (lastInv) {
        const lTotal = Math.round(lastInv.grandTotal || 0).toLocaleString('id-ID');
        lastInvInfo = `\n\n💡 *Faktur terakhir yang tercatat:*\n• Faktur *#${lastInv.invoiceNo || lastInv.id}* (Tgl: ${lastInv.tgl || '-'}, Total: Rp ${lTotal})`;
      }

      return `🤖 *[REKAP FAKTUR: L-W.A.V.I.S]*\n` +
        `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
        `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `Halo ${senderName}! Tidak ditemukan riwayat faktur untuk *${custDisplayName}* pada periode *${targetMonthName} ${targetYear}*. ℹ️${lastInvInfo}\n` +
        `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `💡 *Tips:* Anda bisa mengecek bulan lain seperti \`list faktur ${custShortName} bulan lalu\` atau \`faktur ${custShortName}\` untuk faktur terakhir.`;
    }

    // Hitung Akumulasi Total
    let totalOmset = 0;
    let totalUnpaid = 0;
    let totalCartons = 0;
    let totalWeight = 0;
    let unpaidCount = 0;

    const cachedProds = this.autoPoProcessor?.cachedProducts || [];
    const getIsiKtn = (it) => {
      if (typeof it.isiKarton === 'number' && it.isiKarton > 0) return it.isiKarton;
      if (cachedProds.length > 0) {
        const found = cachedProds.find(p => (it.productId && p.id === it.productId) || (it.productName && (p.productName === it.productName || p.name === it.productName)));
        if (found && found.isiKarton) return Number(found.isiKarton);
      }
      return 15;
    };

    const monthlyReceivablesMap = await this._fetchReceivablesByInvoiceMap(db, monthlyInvoices);

    monthlyInvoices.forEach(inv => {
      const gTotal = Number(inv.grandTotal) || 0;
      totalOmset += gTotal;

      const paySummary = this._resolveInvoicePaymentSummary(inv, monthlyReceivablesMap);
      if (!paySummary.isLocked && !paySummary.isPaid && paySummary.remaining > 1) {
        totalUnpaid += paySummary.remaining;
        unpaidCount++;
      }

      const items = Array.isArray(inv.items) ? inv.items : [];
      let invCartons = 0;
      let invWeight = Number(inv.totalWeightKg) || 0;

      items.forEach(it => {
        const isi = getIsiKtn(it);
        const qty = Number(it.qty) || 0;
        const ktn = (isi > 0 && qty > 0) ? (qty / isi) : (Number(it.cartonCount) || 0);
        invCartons += ktn;
        if (!inv.totalWeightKg) {
          invWeight += Number(it.weightKg) || 0;
        }
      });

      totalCartons += invCartons;
      totalWeight += invWeight;
    });

    const numberEmojis = ['1️⃣', '2️⃣', '3️⃣', '4️⃣', '5️⃣', '6️⃣', '7️⃣', '8️⃣', '9️⃣', '🔟'];

    let textRes = `🤖 *[REKAP FAKTUR: L-W.A.V.I.S]*\n`;
    textRes += `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n`;
    textRes += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    textRes += `Halo ${senderName}! Berikut daftar faktur untuk *${custDisplayName}* periode *${targetMonthName} ${targetYear}*:\n\n`;
    textRes += `📄 *DAFTAR FAKTUR (${monthlyInvoices.length} Transaksi):*\n`;
    textRes += `────────────────────\n`;

    monthlyInvoices.forEach((inv, idx) => {
      const num = idx < 10 ? numberEmojis[idx] : `${idx + 1}.`;
      const invNo = inv.invoiceNo || inv.id;
      const tgl = inv.tgl || (parseInvoiceDate(inv) ? parseInvoiceDate(inv).toLocaleDateString('id-ID') : '-');
      const totalStr = Math.round(inv.grandTotal || 0).toLocaleString('id-ID');
      
      const stKirim = inv.status || 'PENDING';
      const stBayar = (inv.statusTransfer || '').toUpperCase() === 'PAID' ? 'PAID' : 'UNPAID';
      const bayarIcon = stBayar === 'PAID' ? '🟢' : '🔴';

      const items = Array.isArray(inv.items) ? inv.items : [];
      let invKtn = 0;
      items.forEach(it => {
        const isi = getIsiKtn(it);
        const qty = Number(it.qty) || 0;
        invKtn += (isi > 0 && qty > 0) ? (qty / isi) : (Number(it.cartonCount) || 0);
      });
      const ktnStr = invKtn > 0 ? ` (${Math.round(invKtn * 10) / 10} Ktn)` : '';

      textRes += `${num} *Faktur #${invNo}* (Tgl: ${tgl})\n`;
      textRes += `   • Total: *Rp ${totalStr}*${ktnStr}\n`;
      textRes += `   • Status: 🚚 ${stKirim} | 💳 ${bayarIcon} ${stBayar}\n\n`;
    });

    textRes += `────────────────────\n`;
    textRes += `📊 *TOTAL AKUMULASI ${targetMonthName.toUpperCase()} ${targetYear}:*\n`;
    textRes += `• Total Transaksi: *${monthlyInvoices.length} Faktur*\n`;
    if (totalCartons > 0) {
      textRes += `• Total Volume: *${Math.round(totalCartons * 10) / 10} Ktn*${totalWeight > 0 ? ` (${totalWeight.toFixed(2)} kg)` : ''}\n`;
    }
    textRes += `• Total Belanja (Omset): *Rp ${Math.round(totalOmset).toLocaleString('id-ID')}*\n`;
    if (unpaidCount > 0) {
      textRes += `• Sisa Belum Lunas: *Rp ${Math.round(totalUnpaid).toLocaleString('id-ID')}* (${unpaidCount} Faktur)\n`;
    } else {
      textRes += `• Status Pembayaran: *LUNAS SEMUA* ✅\n`;
    }

    textRes += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    textRes += `💡 *Ketik \`pdf [nomor]\` untuk mengunduh file dokumen PDF resmi salah satu faktur di atas (contoh: \`pdf ${monthlyInvoices[0].invoiceNo || monthlyInvoices[0].id}\`).* 😊`;

    return textRes;
  }

  /**
   * Memecah pesan revisi menjadi segmen per customer bila menyebut >= 2 customer berbeda (misal: "1. AW FF ... \n 2. ... MMM ...")
   */
  splitRevisionSegmentsByCustomer(rawText, customers) {
    const text = String(rawText || '');
    const allMatches = this.matchCustomersFromQuery(text, customers);
    if (allMatches.length <= 1) {
      return [];
    }

    const lines = text.split(/\r?\n/);
    const segmentsByKey = new Map();
    let currentKey = null;

    const stripCustomerTokens = (line, matchedTokens) => {
      let out = String(line || '');
      for (const tok of (matchedTokens || [])) {
        if (!tok) continue;
        const escaped = tok.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/\s+/g, '\\s+');
        out = out.replace(new RegExp(`(^|\\s)${escaped}(?=\\s|$|[.,:;])`, 'gi'), '$1');
      }
      return out.replace(/\s+/g, ' ').trim();
    };

    for (const rawLine of lines) {
      const trimmed = rawLine.trim();
      if (!trimmed) continue;

      const lineMatches = this.matchCustomersFromQuery(trimmed, customers);
      if (lineMatches.length >= 1) {
        const primary = lineMatches[0];
        currentKey = primary.key;
        if (!segmentsByKey.has(currentKey)) {
          segmentsByKey.set(currentKey, {
            customer: primary.customer,
            lines: [],
          });
        }
        const cleanedLine = stripCustomerTokens(trimmed, primary.matchedTokens);
        if (cleanedLine && !/^[0-9]+[.)\-*+:]*$/.test(cleanedLine)) {
          segmentsByKey.get(currentKey).lines.push(cleanedLine);
        }
      } else if (currentKey) {
        // Baris lanjutan dari poin sebelumnya (misal lanjutan kalimat di poin 2), abaikan penutup generik
        if (/^(?:mhn|mohon|tolong)\s+invoice\s+(?:d\s*revisi|di\s*revisi|direvisi)$/i.test(trimmed)) {
          continue;
        }
        segmentsByKey.get(currentKey).lines.push(trimmed);
      }
    }

    return Array.from(segmentsByKey.values())
      .map(seg => ({
        customer: seg.customer,
        text: seg.lines.join('\n').trim(),
      }))
      .filter(seg => seg.text.length > 0);
  }

  /**
   * Menangani Revisi Pesanan PO (SOP Bisnis: PENDING revisi otomatis, DIKIRIM/PARSIAL wajib manual kasir/admin)
   * Mendukung revisi 1 customer maupun multi-customer dalam 1 pesan.
   */
  async handlePoRevision(payload, senderName = 'Kak') {
    const text = typeof payload === 'string' ? payload : (payload.messageText || '');
    if (this.autoPoProcessor && typeof this.autoPoProcessor.refreshCacheIfNeeded === 'function') {
      await this.autoPoProcessor.refreshCacheIfNeeded();
    }
    const customers = this.autoPoProcessor?.cachedCustomers || [];
    const products = this.autoPoProcessor?.cachedProducts || [];
    const db = this.firebaseAdapter?.db || this.firebaseAdapter?.clientDb;

    // Cek apakah pesan tidak menyebut nomor faktur eksplisit & menyebut >= 2 customer berbeda (multi-customer batch)
    const hasExplicitInv = /(?:invoice|faktur|nota|po|#)\s*[:#.]?\s*(\d{2,6})(?!\s*(?:k|ktn|krtn|krt|karton|dus|box|pcs|pc|pack|pak|bal|ball|roll|rol|kg|gr|gram|g|item)\b)/i.test(text);
    const hasQuoteInv = Boolean(payload && (payload.quotedStanzaId || payload.quotedInvoiceNo));
    if (!hasExplicitInv && !hasQuoteInv && !(payload && payload.mockInvoice) && customers.length > 0) {
      const segments = this.splitRevisionSegmentsByCustomer(text, customers);
      if (segments.length >= 2) {
        const segmentOutputs = [];
        let anyUpdated = false;
        const updatedInvNos = [];

        for (let i = 0; i < segments.length; i++) {
          const seg = segments[i];
          const res = await this._handleSinglePoRevision(
            { ...(typeof payload === 'object' ? payload : {}), messageText: seg.text, chatDocId: null },
            senderName,
            { customers, products, db, forcedCustomer: seg.customer, isBatchItem: true }
          );
          if (res && res._updated) {
            anyUpdated = true;
            if (res.invoiceNo) updatedInvNos.push(res.invoiceNo);
          }
          const custLabel = seg.customer.aliasName
            ? `${seg.customer.aliasName} (${seg.customer.customerName || ''})`.replace(/\(\s*\)$/, '').trim()
            : (seg.customer.customerName || seg.customer.name || 'Pelanggan');
          segmentOutputs.push({
            index: i + 1,
            custLabel,
            reply: typeof res === 'string' ? res : res.reply,
            rejected: Boolean(res?._rejected),
            updated: Boolean(res?._updated),
            invoiceNo: res?.invoiceNo || null,
            statusFaktur: res?.statusFaktur || null,
            isErp: Boolean(res?._isErp),
            missingItemNote: res?._missingItemNote || null,
          });
        }

        if (anyUpdated && payload && payload.chatDocId && this.firebaseAdapter?.updateChatDocument) {
          try {
            await this.firebaseAdapter.updateChatDocument(payload.chatDocId, {
              status: 'processed',
              createdInvoiceNo: updatedInvNos.map(n => `${n} (UPDATED)`).join(', '),
              createdTransactionId: updatedInvNos[0] || '',
              isReplySent: true,
              revisionLog: `Revisi WA Multi-Toko: #${updatedInvNos.join(', #')}`,
            });
          } catch (_) {}
        }

        // Susun 1 balasan terpadu yang rapi untuk multi-customer
        const allRejected = segmentOutputs.every(s => s.rejected);
        if (allRejected) {
          let combined = `⚠️ *[REVISI PO DITOLAK: SUDAH DIKIRIM / PARSIAL]*\n`;
          combined += `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n`;
          combined += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
          combined += `Halo ${senderName}!\n\n`;
          combined += `Semua faktur pada daftar revisi Anda saat ini sudah berstatus *DIKIRIM / PARSIAL* 🚚 sehingga tidak dapat direvisi otomatis:\n\n`;
          for (const seg of segmentOutputs) {
            const erpTag = seg.isErp ? ' • SUDAH ERP' : '';
            combined += `${seg.index}️⃣ *${seg.custLabel}* — Faktur *#${seg.invoiceNo || '-'}* (${seg.statusFaktur || 'DIKIRIM'}${erpTag})\n`;
            if (seg.missingItemNote) {
              combined += `   ℹ️ _${seg.missingItemNote}_\n`;
            }
          }
          combined += `\n⛔ Sesuai SOP operasional, perubahan/pembatalan untuk faktur yang sudah *DIKIRIM / PARSIAL* wajib disesuaikan manual oleh Admin / Kasir (retur atau surat jalan susulan). 🙏\n`;
          combined += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
          combined += this.generateSmartFooter('PO_REVISION_REJECTED', { senderName });
          return combined;
        }

        let combined = `🤖 *[HASIL REVISI MULTI-TOKO: L-W.A.V.I.S]*\n`;
        combined += `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n`;
        combined += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
        combined += `Halo ${senderName}! Berikut rincian proses untuk ${segmentOutputs.length} toko:\n\n`;
        for (const seg of segmentOutputs) {
          const cleanBody = seg.reply
            .replace(/^[^\n]*\[[^\]]+\][^\n]*\n(?:_\([^)]+\)_\n)?━+\n/m, '')
            .trim();
          combined += `📌 *POIN ${seg.index} — ${seg.custLabel}${seg.invoiceNo ? ` (#${seg.invoiceNo})` : ''}:*\n${cleanBody}\n\n────────────────────\n\n`;
        }
        return combined.trim();
      }
    }

    const singleRes = await this._handleSinglePoRevision(payload, senderName, { customers, products, db, isBatchItem: false });
    return typeof singleRes === 'string' ? singleRes : singleRes.reply;
  }

  async _handleSinglePoRevision(payload, senderName = 'Kak', ctx = {}) {
    const text = typeof payload === 'string' ? payload : (payload.messageText || '');
    const customers = ctx.customers || this.autoPoProcessor?.cachedCustomers || [];
    const products = ctx.products || this.autoPoProcessor?.cachedProducts || [];
    const db = ctx.db || this.firebaseAdapter?.db || this.firebaseAdapter?.clientDb;
    const isBatchItem = Boolean(ctx.isBatchItem);

    // 1. CARI NOMOR FAKTUR TARGET
    let targetInvNo = null;

    // A. Eksplisit dari teks (misal: "revisi PO 699", "ubah faktur #693")
    const explicitInvMatch = text.match(/(?:invoice|faktur|nota|po|#)\s*[:#.]?\s*(\d{2,6})(?!\s*(?:k|ktn|krtn|krt|karton|dus|box|pcs|pc|pack|pak|bal|ball|roll|rol|kg|gr|gram|g|item)\b)/i);
    if (explicitInvMatch) {
      targetInvNo = explicitInvMatch[1];
    }

    // B. Dari Quoted Reply (quotedStanzaId dicari di incoming_po_chats)
    if (!targetInvNo && payload && payload.quotedStanzaId && db) {
      try {
        let chatSnap = null;
        if (this.firebaseAdapter.mode === 'admin') {
          const snap1 = await db.collection('incoming_po_chats').where('messageId', '==', payload.quotedStanzaId).limit(1).get();
          if (!snap1.empty) {
            chatSnap = snap1.docs[0].data();
          } else {
            const snap2 = await db.collection('incoming_po_chats').where('messageIds', 'array-contains', payload.quotedStanzaId).limit(1).get();
            if (!snap2.empty) chatSnap = snap2.docs[0].data();
          }
        } else if (this.firebaseAdapter.clientSdk) {
          const { collection, query, where, getDocs, limit } = this.firebaseAdapter.clientSdk;
          const snap1 = await getDocs(query(collection(db, 'incoming_po_chats'), where('messageId', '==', payload.quotedStanzaId), limit(1)));
          if (!snap1.empty) {
            chatSnap = snap1.docs[0].data();
          } else {
            const snap2 = await getDocs(query(collection(db, 'incoming_po_chats'), where('messageIds', 'array-contains', payload.quotedStanzaId), limit(1)));
            if (!snap2.empty) chatSnap = snap2.docs[0].data();
          }
        }

        if (chatSnap && (chatSnap.createdInvoiceNo || chatSnap.createdTransactionId)) {
          const rawInv = String(chatSnap.createdInvoiceNo || chatSnap.createdTransactionId);
          targetInvNo = rawInv.replace(/\D/g, '');
        }
      } catch (e) {
        console.warn('[REVISI QUOTE LOOKUP WARN]', e.message);
      }
    }

    // C. Cek apakah ada invoice number dari quotedInvoiceNo atau quotedMessageText
    if (!targetInvNo && payload && payload.quotedInvoiceNo) {
      targetInvNo = String(payload.quotedInvoiceNo).replace(/\D/g, '') || null;
    }
    if (!targetInvNo && payload && payload.quotedMessageText) {
      const qInvMatch = payload.quotedMessageText.match(/(?:invoice|faktur|nota|po)\s*[:#.*\s]*#?\s*(\d{2,6})/i)
        || payload.quotedMessageText.match(/#(\d{2,6})\b/);
      if (qInvMatch) {
        targetInvNo = qInvMatch[1];
      }
    }

    // D. Jika belum dapat, gunakan forcedCustomer atau cari customer dari quotedMessageText / text
    let targetCustomer = ctx.forcedCustomer || null;
    if (!targetCustomer && payload && payload.quotedMessageText) {
      targetCustomer = this.matchCustomerFromQuery(payload.quotedMessageText, customers);
    }
    if (!targetCustomer) {
      targetCustomer = this.matchCustomerFromQuery(text, customers);
    }

    let invDocRef = null;
    let invData = null;

    if (targetInvNo && db) {
      if (this.firebaseAdapter.mode === 'admin') {
        const snap = await db.collection('transactions').doc(targetInvNo).get();
        if (snap.exists) {
          invDocRef = db.collection('transactions').doc(targetInvNo);
          invData = snap.data();
        } else {
          const qSnap = await db.collection('transactions').where('invoiceNo', '==', targetInvNo).limit(1).get();
          if (!qSnap.empty) {
            invDocRef = qSnap.docs[0].ref;
            invData = qSnap.docs[0].data();
          }
        }
      } else if (this.firebaseAdapter.clientSdk) {
        const { doc, getDoc, collection, query, where, getDocs, limit } = this.firebaseAdapter.clientSdk;
        const snap = await getDoc(doc(db, 'transactions', targetInvNo));
        if (snap.exists()) {
          invDocRef = doc(db, 'transactions', targetInvNo);
          invData = snap.data();
        } else {
          const qSnap = await getDocs(query(collection(db, 'transactions'), where('invoiceNo', '==', targetInvNo), limit(1)));
          if (!qSnap.empty) {
            invDocRef = qSnap.docs[0].ref;
            invData = qSnap.docs[0].data();
          }
        }
      }
    } else if (targetCustomer && db) {
      const sortInvoicesNewestFirst = (docs) => {
        const parseTs = (d) => {
          const data = typeof d.data === 'function' ? d.data() : d;
          try {
            if (data.date?.toDate) return data.date.toDate().getTime();
            if (data.date instanceof Date) return data.date.getTime();
            if (typeof data.date === 'string' && data.date) {
              const p = Date.parse(data.date);
              if (!isNaN(p)) return p;
            }
            if (data.createdAt?.toDate) return data.createdAt.toDate().getTime();
            if (data.createdAt instanceof Date) return data.createdAt.getTime();
          } catch (_) {}
          return 0;
        };
        const parseNo = (d) => {
          const data = typeof d.data === 'function' ? d.data() : d;
          return parseInt(String(data.invoiceNo || d.id || '0').replace(/\D/g, ''), 10) || 0;
        };
        return [...docs]
          .filter(d => {
            const data = typeof d.data === 'function' ? d.data() : d;
            const st = String(data.status || '').toUpperCase();
            return st !== 'DIPINDAH' && !data.movedToInvoice;
          })
          .sort((a, b) => {
            const ta = parseTs(a);
            const tb = parseTs(b);
            if (tb !== ta) return tb - ta;
            return parseNo(b) - parseNo(a);
          });
      };

      // Ekstrak petunjuk nama produk dari teks revisi untuk membantu memilih faktur yang paling tepat
      const preParsedActions = this.parseAllRevisionActions(text, []);
      const isPureAdd = preParsedActions.length > 0 && preParsedActions.every(a => a.action === 'ADD');
      const itemHints = preParsedActions
        .map(a => a.targetQuery || a.oldQuery || a.productQuery || '')
        .filter(q => q && q.length >= 3);

      const docMatchesItemHints = (docSnap) => {
        if (itemHints.length === 0 || isPureAdd) return false;
        const d = typeof docSnap.data === 'function' ? docSnap.data() : docSnap;
        const invItems = Array.isArray(d.items) ? d.items : [];
        if (invItems.length === 0) return false;
        return itemHints.some(hint => this.matchItemFromList(hint, invItems) !== -1);
      };

      const isBelumErp = (docOrData) => {
        const d = typeof docOrData?.data === 'function' ? docOrData.data() : (docOrData || {});
        return !d.erpSyncDate && !d.erpDate && !d.erpSynced && !d.isErp;
      };

      let matchedByItem = false;
      try {
        // Ambil SELURUH transaksi customer tanpa .limit(20) agar tidak terpotong di faktur lama!
        let allCustomerDocs = [];
        if (this.firebaseAdapter.mode === 'admin') {
          const qAll = await db.collection('transactions')
            .where('customerId', '==', targetCustomer.id)
            .get();
          allCustomerDocs = !qAll.empty ? qAll.docs : [];
        } else if (this.firebaseAdapter.clientSdk) {
          const { collection, query, where, getDocs } = this.firebaseAdapter.clientSdk;
          const qAll = await getDocs(query(collection(db, 'transactions'), where('customerId', '==', targetCustomer.id)));
          allCustomerDocs = !qAll.empty ? qAll.docs : [];
        }

        const sortedAll = sortInvoicesNewestFirst(allCustomerDocs);
        if (sortedAll.length > 0) {
          const pendingDocs = sortedAll.filter(d => String((d.data ? d.data() : d).status || 'PENDING').toUpperCase() === 'PENDING');
          // Prioritas 2: Hanya periksa faktur DIKIRIM / PARSIAL yang BELUM ERP (mengabaikan status PAID/UNPAID, tanpa batas bulan)
          const nonErpShippedDocs = sortedAll.filter(d => {
            const st = String((d.data ? d.data() : d).status || '').toUpperCase();
            return (st === 'PARSIAL' || st === 'DIKIRIM') && isBelumErp(d);
          });

          // Prioritas 1: Faktur PENDING terbaru yang memuat barang yang dimaksud
          let chosen = pendingDocs.find(docMatchesItemHints);
          // Prioritas 2: Faktur BELUM ERP (PARSIAL / DIKIRIM) terbaru yang memuat barang yang dimaksud
          if (!chosen) chosen = nonErpShippedDocs.find(docMatchesItemHints);
          matchedByItem = Boolean(chosen);

          // Prioritas 3 & 4 (Fallback Pilihan 1 bila barang tidak ketemu di PENDING maupun BELUM ERP):
          // Utamakan PENDING terbaru -> BELUM ERP terbaru -> faktur terbaru apa saja (jika semua sudah ERP)
          if (!chosen && pendingDocs.length > 0) chosen = pendingDocs[0];
          if (!chosen && nonErpShippedDocs.length > 0) chosen = nonErpShippedDocs[0];
          if (!chosen) chosen = sortedAll[0];

          if (chosen) {
            invDocRef = chosen.ref || null;
            invData = typeof chosen.data === 'function' ? chosen.data() : chosen;
            targetInvNo = invData.invoiceNo || chosen.id;
          }
        }
      } catch (e) {
        console.warn('[REVISI CUSTOMER LOOKUP WARN]', e.message);
      }

      var _revItemHints = itemHints;
      var _revIsPureAdd = isPureAdd;
      var _revMatchedByItem = matchedByItem;
      var _revItemInChosen = invData ? docMatchesItemHints(invData) : false;
    }

    // Fallback untuk unit testing tanpa live db: dukung payload.mockInvoice
    if (!invData && payload && payload.mockInvoice) {
      invData = payload.mockInvoice;
      targetInvNo = invData.invoiceNo || 'MOCK';
    }

    const wrapResult = (reply, extra = {}) => (isBatchItem ? { reply, ...extra } : reply);

    if (!invData || !targetInvNo) {
      return wrapResult(
        `🤖 *[L-W.A.V.I.S]*\n` +
        `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
        `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `Halo ${senderName}! Untuk merevisi pesanan, mohon sebutkan nomor fakturnya atau quote (balas) pesan PO yang ingin direvisi ya. 😊\n\n` +
        `💡 *Contoh:* \`revisi PO 699 brs merah jadi 35 karton\`\n` +
        `Atau quote chat rincian order sebelumnya dengan ketik \`revisi brs merah jadi 35 karton\`.`,
        { invoiceNo: null, _rejected: false, _updated: false }
      );
    }

    // 2. SOP BISNIS MUTLAK: CEK STATUS FAKTUR (DIKIRIM & PARSIAL DITOLAK OTOMATIS VS PENDING)
    const statusFaktur = String(invData.status || 'PENDING').toUpperCase();
    const customerDisplay = invData.aliasName ? `${invData.aliasName} (${invData.customerName})` : (invData.customerName || 'Toko Pelanggan');
    const chosenIsErp = Boolean(invData.erpSyncDate || invData.erpDate || invData.erpSynced || invData.isErp);
    const missingItemNote = (
      typeof _revItemHints !== 'undefined' &&
      Array.isArray(_revItemHints) &&
      _revItemHints.length > 0 &&
      !_revIsPureAdd &&
      !_revMatchedByItem &&
      !_revItemInChosen
    )
      ? `Barang *${_revItemHints.join(', ')}* tidak ditemukan pada faktur PENDING maupun yang belum ERP milik ${customerDisplay}.`
      : null;

    if (statusFaktur === 'DIKIRIM' || statusFaktur === 'PARSIAL') {
      const statusText = statusFaktur === 'PARSIAL' ? '*PARSIAL* (sebagian barang sudah dikirim)' : '*DIKIRIM*';
      const titleSuffix = statusFaktur === 'PARSIAL' ? 'SUDAH PARSIAL' : 'SUDAH DIKIRIM';
      const erpInfo = chosenIsErp ? ' dan *SUDAH ERP*' : '';
      const missingLine = missingItemNote ? `ℹ️ ${missingItemNote}\n\n` : '';
      return wrapResult(
        `⚠️ *[REVISI PO DITOLAK: ${titleSuffix}]*\n` +
        `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
        `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `Halo ${senderName}!\n\n` +
        missingLine +
        `Faktur terbaru *#${targetInvNo}* untuk *${customerDisplay}* saat ini sudah berstatus ${statusText}${erpInfo} 🚚 (barang sudah diserahkan ke armada pengiriman / logistik).\n\n` +
        `⛔ Sesuai SOP operasional, pesanan yang sudah *DIKIRIM / PARSIAL* tidak dapat direvisi secara otomatis oleh L-W.A.V.I.S.\n\n` +
        `📞 *Tindakan Selanjutnya:*\n` +
        `Silakan hubungi Admin / Kasir secara langsung untuk penyesuaian manual (surat jalan susulan atau retur ya). 🙏\n` +
        `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        this.generateSmartFooter('PO_REVISION_REJECTED', { senderName }),
        { invoiceNo: targetInvNo, statusFaktur, _isErp: chosenIsErp, _missingItemNote: missingItemNote, _rejected: true, _updated: false }
      );
    }

    // 3. JIKA STATUS PENDING -> LAKUKAN PARSING & REVISI
    let items = Array.isArray(invData.items) ? [...invData.items] : [];
    const actions = this.parseAllRevisionActions(text, items);
    if (!actions || actions.length === 0) {
      const currentItemList = items.length > 0
        ? items.map((it, idx) => {
            const pcs = Number(it.qty) || 0;
            const isi = Number(it.isiKarton) || 15;
            const ktn = (typeof it.cartonCount === 'number' && it.cartonCount > 0)
              ? it.cartonCount
              : (isi > 0 && pcs > 0 ? Math.round((pcs / isi) * 100) / 100 : 0);
            const priceStr = (typeof it.price === 'number' && it.price > 0)
              ? ` @Rp ${Math.round(it.price).toLocaleString('id-ID')}`
              : '';
            return `${idx + 1}. *${it.productName}* — ${ktn} Ktn (${pcs} pcs)${priceStr}`;
          }).join('\n')
        : '(Faktur belum memiliki daftar barang)';
      return wrapResult(
        `🤖 *[L-W.A.V.I.S]*\n` +
        `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
        `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `Halo ${senderName}! Perintah revisi belum terdeteksi dengan jelas pada Faktur *#${targetInvNo}*.\n\n` +
        `*Barang yang ada di Faktur #${targetInvNo}:*\n${currentItemList}\n\n` +
        `💡 *Contoh format yang bisa Anda gunakan:*\n` +
        `• Tambah Item: \`tambah brs 24 10 karton\` atau \`tambahkan sosis cocktail 5 karton\`\n` +
        `• Hapus (nama/nomor baris): \`hapus brs 13\` atau \`hapus item nomor 2\`\n` +
        `• Ubah Qty (nama/nomor baris): \`revisi brs 24 jadi 15 karton\` atau \`revisi nomor 1 jadi 40 ktn\`\n` +
        `• Ganti Barang: \`ganti brs 13 jadi sosis cocktail 10 ktn\``,
        { invoiceNo: targetInvNo, statusFaktur, _rejected: false, _updated: false }
      );
    }

    const hasAddAction = actions.some(a => a.action === 'ADD');
    if (items.length === 0 && !hasAddAction) {
      return wrapResult(`⚠️ Faktur #${targetInvNo} tidak memiliki daftar barang yang dapat direvisi.`, { invoiceNo: targetInvNo, statusFaktur, _rejected: false, _updated: false });
    }

    const deleteIndices = [];
    const deletedItemNames = [];
    const revisionLogs = [];
    const unchangedLogs = [];
    const notFoundQueries = [];
    const touchedItemIndices = new Set();
    const isFullListRevision = Boolean(actions._isFullListRevision);
    const originalItemCount = items.length;

    for (const act of actions) {
      if (act.action === 'DELETE' || act.action === 'CANCEL_QTY') {
        const idx = (typeof act.targetIndex === 'number' && act.targetIndex >= 0 && act.targetIndex < items.length)
          ? act.targetIndex
          : this.matchItemFromList(act.targetQuery, items);
        if (idx !== -1) {
          if (act.action === 'CANCEL_QTY' && act.qty > 0) {
            // Opsi A: Kurangi qty sebesar yang dibatalkan; jika hasilnya <= 0 baru hapus barisnya
            const targetItem = { ...items[idx] };
            const oldQtyPcs = Number(targetItem.qty) || 0;
            const isiKtn = (typeof targetItem.isiKarton === 'number' && targetItem.isiKarton > 0)
              ? targetItem.isiKarton
              : (targetItem.cartonCount > 0 && oldQtyPcs > 0 ? Math.round(oldQtyPcs / targetItem.cartonCount) : 15);
            const unit = (act.unit || 'karton').toLowerCase();
            let cancelPcs = 0;
            if (['roll', 'rol', 'pcs', 'pack', 'pak', 'pc', 'batang'].includes(unit)) {
              cancelPcs = Math.round(act.qty);
            } else if (['bal', 'ball'].includes(unit)) {
              cancelPcs = Math.round(act.qty * 25);
            } else {
              cancelPcs = Math.round(act.qty * isiKtn);
            }
            const remainingPcs = oldQtyPcs - cancelPcs;
            if (remainingPcs <= 0) {
              if (!deleteIndices.includes(idx)) {
                deleteIndices.push(idx);
                deletedItemNames.push(targetItem.productName || 'PRODUK');
              }
            } else {
              touchedItemIndices.add(idx);
              const newCartonQty = isiKtn > 0 ? (remainingPcs / isiKtn) : 0;
              const unitPrice = Number(targetItem.price) || 0;
              const discPct = Number(targetItem.discountPercent) || 0;
              const discAmt = Number(targetItem.discountAmount) || 0;
              const grossTotal = remainingPcs * unitPrice;
              const calcDiscAmt = discPct > 0 ? (grossTotal * discPct / 100) : (discAmt > 0 ? discAmt : 0);
              targetItem.qty = remainingPcs;
              targetItem.cartonCount = newCartonQty;
              targetItem.subtotal = Math.round(grossTotal - calcDiscAmt);
              if (targetItem.sizeGrams) {
                targetItem.weightKg = Math.round((remainingPcs * Number(targetItem.sizeGrams)) / 1000 * 100) / 100;
              }
              targetItem._isRevised = true;
              items[idx] = targetItem;
              const remDisplay = (newCartonQty % 1 === 0) ? `${newCartonQty} ktn` : `${remainingPcs} pcs`;
              revisionLogs.push(`Kurangi ${targetItem.productName} -${act.qty} ${unit} (Sisa: ${remDisplay})`);
            }
          } else {
            if (!deleteIndices.includes(idx)) {
              deleteIndices.push(idx);
              deletedItemNames.push(items[idx].productName || 'PRODUK');
            }
          }
        } else {
          notFoundQueries.push(act.targetQuery);
        }
      } else if (act.action === 'SWAP') {
        const idx = this.matchItemFromList(act.oldQuery, items);
        if (idx === -1) {
          notFoundQueries.push(act.oldQuery);
          continue;
        }
        touchedItemIndices.add(idx);

        const targetOldItem = items[idx];
        const oldItemName = targetOldItem.productName || 'PRODUK LAMA';

        // Cari produk pengganti di history customer & katalog master
        let customerHistory = [];
        if (invData.customerId && this.firebaseAdapter?.getCustomerProductMemory) {
          try {
            customerHistory = await this.firebaseAdapter.getCustomerProductMemory(invData.customerId);
          } catch (_) {}
        }

        let newPricing = null;
        let targetNewProduct = null;
        if (customerHistory.length > 0 && this.autoPoProcessor?.matchProductFromHistory) {
          const histMatch = this.autoPoProcessor.matchProductFromHistory(act.newQuery, customerHistory);
          if (histMatch) {
            newPricing = histMatch;
            targetNewProduct = products.find(p =>
              (histMatch.productId && p.id === histMatch.productId) ||
              (histMatch.productName && (p.productName === histMatch.productName || p.name === histMatch.productName))
            );
          }
        }

        if (!targetNewProduct) {
          targetNewProduct = this.matchProductFromQuery(act.newQuery, products);
        }

        if (!targetNewProduct && products.length > 0) {
          const cleanNew = normalizeText(act.newQuery);
          targetNewProduct = products.find(p => {
            const pName = normalizeText(p.productName || p.name || '');
            return pName.includes(cleanNew) || cleanNew.split(/\s+/).every(w => pName.includes(w));
          });
        }

        if (!targetNewProduct) {
          return wrapResult(
            `🤖 *[L-W.A.V.I.S]*\n` +
            `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
            `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
            `Halo ${senderName}! Produk pengganti (*${act.newQuery}*) tidak ditemukan dalam katalog master produk.\n\n` +
            `Mohon periksa kembali penulisan nama produk penggantinya ya. 😊`,
            { invoiceNo: targetInvNo, statusFaktur, _rejected: false, _updated: false }
          );
        }

        const oldPcsPerKtn = Number(targetOldItem.isiKarton) || 15;
        const oldCarton = (typeof targetOldItem.cartonCount === 'number' && targetOldItem.cartonCount > 0)
          ? targetOldItem.cartonCount
          : (targetOldItem.qty && oldPcsPerKtn > 0 ? Math.round(targetOldItem.qty / oldPcsPerKtn) : 1);
        const pcsPerKtn = Number(targetNewProduct.isiKarton) || 15;
        const rawQty = (act.qty && act.qty > 0 && !isNaN(act.qty)) ? act.qty : oldCarton;
        const unit = (act.unit || 'karton').toLowerCase();

        let newCartonQty = 0;
        let newQtyPcs = 0;

        if (['roll', 'rol', 'pcs', 'pack', 'pak', 'pc', 'batang'].includes(unit)) {
          newQtyPcs = Math.round(rawQty);
          newCartonQty = pcsPerKtn > 0 ? (newQtyPcs / pcsPerKtn) : 1;
        } else if (['bal', 'ball'].includes(unit)) {
          newQtyPcs = Math.round(rawQty * 25);
          newCartonQty = pcsPerKtn > 0 ? (newQtyPcs / pcsPerKtn) : rawQty;
        } else {
          newCartonQty = rawQty;
          newQtyPcs = Math.round(newCartonQty * pcsPerKtn);
        }

        let unitPrice = Number(targetNewProduct.price) || 0;
        let discPct = 0;
        let discAmt = 0;

        if (newPricing && newPricing.price > 0) {
          unitPrice = newPricing.price;
          discPct = newPricing.discountPercent || 0;
          discAmt = newPricing.discountAmount || 0;
        } else if (invData.customerId && this.firebaseAdapter?.getLastCustomerProductPricing) {
          try {
            const lastPrc = await this.firebaseAdapter.getLastCustomerProductPricing(
              invData.customerId,
              targetNewProduct.id,
              targetNewProduct.productName || targetNewProduct.name
            );
            if (lastPrc && lastPrc.price > 0) {
              unitPrice = lastPrc.price;
              discPct = lastPrc.discountPercent || 0;
              discAmt = lastPrc.discountAmount || 0;
            }
          } catch (_) {}
        }

        const grossTotal = newQtyPcs * unitPrice;
        const calcDiscAmt = discPct > 0 ? (grossTotal * discPct / 100) : (discAmt > 0 ? discAmt : 0);
        const newSubtotal = Math.round(grossTotal - calcDiscAmt);

        const newProductName = targetNewProduct.productName || targetNewProduct.name || 'PRODUK';
        const sizeGrams = Number(targetNewProduct.sizeGrams) || 500;
        const weightKg = Math.round(newQtyPcs * sizeGrams / 1000 * 100) / 100;

        const swappedItem = {
          productId: targetNewProduct.id || '',
          productName: newProductName,
          price: unitPrice,
          qty: newQtyPcs,
          isiKarton: pcsPerKtn,
          cartonCount: newCartonQty,
          discountPercent: discPct,
          discountAmount: discAmt,
          subtotal: newSubtotal,
          sizeGrams: sizeGrams,
          weightKg: weightKg,
          isBonus: false,
          _isRevised: true,
          _isSwapped: true,
          _oldProductName: oldItemName
        };

        items[idx] = swappedItem;
        revisionLogs.push(`Ganti ${oldItemName} -> ${newProductName} (${newCartonQty} ktn)`);
      } else if (act.action === 'QTY') {
        const idx = (typeof act.targetIndex === 'number' && act.targetIndex >= 0 && act.targetIndex < items.length)
          ? act.targetIndex
          : this.matchItemFromList(act.targetQuery, items);
        if (idx === -1) {
          notFoundQueries.push(act.targetQuery);
          continue;
        }

        const rawQty = Number(act.qty);
        if (isNaN(rawQty) || rawQty <= 0) {
          continue;
        }

        touchedItemIndices.add(idx);
        const targetItem = { ...items[idx] };
        const oldQtyPcs = Number(targetItem.qty) || 0;

        const getIsiKtn = (it) => {
          if (typeof it.isiKarton === 'number' && it.isiKarton > 0) return it.isiKarton;
          const found = products.find(p => (it.productId && p.id === it.productId) || (it.productName && (p.productName === it.productName || p.name === it.productName)));
          if (found && found.isiKarton) return Number(found.isiKarton);
          if (it.cartonCount > 0 && it.qty > 0) return Math.round(it.qty / it.cartonCount);
          return 15;
        };

        const isiKtn = getIsiKtn(targetItem);
        const unit = (act.unit || 'karton').toLowerCase();

        let newCartonQty = 0;
        let newQtyPcs = 0;

        if (['roll', 'rol', 'pcs', 'pack', 'pak', 'pc', 'batang'].includes(unit)) {
          newQtyPcs = Math.round(rawQty);
          newCartonQty = isiKtn > 0 ? (newQtyPcs / isiKtn) : 1;
        } else if (['bal', 'ball'].includes(unit)) {
          newQtyPcs = Math.round(rawQty * 25);
          newCartonQty = isiKtn > 0 ? (newQtyPcs / isiKtn) : rawQty;
        } else {
          newCartonQty = rawQty;
          newQtyPcs = Math.round(newCartonQty * isiKtn);
        }

        const unitPrice = Number(targetItem.price) || 0;
        const discPct = Number(targetItem.discountPercent) || 0;
        const discAmt = Number(targetItem.discountAmount) || 0;
        const grossTotal = newQtyPcs * unitPrice;
        const calcDiscAmt = discPct > 0 ? (grossTotal * discPct / 100) : (discAmt > 0 ? discAmt : 0);
        const newSubtotal = Math.round(grossTotal - calcDiscAmt);

        targetItem.cartonCount = newCartonQty;
        targetItem.qty = newQtyPcs;
        targetItem.subtotal = newSubtotal;
        if (targetItem.sizeGrams) {
          targetItem.weightKg = Math.round((newQtyPcs * Number(targetItem.sizeGrams)) / 1000 * 100) / 100;
        }
        const qtyActuallyChanged = oldQtyPcs !== newQtyPcs;
        if (qtyActuallyChanged) {
          targetItem._isRevised = true;
        } else {
          delete targetItem._isRevised;
        }

        items[idx] = targetItem;
        const unitDisplay = (newCartonQty % 1 === 0) ? `${newCartonQty} ktn` : `${newQtyPcs} ${unit}`;
        if (qtyActuallyChanged) {
          revisionLogs.push(`${targetItem.productName} -> ${unitDisplay}`);
        } else {
          unchangedLogs.push(`${targetItem.productName} tetap ${unitDisplay}`);
        }
      } else if (act.action === 'ADD') {
        let customerHistory = [];
        if (invData.customerId && this.firebaseAdapter?.getCustomerProductMemory) {
          try {
            customerHistory = await this.firebaseAdapter.getCustomerProductMemory(invData.customerId);
          } catch (_) {}
        }

        let matchedProduct = null;
        let historyPricing = null;

        // PRIORITAS 0: Cek apakah item sudah ada di faktur saat ini (Prioritas Utama Konteks Percakapan Revisi)
        const existingInvoiceIdx = this.matchItemFromList(act.productQuery, items);
        if (existingInvoiceIdx !== -1) {
          matchedProduct = items[existingInvoiceIdx];
        }

        // PRIORITAS 1: Cek Customer History (AI belajar dari kebiasaan customer AW FF)
        if (!matchedProduct && customerHistory.length > 0 && this.autoPoProcessor?.matchProductFromHistory) {
          const histMatch = this.autoPoProcessor.matchProductFromHistory(act.productQuery, customerHistory);
          if (histMatch) {
            historyPricing = histMatch;
            matchedProduct = products.find(p =>
              (histMatch.productId && p.id === histMatch.productId) ||
              (histMatch.productName && (p.productName === histMatch.productName || p.name === histMatch.productName))
            );
            if (!matchedProduct) {
              matchedProduct = products.find(p =>
                (p.productName || p.name || '').toLowerCase().includes((histMatch.productName || '').toLowerCase())
              );
            }
            if (!matchedProduct) {
              matchedProduct = {
                id: histMatch.productId || '',
                productName: histMatch.productName,
                name: histMatch.productName,
                price: histMatch.price,
                isiKarton: 15,
                sizeGrams: 500
              };
            }
          }
        }

        // PRIORITAS 2: Cek AI Knowledge Rules (product_alias)
        if (!matchedProduct) {
          const rules = this.autoPoProcessor?.cachedRules || [];
          const prodRules = rules.filter(r => r.type === 'product_alias');
          const cleanQ = normalizeText(act.productQuery);
          for (const r of prodRules) {
            let from = normalizeText(r.keyword || r.from || '');
            if (from && (cleanQ === from || cleanQ.includes(from) || from.includes(cleanQ))) {
              if (r.targetId) {
                const p = products.find(prod => prod.id === r.targetId);
                if (p) { matchedProduct = p; break; }
              }
              const toNorm = normalizeText(r.mappedValue || r.to || '');
              const p = products.find(prod => {
                const pn = normalizeText(prod.productName || prod.name || '');
                return pn === toNorm || pn.includes(toNorm) || toNorm.includes(pn);
              });
              if (p) { matchedProduct = p; break; }
            }
          }
        }

        // PRIORITAS 3: Match via matchProductFromQuery atau fuzzy search ke master products
        if (!matchedProduct) {
          matchedProduct = this.matchProductFromQuery(act.productQuery, products);
        }
        if (!matchedProduct && products.length > 0) {
          const cleanQ = normalizeText(act.productQuery);
          matchedProduct = products.find(p => {
            const pName = normalizeText(p.productName || p.name || '');
            return pName.includes(cleanQ) || cleanQ.split(/\s+/).every(w => pName.includes(w));
          });
        }

        if (!matchedProduct) {
          notFoundQueries.push(act.productQuery);
          continue;
        }

        // Tentukan Harga & Diskon Pelanggan
        let unitPrice = Number(matchedProduct.price) || 0;
        let discPct = 0;
        let discAmt = 0;

        if (historyPricing && historyPricing.price > 0) {
          unitPrice = historyPricing.price;
          discPct = historyPricing.discountPercent || 0;
          discAmt = historyPricing.discountAmount || 0;
        } else if (invData.customerId && this.firebaseAdapter?.getLastCustomerProductPricing) {
          try {
            const lastPrc = await this.firebaseAdapter.getLastCustomerProductPricing(
              invData.customerId,
              matchedProduct.id,
              matchedProduct.productName || matchedProduct.name
            );
            if (lastPrc && lastPrc.price > 0) {
              unitPrice = lastPrc.price;
              discPct = lastPrc.discountPercent || 0;
              discAmt = lastPrc.discountAmount || 0;
            }
          } catch (_) {}
        }

        // Konversi Kemasan & Qty (Mendukung karton, pcs, roll, bal)
        const pcsPerKtn = Number(matchedProduct.isiKarton) || 15;
        const rawQty = (act.qty && act.qty > 0 && !isNaN(act.qty)) ? act.qty : 1;
        const unit = (act.unit || 'karton').toLowerCase();

        let addCartonQty = 0;
        let addQtyPcs = 0;

        if (['roll', 'rol', 'pcs', 'pack', 'pak', 'pc', 'batang'].includes(unit)) {
          addQtyPcs = Math.round(rawQty);
          addCartonQty = pcsPerKtn > 0 ? (addQtyPcs / pcsPerKtn) : 1;
        } else if (['bal', 'ball'].includes(unit)) {
          addQtyPcs = Math.round(rawQty * 25);
          addCartonQty = pcsPerKtn > 0 ? (addQtyPcs / pcsPerKtn) : rawQty;
        } else {
          addCartonQty = rawQty;
          addQtyPcs = Math.round(addCartonQty * pcsPerKtn);
        }

        const sizeGrams = Number(matchedProduct.sizeGrams) || 500;
        const addWeightKg = Math.round(addQtyPcs * sizeGrams / 1000 * 100) / 100;

        const grossTotal = addQtyPcs * unitPrice;
        const calcDiscAmt = discPct > 0 ? (grossTotal * discPct / 100) : (discAmt > 0 ? discAmt : 0);
        const addSubtotal = Math.round(grossTotal - calcDiscAmt);
        const prodName = matchedProduct.productName || matchedProduct.name || 'PRODUK';

        const unitDisplay = (addCartonQty % 1 === 0) ? `${addCartonQty} ktn` : `${addQtyPcs} ${unit}`;

        // Periksa apakah barang sudah ada di faktur
        const existingIdx = items.findIndex(it =>
          (matchedProduct.id && it.productId && it.productId === matchedProduct.id) ||
          ((it.productName || '').toLowerCase().trim() === prodName.toLowerCase().trim())
        );

        if (existingIdx !== -1) {
          touchedItemIndices.add(existingIdx);
          const it = { ...items[existingIdx] };
          if (act.replaceIfExists) {
            // Mode daftar revisi: set qty target (bukan menjumlahkan dengan qty lama)
            const oldQtyPcs = Number(it.qty) || 0;
            it.cartonCount = addCartonQty;
            it.qty = addQtyPcs;
            it.subtotal = addSubtotal;
            if (it.sizeGrams) {
              it.weightKg = Math.round(it.qty * Number(it.sizeGrams) / 1000 * 100) / 100;
            }
            if (oldQtyPcs !== addQtyPcs) {
              it._isRevised = true;
              revisionLogs.push(`${prodName} -> ${unitDisplay}`);
            } else {
              delete it._isRevised;
              unchangedLogs.push(`${prodName} tetap ${unitDisplay}`);
            }
            items[existingIdx] = it;
          } else {
            // Barang sudah ada di faktur & perintah eksplisit tambah: akumulasikan kuantitas
            const existingCarton = (typeof it.cartonCount === 'number' && it.cartonCount > 0)
              ? it.cartonCount
              : (pcsPerKtn > 0 ? (it.qty / pcsPerKtn) : 0);
            it.cartonCount = existingCarton + addCartonQty;
            it.qty = (it.qty || 0) + addQtyPcs;
            it.subtotal = (it.subtotal || 0) + addSubtotal;
            if (it.sizeGrams) {
              it.weightKg = Math.round(it.qty * Number(it.sizeGrams) / 1000 * 100) / 100;
            }
            it._isRevised = true;
            items[existingIdx] = it;
            const totalUnitDisplay = (it.cartonCount % 1 === 0) ? `${it.cartonCount} ktn` : `${it.qty} pcs`;
            revisionLogs.push(`Tambah ${prodName} +${unitDisplay} (Total: ${totalUnitDisplay})`);
          }
        } else {
          // Barang baru: sisipkan ke faktur
          const newItem = {
            productId: matchedProduct.id || '',
            productName: prodName,
            price: unitPrice,
            qty: addQtyPcs,
            isiKarton: pcsPerKtn,
            cartonCount: addCartonQty,
            discountPercent: discPct,
            discountAmount: discAmt,
            subtotal: addSubtotal,
            sizeGrams: sizeGrams,
            weightKg: addWeightKg,
            isBonus: false,
            _isRevised: true,
            _isAdded: true
          };
          items.push(newItem);
          touchedItemIndices.add(items.length - 1);
          revisionLogs.push(`Tambah ${prodName} (${unitDisplay})`);
        }
      }
    }

    // Pada mode Revisi Daftar Lengkap (Full Replace): hapus item lama yang tidak lagi ada di daftar revisi
    if (isFullListRevision && touchedItemIndices.size > 0 && notFoundQueries.length === 0) {
      for (let i = 0; i < originalItemCount; i++) {
        if (!touchedItemIndices.has(i) && !deleteIndices.includes(i)) {
          deleteIndices.push(i);
          deletedItemNames.push(items[i].productName || 'PRODUK');
        }
      }
    }

    // Jika perintah revisi menghasilkan item tetap (qty sudah sama persis) dan tidak ada perubahan lain
    if (revisionLogs.length === 0 && unchangedLogs.length > 0 && deleteIndices.length === 0) {
      revisionLogs.push(...unchangedLogs);
    }

    // Eksekusi penghapusan jika ada item yang ditandai hapus
    if (deleteIndices.length > 0) {
      if (items.length - deleteIndices.length <= 0) {
        return wrapResult(
          `⚠️ *[PENGHAPUSAN ITEM DITOLAK]*\n` +
          `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
          `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
          `Halo ${senderName}!\n\n` +
          `Semua barang di Faktur #${targetInvNo} tidak boleh dihapus seluruhnya hingga kosong.\n` +
          `Faktur tidak boleh berstatus kosong. Jika ingin membatalkan seluruh pesanan Faktur #${targetInvNo}, silakan konfirmasi langsung ke Admin / Kasir ya! 🙏`,
          { invoiceNo: targetInvNo, statusFaktur, _rejected: false, _updated: false }
        );
      }

      deleteIndices.sort((a, b) => b - a);
      for (const idx of deleteIndices) {
        items.splice(idx, 1);
      }
      revisionLogs.push(`Hapus ${deletedItemNames.join(', ')}`);
    }

    if (revisionLogs.length === 0 && notFoundQueries.length > 0) {
      const currentItemList = items.map((it, idx) => `${idx + 1}. ${it.productName}`).join('\n');
      return wrapResult(
        `🤖 *[L-W.A.V.I.S]*\n` +
        `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
        `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
        `Halo ${senderName}! Barang yang ingin direvisi/ditambahkan (*${notFoundQueries.join(', ')}*) tidak ditemukan di Faktur *#${targetInvNo}* maupun katalog produk.\n\n` +
        `*Barang yang ada di Faktur #${targetInvNo}:*\n${currentItemList}\n\n` +
        `💡 *Contoh format:* \`tambah brs 24 10 karton\` atau \`revisi ${items[0]?.productName || 'nama barang'} jadi 10 karton\``,
        { invoiceNo: targetInvNo, statusFaktur, _rejected: false, _updated: false }
      );
    }

    // Hitung ulang grand total invoice
    let newGrandTotal = 0;
    for (const it of items) {
      newGrandTotal += (it.isBonus ? 0 : Number(it.subtotal || 0));
    }
    invData.items = items;
    invData.grandTotal = Math.round(newGrandTotal);

    const revisionNote = `Revisi WA L-W.A.V.I.S: ${revisionLogs.join(' | ')}`;

    // Simpan pembaruan ke Firestore jika terhubung
    const cleanItemsForDb = items.map(it => {
      const c = { ...it };
      delete c._isRevised;
      delete c._isSwapped;
      delete c._isAdded;
      delete c._oldProductName;
      return c;
    });

    const cleanTransactionNote = (invData.note && !invData.note.toLowerCase().includes('revisi wa l-w.a.v.i.s'))
      ? invData.note.trim()
      : '';

    try {
      if (invDocRef) {
        const updatePayload = {
          items: cleanItemsForDb,
          grandTotal: invData.grandTotal,
          note: cleanTransactionNote,
          updatedAt: new Date()
        };
        if (this.firebaseAdapter?.mode === 'admin') {
          await invDocRef.update(updatePayload);
        } else if (this.firebaseAdapter?.clientSdk) {
          const { updateDoc } = this.firebaseAdapter.clientSdk;
          await updateDoc(invDocRef, updatePayload);
        }
      }

      if (payload && payload.chatDocId && this.firebaseAdapter?.updateChatDocument) {
        await this.firebaseAdapter.updateChatDocument(payload.chatDocId, {
          status: 'processed',
          createdInvoiceNo: `${targetInvNo} (UPDATED)`,
          createdTransactionId: targetInvNo,
          isReplySent: true,
          revisionLog: revisionNote,
          note: revisionNote
        });
      }

      let confSubtitle = '';
      if (deleteIndices.length > 0 && revisionLogs.length === 1) {
        confSubtitle = `Barang *${deletedItemNames.join(' dan ')}* berhasil dihapus dari Faktur #${targetInvNo}:`;
      } else if (revisionLogs.length === 1 && revisionLogs[0].startsWith('Tambah ')) {
        confSubtitle = `Barang *${revisionLogs[0].replace(/^Tambah\s+/, '')}* berhasil ditambahkan ke Faktur #${targetInvNo}:`;
      } else {
        confSubtitle = `Revisi pesanan Faktur #${targetInvNo} berhasil diperbarui di sistem:`;
      }

      // Format balasan konfirmasi resmi revisi
      const confReply = this.formatPoConfirmation(invData, senderName, {
        title: 'REVISI PO BERHASIL DIPROSES: L-W.A.V.I.S',
        subtitle: confSubtitle,
        isRevised: true
      });
      return wrapResult(confReply, { invoiceNo: targetInvNo, statusFaktur, _rejected: false, _updated: true });
    } catch (err) {
      console.error('[L-W.A.V.I.S UPDATE TRANSACTION ERROR]', err.message);
      return wrapResult(`⚠️ Gagal memperbarui transaksi #${targetInvNo}: ${err.message}`, { invoiceNo: targetInvNo, statusFaktur, _rejected: false, _updated: false });
    }
  }

  /**
   * Helper pencocokan item dari daftar produk di faktur (terhubung dengan ai_knowledge_rules)
   */
  matchItemFromList(targetQuery, items) {
    const prepDomainText = (raw) => normalizeText(
      String(raw || '')
        .replace(/[•●○◦▪▫‣⁃]/g, ' ')
        .replace(/\b(\d+)\s*(gr|gram|g|kg)\b/gi, '$1 $2')
        .replace(/\b(fiva|fv|gr|gram|g|kg)\b/gi, ' ')
        .replace(/\b(beres|beras)\b/gi, 'brs')
        .replace(/\bbratwust\b/gi, 'bratwurst')
        .replace(/\brolade\b/gi, 'rollade')
        .replace(/\b(?:cooktail|coctail|cocktil)\b/gi, 'cocktail')
    )
      .replace(/\b(item|barang|produk|yang|pesanan|order|po|faktur|invoice)\b/gi, ' ')
      .replace(/\s+/g, ' ')
      .trim();

    let cleanQ = prepDomainText(targetQuery);
    if (!cleanQ) return -1;

    // 0. Konsultasi AI Knowledge Rules (ai_knowledge_rules / product_alias) sebelum pencocokan kata
    let matchedViaKnowledgeRule = false;
    const rules = (this.autoPoProcessor?.cachedRules || [])
      .filter(r => r && r.type === 'product_alias' && (r.keyword || r.from) && (r.mappedValue || r.to))
      .map(r => ({
        kw: prepDomainText(r.keyword || r.from),
        mapped: prepDomainText(r.mappedValue || r.to),
      }))
      .filter(r => r.kw.length >= 3 && r.mapped.length >= 3)
      .sort((a, b) => b.kw.length - a.kw.length);

    for (const rule of rules) {
      const kwPat = new RegExp('(^|\\s)' + rule.kw.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/\s+/g, '\\s+') + '(?=\\s|$)', 'i');
      if (cleanQ === rule.kw || kwPat.test(cleanQ)) {
        cleanQ = rule.mapped;
        matchedViaKnowledgeRule = true;
        break;
      }
    }

    const words = cleanQ.split(/\s+/).filter(w => w.length >= 1);
    const weightSet = new Set(['115', '215', '250', '400', '500', '1000']);
    const extractNumCore = (w) => {
      const m = w.match(/^(\d+)s?$/);
      return m ? m[1] : null;
    };
    const packNumTokens = words
      .map(extractNumCore)
      .filter(n => n !== null && !weightSet.has(n));
    const primaryPackNums = packNumTokens.filter(n => parseInt(n, 10) >= 5);
    const qWeightTokens = words.filter(w => weightSet.has(w));
    const qHasBrs = words.includes('brs');
    const qHasMerah = words.includes('merah');
    const qHasSapi = words.includes('sapi') || words.includes('sp');
    const qHasOri = words.includes('ori') || words.includes('original');

    let bestIdx = -1;
    let bestScore = 0;

    for (let i = 0; i < items.length; i++) {
      const itName = prepDomainText(items[i].productName || items[i].name || '');
      const itWords = itName.split(/\s+/).filter(Boolean);
      const itHasBrs = itWords.includes('brs');
      const itHasCoklat = itWords.includes('coklat');
      const itHasMerah = itWords.includes('merah');
      const itWeights = itWords.filter(w => weightSet.has(w));

      let score = 0;
      let packMatched = 0;
      let wordsMatched = 0;

      for (const w of words) {
        const numCore = extractNumCore(w);
        if (numCore !== null) {
          const numRegex = new RegExp('\\b' + numCore + 's?\\b', 'i');
          if (numRegex.test(itName)) {
            score += 20;
            if (!weightSet.has(numCore)) packMatched++;
            wordsMatched++;
          } else {
            score -= 18;
          }
          continue;
        }

        // Di katalog Fiva: "beres sosis merah" merujuk BRS MERAH, dan "beres sapi"/"beres ori" tanpa merah merujuk BRS COKLAT
        if (w === 'sapi' && qHasBrs && itHasBrs && !qHasMerah) {
          if (itHasCoklat) {
            score += 12;
            wordsMatched++;
          } else if (itHasMerah) {
            score -= 20;
          }
          continue;
        }
        if (w === 'ori' && qHasBrs && itHasBrs && !qHasMerah) {
          if (itHasCoklat || itWords.includes('ori')) {
            score += 12;
            wordsMatched++;
          } else if (itHasMerah) {
            score -= 20;
          }
          continue;
        }
        if (w === 'sosis' && qHasBrs && itHasBrs) {
          wordsMatched++;
          continue;
        }

        if (itWords.includes(w) || itName.includes(w)) {
          score += 8;
          wordsMatched++;
        } else {
          score -= matchedViaKnowledgeRule ? 14 : 8;
        }
      }

      // Cek kecocokan BRS Merah vs Coklat
      if (qHasBrs && itHasBrs) {
        if (qHasMerah && !itHasMerah) continue;
        if ((qHasSapi || qHasOri) && !qHasMerah && itHasMerah) continue;
      }

      // Cek kecocokan gramatur eksplisit (250 vs 400 vs 500 vs 1000)
      if (qWeightTokens.length > 0 && itWeights.length > 0) {
        const anyWeightMatch = qWeightTokens.some(w => itWeights.includes(w));
        if (!anyWeightMatch) continue;
      }

      // Jika query menyebutkan seri angka isi karton (misal 24/24s, 13/13s, 7/7s), angka seri utama (>= 5) wajib cocok seluruhnya
      if (primaryPackNums.length > 0) {
        const allPrimaryMatched = primaryPackNums.every(pn => new RegExp('\\b' + pn + 's?\\b', 'i').test(itName));
        if (!allPrimaryMatched) continue;
      } else if (packNumTokens.length > 0 && packMatched === 0) {
        continue;
      }

      // Jika query terdiri dari beberapa kata dan tidak ada angka seri, minimal sebagian kata harus cocok
      if (words.length > 1 && packNumTokens.length === 0 && wordsMatched < Math.ceil(words.length / 2)) {
        continue;
      }

      // Jika query berasal dari rule AI Knowledge, semua kata khas (non-angka & non-gramatur) dari produk target wajib ada
      if (matchedViaKnowledgeRule) {
        const distinctiveWords = words.filter(w => extractNumCore(w) === null && !weightSet.has(w));
        if (distinctiveWords.some(dw => !itWords.includes(dw) && !itName.includes(dw))) {
          continue;
        }
      }

      if (score > bestScore && score >= 5) {
        bestScore = score;
        bestIdx = i;
      }
    }

    if (bestIdx === -1 && cleanQ.length >= 2 && packNumTokens.length === 0) {
      for (let i = 0; i < items.length; i++) {
        const itName = prepDomainText(items[i].productName || items[i].name || '');
        if (itName.includes(cleanQ) || cleanQ.includes(itName)) {
          return i;
        }
      }
    }

    return bestIdx;
  }

  /**
   * Helper parsing 1 item dan kuantitas untuk penambahan item (mendukung format angka di depan/belakang)
   */
  parseSingleItemAndQty(raw) {
    let s = String(raw || '')
      .replace(/^[•●○◦▪▫‣⁃\-\*\+]+\s*/, '')
      .replace(/^[0-9]+[.)]\s*/, '')
      .trim();

    // Pisahkan elipsis/titik ganda sebelum qty (misal: "500 gr...1 k" -> "500 gr 1 k")
    s = s.replace(/\.{2,}/g, ' ').replace(/\s+/g, ' ').trim();

    // Bersihkan kata-kata percakapan / partikel di akhir (saja, aja, ya, dong, min, pak, dll)
    const trailingStopWordsRegex = /[\s,]+(?:saja|aja|aj|sj|ya|yaa|yah|dong|dunk|dng|deh|nih|lah|lh|mas|masnya|pak|pakbos|kak|kakak|min|mimin|admin|bos|boss|bosque|om|gan|tolong|mohon)$/i;
    while (trailingStopWordsRegex.test(s)) {
      s = s.replace(trailingStopWordsRegex, '').trim();
    }
    // Bersihkan prefix perintah revisi/tambah jika terbawa
    s = s.replace(/^(?:tolong\s+|mohon\s+|revisi\s+|ubah\s+|tambah\s+|tambahkan\s+)+/i, '').trim();

    const canonicalUnit = (u) => {
      const low = String(u || '').toLowerCase();
      if (['k', 'ktn', 'krton', 'krt', 'karton', 'dus', 'box'].includes(low)) return 'karton';
      if (['pack', 'pak', 'pcs', 'pc'].includes(low)) return 'pcs';
      if (['bal', 'ball'].includes(low)) return 'bal';
      if (['roll', 'rol'].includes(low)) return 'roll';
      return low || 'karton';
    };

    // 1. Qty di depan dengan satuan: '10 karton brs 24' / '5k brs merah'
    const m1 = s.match(/^(\d+(?:[.,]\d+)?)\s*(k|ktn|krton|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol|batang)\b\s+(.+)$/i);
    if (m1) {
      return {
        product: m1[3].trim(),
        qty: parseFloat(m1[1].replace(',', '.')),
        unit: canonicalUnit(m1[2]),
        hasExplicitQty: true
      };
    }
    // 2. Qty di belakang dengan satuan: 'brs 24 10 karton', '500gr 5k', '500 gr 1 k', '250gr 20pcs'
    const m2 = s.match(/^(.+?)\s+(\d+(?:[.,]\d+)?)\s*(k|ktn|krton|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol|batang)$/i);
    if (m2) {
      return {
        product: m2[1].trim(),
        qty: parseFloat(m2[2].replace(',', '.')),
        unit: canonicalUnit(m2[3]),
        hasExplicitQty: true
      };
    }
    // 3. Qty di belakang TANPA satuan, tapi ada angka seri produk sebelumnya: misal 'brs 24 10' atau 'bratwurst 500 gr 1'
    const m3 = s.match(/^(.+?\b(?:\d+s?|\d+\s*(?:gr|gram|g|kg)))\s+(\d+)$/i);
    if (m3) {
      return {
        product: m3[1].trim(),
        qty: parseFloat(m3[2]),
        unit: 'karton',
        hasExplicitQty: true
      };
    }
    // 4. Qty di belakang tanpa satuan pada nama tanpa angka: misal 'sosis cocktail 10'
    const m4 = s.match(/^([a-zA-Z\s]+?)\s+(\d+)$/);
    if (m4) {
      const num = parseInt(m4[2], 10);
      const isSize = [7, 8, 13, 24, 215, 250, 400, 500, 1000].includes(num) || /^(?:fiva\s+)?(?:brs|beres|beras)$/i.test(m4[1].trim());
      if (!isSize) {
        return {
          product: m4[1].trim(),
          qty: num,
          unit: 'karton',
          hasExplicitQty: true
        };
      }
    }
    // 5. Default: seluruh teks adalah nama produk, qty = 1 (tidak eksplisit)
    return {
      product: s,
      qty: 1,
      unit: 'karton',
      hasExplicitQty: false
    };
  }

  /**
   * Helper parsing seluruh instruksi revisi (mendukung revisi multi-item / batch, multi-line, block header, dan unit-aware)
   */
  parseAllRevisionActions(rawText, currentInvoiceItems = []) {
    let text = String(rawText || '').trim();

    const hasFullOrderHeaderCue = /\b(?:mau\s+order|order\s+ulang|revisi\s+ulang|revisi\s+semua|ganti\s+semua|revisi\s+list|daftar\s+revisi|pakai\s+ini|jadinya\s+ini)\b/i.test(text) ||
      (/\b(?:dari|toko)\s+[a-z0-9]/i.test(text) && /^\s*revisi\s*$/im.test(text));

    // Strip prefix nomor faktur/invoice (misal: "revisi PO 700: " atau "ubah faktur #696")
    text = text.replace(/(?:revisi|ubah)\s*(?:po|faktur|invoice|nota|#)?\s*[:#.]?\s*\d{2,6}\s*[:,-]?/i, ' ');
    text = text.replace(/(?:po|faktur|invoice|nota|#)\s*[:#.]?\s*\d{2,6}/gi, ' ');

    // Normalisasi baris
    const rawLines = text.split(/\r?\n/).map(l => l.trim()).filter(l => l.length > 0);

    const trailingStopWordsRegex = /[\s,]+(?:saja|aja|aj|sj|ya|yaa|yah|dong|dunk|dng|deh|nih|lah|lh|mas|masnya|pak|pakbos|kak|kakak|min|mimin|admin|bos|boss|bosque|om|gan|tolong|mohon)$/i;

    const actions = [];
    let currentBlockMode = null; // 'ADD', 'DELETE', 'SWAP', null
    let explicitActionCount = 0;
    let listItemCount = 0;

    for (let line of rawLines) {
      let cleanLine = line
        .replace(/^[•●○◦▪▫‣⁃]+\s*/, '')
        .replace(/^[0-9]+[.)\-*+]\s*/, '')
        .replace(/^[-*+]\s*/, '')
        .trim();
      if (!cleanLine) continue;

      while (trailingStopWordsRegex.test(cleanLine)) {
        cleanLine = cleanLine.replace(trailingStopWordsRegex, '').trim();
      }
      if (!cleanLine) continue;

      // Abaikan baris pembuka percakapan / nama toko / penutup (misal "Pak mau order", "Dari MMM", "Ada revisi...", "MHN INVOICE DREVISI")
      if (/^(?:(?:pak|bu|mas|kak|min)\s+)?(?:mau\s+order|mau\s+revisi|orderan|pesanan|ada\s+revisi\.{0,4}|leee+\.{0,4}|mhn\s+invoice\s+(?:d\s*revisi|di\s*revisi|direvisi)|tolong\s+(?:d\s*revisi|di\s*revisi|direvisi))$/i.test(cleanLine) ||
          /^(?:dari|untuk|toko|pelanggan)\s+[a-z0-9\s]{2,30}$/i.test(cleanLine)) {
        continue;
      }

      // Deteksi perintah "hanya ... saja" / "cuma ..." / "sisakan ..." -> pertahankan item tersebut, hapus item lainnya
      if (currentInvoiceItems.length > 0 && !/\b(?:jadi|menjadi|ganti|tukar|hapus|dihapus|buang|dibuang|cancel|coret|tambah|tambahkan)\b/i.test(cleanLine)) {
        const keepOnlyMatch = cleanLine.match(/^(?:(?:revisi|ubah|tolong|mohon|minta)\s*[,:\-]?\s*)*(?:hanya|cuma|cm|sisakan|tinggal|tinggalkan|ambil|pakai)\s+(.+)$/i);
        if (keepOnlyMatch) {
          const keepParts = keepOnlyMatch[1]
            .split(/\s*(?:;|\bdan\b|\bserta\b|,(?!\d))\s*/i)
            .map(s => s.trim())
            .filter(Boolean);
          const keepIndices = new Set();
          for (const kp of keepParts) {
            const parsedKeep = this.parseSingleItemAndQty(kp);
            const qText = (parsedKeep?.product || kp).trim();
            const matchedIdx = this.matchItemFromList(qText, currentInvoiceItems);
            if (matchedIdx !== -1) {
              keepIndices.add(matchedIdx);
              if (parsedKeep && parsedKeep.hasExplicitQty && parsedKeep.qty > 0) {
                actions.push({
                  action: 'QTY',
                  targetIndex: matchedIdx,
                  targetQuery: currentInvoiceItems[matchedIdx].productName || qText,
                  qty: parsedKeep.qty,
                  unit: parsedKeep.unit || 'karton'
                });
              }
            }
          }
          if (keepIndices.size > 0) {
            for (let i = 0; i < currentInvoiceItems.length; i++) {
              if (!keepIndices.has(i)) {
                actions.push({
                  action: 'DELETE',
                  targetIndex: i,
                  targetQuery: currentInvoiceItems[i].productName || ''
                });
              }
            }
            continue;
          }
        }
      }

      // Header blok baris (misal 'revisi tambahan', 'tambahan:', 'tambah:', 'hapus:', 'revisi qty:')
      if (/^(?:revisi\s+)?(?:tambahan|tambah|tambahkan|orderan\s+tambahan|order\s+tambahan)\s*[:]?$/i.test(cleanLine)) {
        currentBlockMode = 'ADD';
        continue;
      }
      if (/^(?:revisi\s+)?(?:hapus|penghapusan|dihapus|batal|dibatalkan)\s*[:]?$/i.test(cleanLine)) {
        currentBlockMode = 'DELETE';
        continue;
      }
      if (/^(?:revisi\s+)?(?:ganti|tukar|penggantian|penukaran)\s*[:]?$/i.test(cleanLine)) {
        currentBlockMode = 'SWAP';
        continue;
      }
      if (/^(?:revisi\s+)?(?:ubah\s+qty|ganti\s+qty|revisi)\s*[:]?$/i.test(cleanLine)) {
        currentBlockMode = null;
        continue;
      }

      // Inline header (misal 'tambahan: brs merah 15 ktn' atau 'order tambahan: ...')
      const inlineHeaderMatch = cleanLine.match(/^(?:revisi\s+)?(?:tambahan|tambah|tambahkan|orderan\s+tambahan|order\s+tambahan)\s*[:]\s*(.+)$/i);
      if (inlineHeaderMatch) {
        currentBlockMode = 'ADD';
        cleanLine = inlineHeaderMatch[1].trim();
      }

      const inlineDelHeaderMatch = cleanLine.match(/^(?:revisi\s+)?(?:hapus|penghapusan|dihapus|batal|dibatalkan)\s*[:]\s*(.+)$/i);
      if (inlineDelHeaderMatch) {
        currentBlockMode = 'DELETE';
        cleanLine = inlineDelHeaderMatch[1].trim();
      }

      const inlineSwapHeaderMatch = cleanLine.match(/^(?:revisi\s+)?(?:ganti|tukar|penggantian|penukaran)\s*[:]\s*(.+)$/i);
      if (inlineSwapHeaderMatch) {
        currentBlockMode = 'SWAP';
        cleanLine = inlineSwapHeaderMatch[1].trim();
      }

      const fieldCancelRegexStr = '(?:(?:di\\s*|d\\s*)?(?:hapus|buang|hilangkan|batalkan|batalin|cancel|coret)|(?:tdk|tidak|gk|ga|nggak)\\s*jadi|lupa\\s+(?:tdk|tidak|gk|ga|nggak)\\s+(?:d\\s*|di\\s*)?bawakan(?:\\s*\\.?\\s*jadi\\s*(?:tdk|tidak|gk|ga|nggak)\\s*(?:terkirim|kirim))?|(?:jadi\\s+)?(?:tdk|tidak|gk|ga|nggak)\\s+(?:d\\s*|di\\s*)?(?:terkirim|kebawa|bawa)|belum\\s+sempat\\s+(?:d\\s*|di\\s*)?(?:kirim|terkirim|bawa|bawakan)|ketinggalan)';
      const fieldCancelPhraseRegex = new RegExp(fieldCancelRegexStr, 'gi');
      const hasFieldCancel = (s) => new RegExp(`(?:^|\\s|\\.)(?:${fieldCancelRegexStr})(?:\\s|$|[.,])`, 'i').test(String(s || ''));
      const hasSwapOrAddConflict = (s) => /\b(?:ganti|tukar|tambah|tambahkan|tambahan)\b/i.test(s) || /\b(?:jadi|menjadi)\s+(?!tdk\b|tidak\b|gk\b|ga\b|nggak\b|batal\b)/i.test(s);

      const buildDeleteAction = (rawTarget) => {
        const strippedReason = String(rawTarget || '').replace(/\s+\b(?:karena|krn|soalnya|sebab)\b[\s\S]*$/i, ' ');
        const rowNumMatch = strippedReason.match(/\b(?:nomor|no\.?|baris|urutan)\s*#?(\d+)\b/i);
        const targetIndex = rowNumMatch ? (parseInt(rowNumMatch[1], 10) - 1) : -1;
        const cleanQ = strippedReason
          .replace(/\b(?:nomor|no\.?|baris|urutan)\s*#?\d+\b/gi, ' ')
          .replace(fieldCancelPhraseRegex, ' ')
          .replace(/\b(?:lupa|tdk|tidak|gk|ga|nggak|jadi|terkirim|kebawa|bawakan|kirim|sempat|belum|blm|nya|d|di|saja|aja|dong|ya|tolong|mohon|revisi|ubah|item|barang|produk)\b/gi, ' ')
          .replace(/[.,]+/g, ' ')
          .replace(/\s+/g, ' ')
          .trim();

        // Opsi A: jika menyebut jumlah + satuan eksplisit (misal "ROLADE AYAM ROLL 4 BALL D BATALKAN"), kembalikan CANCEL_QTY
        if (targetIndex < 0 && cleanQ.length > 0) {
          const parsedCancel = this.parseSingleItemAndQty(cleanQ);
          if (parsedCancel && parsedCancel.hasExplicitQty && parsedCancel.qty > 0 && parsedCancel.product && parsedCancel.product.length >= 2) {
            return {
              action: 'CANCEL_QTY',
              targetQuery: parsedCancel.product,
              qty: parsedCancel.qty,
              unit: parsedCancel.unit || 'karton',
              targetIndex: -1
            };
          }
        }

        if (cleanQ.length > 0 || targetIndex >= 0) {
          return { action: 'DELETE', targetQuery: cleanQ || `nomor ${targetIndex + 1}`, targetIndex };
        }
        return null;
      };

      // Deteksi baris perintah hapus multi-item murni (misal: 'hapus item barang brs 13 dan brs 7')
      const delLineMatch = cleanLine.match(/^(?:tolong\s+|mohon\s+|revisi\s+)?(?:(?:di\s*|d\s*)?(?:hapus|buang|hilangkan|batalkan|batalin|cancel|coret))\s+(?:item\s+|barang\s+|produk\s+)?(.+)$/i);
      if (delLineMatch && !hasSwapOrAddConflict(delLineMatch[1])) {
        const raw = delLineMatch[1]
          .replace(/\b(?:saja|aja|dong|ya|tolong|mohon)\b/gi, '')
          .replace(/\b(?:item|barang|produk)\b/gi, '')
          .trim();
        const targets = raw.split(/\s*(?:,|;|\bdan\b|\bserta\b)\s*/i).map(t => t.trim()).filter(t => t.length > 0);
        for (const t of targets) {
          const act = buildDeleteAction(t);
          if (act) actions.push(act);
        }
        continue;
      }

      // Deteksi baris perintah hapus/batal/tidak terkirim suffix (misal: 'brs 13 dihapus saja', 'ROLADE AYAM ROLL 4 BALL D BATALKAN', 'rollade sapi roll nya tidak jadi karena belum sempat kirim')
      const suffixDelMatch = cleanLine.match(new RegExp(`^(.+?)\\s*\\.?\\s*(?:${fieldCancelRegexStr})(?:[\\s\\S]*)$`, 'i'));
      if (suffixDelMatch && !hasSwapOrAddConflict(suffixDelMatch[1])) {
        const raw = suffixDelMatch[1]
          .replace(/\b(?:revisi|ubah|tolong|mohon|item|barang|produk)\b/gi, '')
          .trim();
        const targets = raw.split(/\s*(?:,|;|\bdan\b|\bserta\b)\s*/i).map(t => t.trim()).filter(t => t.length > 0);
        for (const t of targets) {
          const act = buildDeleteAction(t);
          if (act) actions.push(act);
        }
        continue;
      }

      // Deteksi baris perintah tambah multi-item murni (misal: 'tambah brs 24 10 karton dan sosis cocktail 5 karton')
      const addLineMatch = cleanLine.match(/^(?:tolong\s+|mohon\s+|revisi\s+)?(?:tambah|tambahkan|tambahan)\s+(?:item\s+|barang\s+|produk\s+|orderan\s+|pesanan\s+)?(.+)$/i);
      if (addLineMatch && !/\b(?:jadi|menjadi|ganti|tukar|hapus|dihapus|buang|dibuang|cancel|coret)\b/i.test(addLineMatch[1])) {
        const raw = addLineMatch[1].replace(/\b(?:saja|aja|dong|ya|tolong|mohon)\b/gi, '').trim();
        const parts = raw.split(/\s*(?:;|\bdan\b|\bserta\b|,(?!\d))\s*/i).map(t => t.trim()).filter(t => t.length > 0);
        for (const p of parts) {
          const itemParsed = this.parseSingleItemAndQty(p);
          actions.push({
            action: 'ADD',
            productQuery: itemParsed.product,
            qty: itemParsed.qty,
            unit: itemParsed.unit
          });
        }
        continue;
      }

      // Pisahkan item berdasarkan koma (yang bukan koma desimal), titik koma, atau kata 'dan' / 'serta'
      const subParts = cleanLine.split(/\s*(?:;|\bdan\b|\bserta\b|,(?!\d))\s*/i);

      for (let part of subParts) {
        part = part.trim();
        while (trailingStopWordsRegex.test(part)) {
          part = part.replace(trailingStopWordsRegex, '').trim();
        }
        if (!part) continue;

        // A. SWAP (Ganti / Tukar)
        let swapMatch = null;
        const mSwap1 = part.match(/^(?:revisi\s+|tolong\s+)?(?:ganti|tukar)\s+(.+?)\s+(?:dengan|jadi|ke|menjadi)\s+(.+)$/i);
        const mSwap2 = part.match(/(.+?)\s+(?:di\s*ganti|ganti|di\s*tukar|tukar)\s+(?:dengan|jadi|ke|menjadi)?\s*(.+)$/i);
        const mSwap3 = part.match(/^(?:revisi\s+|tolong\s+)?(?:ganti\s+|tukar\s+)?(.+?)\s+(?:menjadi|jadi|ke|dengan)\s+(.+)$/i);

        if (mSwap1) {
          swapMatch = { oldT: mSwap1[1], newT: mSwap1[2] };
        } else if (mSwap2) {
          swapMatch = { oldT: mSwap2[1], newT: mSwap2[2] };
        } else if (mSwap3 && !hasFieldCancel(part)) {
          const checkNewT = mSwap3[2].trim();
          const isCancelNegation = /^(?:tdk|tidak|gk|ga|nggak|batal|d\s*batalkan|di\s*batalkan|kosong)\b/i.test(checkNewT);
          const nonQty = checkNewT
            .replace(/\d+(?:[.,]\d+)?/g, '')
            .replace(/\b(k|karton|ktn|krton|krt|dus|box|bal|ball|pcs|pack|pak|roll|rol|pc|batang)\b/gi, '')
            .replace(/\b(saja|aja|aj|sj|ya|yaa|yah|dong|dunk|dng|deh|nih|lah|lh|mas|masnya|pak|pakbos|kak|kakak|min|mimin|admin|bos|boss|bosque|om|gan|tolong|mohon)\b/gi, '')
            .trim();
          if (!isCancelNegation && (nonQty.length > 0 || currentBlockMode === 'SWAP')) {
            swapMatch = { oldT: mSwap3[1], newT: mSwap3[2] };
          }
        }

        if (swapMatch) {
          let oldT = swapMatch.oldT.replace(/^(?:ganti|tukar|revisi|ubah|tolong|mohon|item|barang|produk)\s+/gi, '').trim();
          let newT = swapMatch.newT.trim();
          while (trailingStopWordsRegex.test(newT)) {
            newT = newT.replace(trailingStopWordsRegex, '').trim();
          }
          let qty = null;
          let unit = 'karton';
          const qm = newT.match(/(\d+(?:[.,]\d+)?)\s*(k|karton|ktn|krton|krt|dus|box|bal|ball|pcs|pack|pak|roll|rol|pc|batang)\b/i);
          if (qm) {
            qty = parseFloat(qm[1].replace(',', '.'));
            const rawU = qm[2].toLowerCase();
            unit = ['k', 'ktn', 'krton', 'krt', 'karton', 'dus', 'box'].includes(rawU) ? 'karton' : rawU;
          } else {
            const qm2 = newT.match(/(.*?)\s+(\d+)$/);
            if (qm2) qty = parseFloat(qm2[2]);
          }
          let newProd = newT
            .replace(/(\d+(?:[.,]\d+)?)\s*(k|karton|ktn|krton|krt|dus|box|bal|ball|pcs|pack|pak|roll|rol|pc|batang)\b/gi, '')
            .replace(/\s+\d+$/, '')
            .trim();
          explicitActionCount++;
          actions.push({ action: 'SWAP', oldQuery: oldT, newQuery: newProd, qty, unit });
          continue;
        }

        // B. DELETE / CANCEL_QTY (Hapus / Kurangi karena batal)
        const isDel = hasFieldCancel(part) || currentBlockMode === 'DELETE';
        if (isDel && !hasSwapOrAddConflict(part)) {
          const act = buildDeleteAction(part);
          if (act) actions.push(act);
          continue;
        }

        // C. ADD (Tambah / Tambahkan)
        const isExplicitAdd = /^(?:tolong\s+|mohon\s+|revisi\s+)?(?:tambahkan|tambahan|tambah|order\s+lagi|pesan\s+lagi|\+)\s+/i.test(part) ||
          /\b(?:di\s*tambah(?:kan)?|tambah(?:kan)?)\b/i.test(part);

        if (isExplicitAdd || currentBlockMode === 'ADD') {
          const cleanAdd = part.replace(/^(?:tolong\s+|mohon\s+|revisi\s+)?(?:tambahkan|tambahan|tambah|order\s+lagi|pesan\s+lagi|\+)\s*/i, '')
            .replace(/\b(?:item|barang|produk|orderan|pesanan)\b/gi, '')
            .trim();
          const itemParsed = this.parseSingleItemAndQty(cleanAdd);
          actions.push({
            action: 'ADD',
            productQuery: itemParsed.product,
            qty: itemParsed.qty,
            unit: itemParsed.unit
          });
          continue;
        }

        // D. QTY dengan kata 'jadi / menjadi'
        const mQty1 = part.match(/(?:revisi\s+|ubah\s+)?(.+?)\s+(?:jadi|menjadi)\s+(\d+(?:[.,]\d+)?)\s*(?:k|karton|ktn|krton|krt|dus|box|bal|ball|pcs|pack|pak|roll|rol|pc|batang)?(?:\s+(?:saja|aja|ya|dong|deh|nih|lah|mas|pak|kak|min|admin|bos))?$/i);
        if (mQty1) {
          const rowNumMatch = mQty1[1].match(/\b(?:nomor|no\.?|baris|urutan)\s*#?(\d+)\b/i);
          const targetIndex = rowNumMatch ? (parseInt(rowNumMatch[1], 10) - 1) : -1;
          const prod = mQty1[1]
            .replace(/\b(?:nomor|no\.?|baris|urutan)\s*#?\d+\b/gi, ' ')
            .replace(/\b(revisi|ubah|tolong|mohon|item|barang|produk|po|faktur|invoice)\b/gi, '')
            .replace(/\s+/g, ' ')
            .trim();
          const unitM = part.match(/(k|karton|ktn|krton|krt|dus|box|bal|ball|pcs|pack|pak|roll|rol|pc|batang)(?:\s+(?:saja|aja|ya|dong|deh|nih|lah|mas|pak|kak|min|admin|bos))?$/i);
          const rawU = unitM ? unitM[1].toLowerCase() : 'karton';
          const mappedU = ['k', 'ktn', 'krton', 'krt', 'karton', 'dus', 'box'].includes(rawU) ? 'karton' : rawU;
          explicitActionCount++;
          actions.push({
            action: 'QTY',
            targetQuery: prod,
            targetIndex,
            qty: parseFloat(mQty1[2].replace(',', '.')),
            unit: mappedU
          });
          continue;
        }

        // E. Pola nama barang diikuti jumlah (misal 'brs merah 15 karton' atau 'Fiva bratwust sapi ori 500 gr...1 k')
        const itemCandidate = this.parseSingleItemAndQty(part);
        if (itemCandidate && itemCandidate.product && itemCandidate.hasExplicitQty && itemCandidate.qty > 0) {
          const cleanProd = itemCandidate.product
            .replace(/\b(po|sj|sja|saja|aja|cuman|cuma|hanya|item|barang|produk|order|orderan|pesanan|faktur|invoice|nota|dong|ya|yah|nih|deh|lah|kok|kan|min|admin|pak|bu|kak|mas|bos|tolong|mohon|revisi|ubah|ganti)\b/gi, ' ')
            .replace(/\s+/g, ' ')
            .trim();
          if (cleanProd.length < 2 || !/[a-z]{2,}/i.test(cleanProd)) {
            continue;
          }
          listItemCount++;
          const matchedIdx = this.matchItemFromList(cleanProd, currentInvoiceItems);
          if (matchedIdx !== -1) {
            actions.push({
              action: 'QTY',
              targetIndex: matchedIdx,
              targetQuery: cleanProd,
              qty: itemCandidate.qty,
              unit: itemCandidate.unit
            });
          } else {
            const catalogProducts = this.autoPoProcessor?.cachedProducts || [];
            const catalogMatch = catalogProducts.length > 0 ? this.matchProductFromQuery(cleanProd, catalogProducts) : null;
            if (catalogMatch) {
              actions.push({
                action: 'ADD',
                productQuery: cleanProd,
                qty: itemCandidate.qty,
                unit: itemCandidate.unit,
                replaceIfExists: true
              });
            }
          }
          continue;
        }
      }
    }

    // Track explicit ADD/DELETE/SWAP actions before marking Full List Revision
    const hasExplicitModifierBlock = actions.some(a =>
      a.action === 'DELETE' || a.action === 'SWAP' || (a.action === 'ADD' && !a.replaceIfExists)
    );
    if (
      !hasExplicitModifierBlock &&
      explicitActionCount === 0 &&
      listItemCount >= 2 &&
      (hasFullOrderHeaderCue || (currentInvoiceItems.length > 0 && listItemCount >= Math.max(3, currentInvoiceItems.length)))
    ) {
      actions._isFullListRevision = true;
    }

    return actions;
  }

  /**
   * Menjawab Pertanyaan / Instruksi Umum Edukatif (Anti Bot Diam / Bisu)
   */
  handleSmartFallback(text, senderName = 'Kak') {
    let resText = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    resText += `Halo ${senderName}! 👋\n\n`;
    resText += `Saya memahami pesan Anda, namun saat ini perintah tersebut belum terhubung ke sistem otomatis saya.\n\n`;
    resText += `*5 LAYANAN UTAMA YANG DAPAT SAYA PROSES OTOMATIS:*\n`;
    resText += `📝 *1. Buat Pesanan Baru (PO)*\n`;
    resText += `   ↳ Kirimkan rincian order toko di sini untuk langsung dibuatkan draft faktur.\n\n`;
    resText += `🔄 *2. Revisi PO (Khusus Status PENDING)*\n`;
    resText += `   ↳ Quote/balas pesanan dengan: \`revisi PO [nama barang] jadi [jumlah] karton\` atau tukar barang: \`revisi [nama lama] di ganti [nama baru] [jumlah] karton\`.\n\n`;
    resText += `💳 *3. Cek Kartu Piutang & Dokumen PDF Piutang*\n`;
    resText += `   ↳ Ketik: \`piutang [nama toko]\` atau \`kirimkan file pdf piutang [nama toko]\`.\n\n`;
    resText += `📦 *4. Cek Stok Fisik Gudang*\n`;
    resText += `   ↳ Ketik: \`stok [nama barang]\` (contoh: *stok bratwurst*) atau \`stok keseluruhan\`.\n\n`;
    resText += `📄 *5. Cek Rincian Faktur / Invoice (Unduh Dokumen PDF)*\n`;
    resText += `   ↳ Ketik: \`faktur [nomor]\` atau \`kirimkan file pdf PO nomor [nomor]\`.\n\n`;
    resText += `────────────────────────────\n`;
    resText += `Untuk hal-hal di luar 5 layanan otomatis di atas atau pesan personal untuk Admin, beliau akan membalas segera setelah aktif kembali ya! 😊`;

    return resText;
  }

  /**
   * Mengambil dokumen receivables berdasarkan daftar invoice untuk menyamakan sumber kebenaran dengan Kartu Piutang Web/App.
   */
  async _fetchReceivablesByInvoiceMap(db, transactions = []) {
    const map = {};
    if (!db || !Array.isArray(transactions) || transactions.length === 0) return map;

    const invKeys = Array.from(new Set(
      transactions
        .filter(t => {
          const st = String(t.status || '').toUpperCase();
          return st !== 'DIPINDAH' && !Boolean(t.movedToInvoice);
        })
        .map(t => String(t.invoiceNo || t.id || '').replace(/#/g, '').trim())
        .filter(Boolean)
    ));
    if (invKeys.length === 0) return map;

    try {
      // Chunk 5 invoice -> 10 kandidat ('721' & '#721') agar aman di batas Firestore 'in' (10)
      for (let i = 0; i < invKeys.length; i += 5) {
        const batch = invKeys.slice(i, i + 5);
        const candidates = [];
        for (const k of batch) {
          candidates.push(k);
          candidates.push(`#${k}`);
        }
        let docs = [];
        if (this.firebaseAdapter?.mode === 'admin') {
          const snap = await db.collection('receivables').where('noInvoice', 'in', candidates).get();
          docs = snap.docs.map(d => ({ id: d.id, ...d.data() }));
        } else if (this.firebaseAdapter?.clientSdk) {
          const { collection, query, where, getDocs } = this.firebaseAdapter.clientSdk;
          const snap = await getDocs(query(collection(db, 'receivables'), where('noInvoice', 'in', candidates)));
          docs = snap.docs.map(d => ({ id: d.id, ...d.data() }));
        }
        for (const doc of docs) {
          const cleanNo = String(doc.noInvoice || '').replace(/#/g, '').trim();
          if (cleanNo) map[cleanNo] = doc;
        }
      }
    } catch (e) {
      console.warn('[FETCH RECEIVABLES MAP WARN]', e.message);
    }
    return map;
  }

  /**
   * Menghitung nominal bersih, terbayar, & sisa tagihan per faktur dengan memprioritaskan koleksi receivables
   * serta mengabaikan transferBankDetails basi ketika faktur berstatus UNPAID.
   */
  _resolveInvoicePaymentSummary(tr, receivablesMap = {}) {
    const cleanInv = String(tr.invoiceNo || tr.id || '').replace(/#/g, '').trim();
    const rec = receivablesMap[cleanInv] || null;
    if (tr.isLocked === true || rec?.isLocked === true) {
      return { isLocked: true, isPaid: true, netTotal: 0, paid: 0, remaining: 0, rec };
    }

    const netFromTx = Math.max(0, (Number(tr.grandTotal) || 0) - (Number(tr.returnAmount) || 0));
    const netFromRec = rec ? Math.max(0, (Number(rec.nominal) || 0) - (Number(rec.returnAmount) || 0)) : 0;
    const netTotal = netFromTx > 0 ? netFromTx : netFromRec;

    if (rec) {
      const recPaymentsSum = Array.isArray(rec.payments)
        ? rec.payments.reduce((acc, p) => acc + (Number(p?.amount) || 0), 0)
        : 0;
      const recPaid = Number(rec.paidAmount) > 0 ? Number(rec.paidAmount) : recPaymentsSum;
      if (rec.isLunas === true) {
        const paidFull = recPaid > 0 ? recPaid : netTotal;
        return { isLocked: false, isPaid: true, netTotal, paid: paidFull, remaining: 0, rec };
      }
      const paid = Math.max(0, recPaid);
      const remaining = Math.max(0, netTotal - paid);
      const isPaid = remaining <= 1 && paid > 0;
      return { isLocked: false, isPaid, netTotal, paid, remaining, rec };
    }

    const statusTransfer = String(tr.statusTransfer || 'UNPAID').toUpperCase();
    if (statusTransfer === 'PAID') {
      return { isLocked: false, isPaid: true, netTotal, paid: netTotal, remaining: 0, rec: null };
    }

    // Jika tidak ada record di receivables & statusTransfer UNPAID (bukan PARTIAL),
    // jangan pakai sisa transferBankDetails.totalPaid yang mungkin belum terhapus setelah batal lunas.
    const paid = statusTransfer === 'PARTIAL'
      ? Number(tr.transferBankDetails?.totalPaid || tr.transferBankDetails?.amount || tr.paidAmount || 0)
      : Number(tr.paidAmount || 0);
    const remaining = Math.max(0, netTotal - paid);
    const isPaid = remaining <= 1 && paid > 0;
    return { isLocked: false, isPaid, netTotal, paid, remaining, rec: null };
  }

  _findLastValidPaymentInfo(allCustomerTransactions = [], receivablesMap = {}) {
    for (const inv of allCustomerTransactions) {
      const cleanInv = String(inv.invoiceNo || inv.id || '').replace(/#/g, '').trim();
      const rec = receivablesMap[cleanInv] || null;
      if (inv.isLocked === true || rec?.isLocked === true) continue;

      if (rec) {
        const recPayments = Array.isArray(rec.payments) ? rec.payments : [];
        const recPaid = Number(rec.paidAmount) > 0
          ? Number(rec.paidAmount)
          : recPayments.reduce((acc, p) => acc + (Number(p?.amount) || 0), 0);
        if (rec.isLunas === false && recPaid <= 0 && recPayments.length === 0) {
          continue; // Pembayaran sudah dibatalkan
        }
        const latestPayment = recPayments.length > 0 ? recPayments[recPayments.length - 1] : null;
        const amt = Number(latestPayment?.amount || inv.transferBankDetails?.amount || recPaid || 0);
        if (amt > 0) {
          return {
            amount: amt,
            dates: [
              latestPayment?.date,
              inv.transferBankDetails?.transferDate,
              inv.transferBankDetails?.settledAt,
              inv.transferDate,
              inv.date,
            ],
            bank: inv.transferBankDetails?.bank || latestPayment?.paymentMethod || '',
          };
        }
        continue;
      }

      const statusTransfer = String(inv.statusTransfer || 'UNPAID').toUpperCase();
      if (statusTransfer === 'UNPAID') continue;
      const lastAmt = Number(inv.transferBankDetails?.amount || inv.transferBankDetails?.totalPaid || inv.paidAmount || 0);
      if (lastAmt > 0) {
        return {
          amount: lastAmt,
          dates: [
            inv.transferBankDetails?.transferDate,
            inv.transferBankDetails?.settledAt,
            inv.transferDate,
            inv.transferBankDetails?.rawDate,
            inv.date,
          ],
          bank: inv.transferBankDetails?.bank || ''
        };
      }
    }
    return null;
  }

  /**
   * Menyusun Pesan Konfirmasi Bukti Transfer + Info Sisa Piutang Customer
   */
  async buildPaymentConfirmationMessage({ invoiceNo, invoiceNos = null, amount = 0, bank = 'TRANSFER', isPartial = false, remaining = 0, senderName = 'Kak' } = {}) {
    const cleanInvList = Array.isArray(invoiceNos) && invoiceNos.length > 0
      ? invoiceNos.map(n => String(n || '').replace(/\D/g, '').trim()).filter(Boolean)
      : (String(invoiceNo || '').split(/[,\s]+/).map(n => n.replace(/\D/g, '').trim()).filter(Boolean));
    const invClean = cleanInvList[0] || '';
    if (!invClean) return null;

    const db = this.firebaseAdapter?.db || this.firebaseAdapter?.clientDb;
    if (!db) return null;

    let invData = null;
    try {
      if (this.firebaseAdapter.mode === 'admin') {
        const snap = await db.collection('transactions').doc(invClean).get();
        if (snap.exists) {
          invData = snap.data();
        } else {
          const qSnap = await db.collection('transactions').where('invoiceNo', '==', invClean).limit(1).get();
          if (!qSnap.empty) invData = qSnap.docs[0].data();
        }
      } else if (this.firebaseAdapter.clientSdk) {
        const { doc, getDoc, collection, query, where, getDocs, limit } = this.firebaseAdapter.clientSdk;
        const snap = await getDoc(doc(db, 'transactions', invClean));
        if (snap.exists()) {
          invData = snap.data();
        } else {
          const qSnap = await getDocs(query(collection(db, 'transactions'), where('invoiceNo', '==', invClean), limit(1)));
          if (!qSnap.empty) invData = qSnap.docs[0].data();
        }
      }
    } catch (e) {
      console.warn('[PAYMENT CONFIRM INV FETCH WARN]', e.message);
    }

    if (!invData) return null;

    const custName = (invData.customerName || 'PELANGGAN').toString().trim();
    const aliasName = (invData.aliasName || '').toString().trim();
    const custDisplay = aliasName ? `${aliasName} (${custName})` : custName;

    // Query seluruh transaksi customer ini untuk menghitung sisa piutang keseluruhan
    let allCustomerTransactions = [];
    try {
      const queryCol = async (field, val) => {
        if (!val) return [];
        if (this.firebaseAdapter.mode === 'admin') {
          const snap = await db.collection('transactions').where(field, '==', val).get();
          return snap.docs.map(d => ({ id: d.id, ...d.data() }));
        } else if (this.firebaseAdapter.clientSdk) {
          const { collection, query, where, getDocs } = this.firebaseAdapter.clientSdk;
          const snap = await getDocs(query(collection(db, 'transactions'), where(field, '==', val)));
          return snap.docs.map(d => ({ id: d.id, ...d.data() }));
        }
        return [];
      };

      if (invData.customerId) {
        allCustomerTransactions = await queryCol('customerId', invData.customerId);
      }
      if (allCustomerTransactions.length === 0 && custName) {
        allCustomerTransactions = await queryCol('customerName', custName);
      }
    } catch (e) {
      console.warn('[PAYMENT CONFIRM RECEIVABLES WARN]', e.message);
    }

    const receivablesMap = await this._fetchReceivablesByInvoiceMap(db, allCustomerTransactions);
    const unpaidList = [];
    let totalRemainingAll = 0;

    for (const tr of allCustomerTransactions) {
      if (tr.isLocked === true) continue;
      const trStatus = String(tr.status || '').toUpperCase();
      const trNote = String(tr.note || '').toUpperCase();
      const grandTotal = Number(tr.grandTotal) || 0;
      const isMoved = trStatus === 'DIPINDAH' ||
        trNote.startsWith('DIPINDAH') ||
        Boolean(tr.movedToInvoice) ||
        (Array.isArray(tr.movedItems) && tr.movedItems.length > 0) ||
        grandTotal <= 0;
      if (isMoved) continue;

      const trInvNo = String(tr.invoiceNo || tr.id || '').replace(/\D/g, '');
      const paySummary = this._resolveInvoicePaymentSummary(tr, receivablesMap);
      if (paySummary.isLocked || paySummary.isPaid) continue;

      const rem = paySummary.remaining;
      if (rem <= 1) continue;

      totalRemainingAll += rem;
      unpaidList.push({
        invoiceNo: trInvNo || tr.invoiceNo || tr.id,
        date: tr.date,
        remaining: rem
      });
    }

    unpaidList.sort((a, b) => {
      const na = parseInt(a.invoiceNo, 10);
      const nb = parseInt(b.invoiceNo, 10);
      if (!isNaN(na) && !isNaN(nb) && na !== nb) return na - nb;
      return String(a.invoiceNo).localeCompare(String(b.invoiceNo));
    });

    const fmtRp = (v) => `Rp ${Math.round(Number(v) || 0).toLocaleString('id-ID')}`;
    const fmtDate = (dRaw) => {
      try {
        const d = dRaw ? (dRaw.toDate ? dRaw.toDate() : new Date(dRaw)) : null;
        if (!d || isNaN(d.getTime())) return '-';
        return `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
      } catch (_) {
        return '-';
      }
    };

    const isMultiInvoice = cleanInvList.length > 1;
    const invLabel = cleanInvList.map(n => `#${n}`).join(', ');
    const statusStr = isPartial
      ? `⏳ CICILAN (Sisa Faktur #${cleanInvList[cleanInvList.length - 1]}: ${fmtRp(remaining)})`
      : (isMultiInvoice ? `✅ ${cleanInvList.length} FAKTUR LUNAS PENUH` : `✅ LUNAS PENUH`);

    let text = `🤖 *[KONFIRMASI BUKTI TRANSFER: L-W.A.V.I.S]*\n`;
    text += `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n`;
    text += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;
    text += `Halo ${senderName}! Bukti transfer telah diverifikasi & diterapkan:\n\n`;
    text += `🏦 *Bank:* ${bank || 'TRANSFER'}\n`;
    text += `💰 *Nominal:* ${fmtRp(amount)}\n`;
    text += `📄 *Faktur:* ${invLabel} — ${custDisplay}\n`;
    text += `📌 *Status Faktur:* ${statusStr}\n\n`;
    text += `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n`;

    if (unpaidList.length === 0 || totalRemainingAll <= 1) {
      text += `💳 *INFO SISA PIUTANG: ${custDisplay}*\n`;
      text += `✅ Semua tagihan toko ini saat ini sudah *LUNAS BERSIH (Rp 0)*! 🎉`;
    } else {
      text += `💳 *INFO SISA PIUTANG: ${custDisplay}*\n`;
      text += `• Total Sisa Tagihan: *${fmtRp(totalRemainingAll)}* (${unpaidList.length} Faktur belum lunas)\n\n`;
      text += `*Rincian Faktur Belum Lunas:*\n`;
      unpaidList.forEach((u, idx) => {
        text += `${idx + 1}. #${u.invoiceNo} (${fmtDate(u.date)}) — Sisa ${fmtRp(u.remaining)}\n`;
      });
    }

    return text.trim();
  }

  /**
   * Membuat dan Mengirimkan File PDF Faktur Penjualan Resmi
   * Mendukung nomor faktur spesifik, nama toko + nominal (14jt an), maupun faktur terakhir toko.
   */
  async handleSendPdfInvoice(text, senderName = 'Kak', payload = null) {
    try {
      const resolved = await this.resolveInvoiceData(text, senderName, payload);
      if (resolved.notFoundMessage) {
        return { reply: resolved.notFoundMessage };
      }

      const { invData, invNo, nominalRange, matchedCustomer, isLatestForCustomer } = resolved;

      if (!invData.invoiceNo) invData.invoiceNo = invNo;
      if (invData.note && invData.note.toLowerCase().includes('revisi wa l-w.a.v.i.s')) {
        invData.note = '';
      }

      const pdfBuffer = WavisPdfGenerator.generateInvoicePdf(invData);
      const custDisplay = invData.aliasName ? `${invData.aliasName} (${invData.customerName})` : (invData.customerName || 'Pelanggan');

      let contextSubtitle = '';
      if (nominalRange) {
        contextSubtitle = `_(Faktur cocok kisaran ${nominalRange.cleanLabel || nominalRange.rawText})_\n`;
      } else if (isLatestForCustomer && matchedCustomer) {
        contextSubtitle = `_(Faktur paling terakhir ${matchedCustomer.aliasName || matchedCustomer.customerName})_\n`;
      }

      const caption = `📄 *[DOKUMEN RESMI FAKTUR PENJUALAN]*\n` +
        contextSubtitle +
        `No. Invoice: #${invNo}\n` +
        `Pelanggan: ${custDisplay}\n` +
        `Grand Total: Rp ${Math.round(invData.grandTotal || 0).toLocaleString('id-ID')}\n` +
        `Dibuat otomatis oleh L-W.A.V.I.S ✨`;

      return {
        reply: caption,
        document: {
          buffer: pdfBuffer,
          mimetype: 'application/pdf',
          fileName: WavisPdfGenerator.generateInvoiceFilename(invData),
          caption: caption
        }
      };
    } catch (err) {
      console.error('[L-W.A.V.I.S SEND PDF INVOICE ERROR]', err.message);
      return {
        reply: `⚠️ Maaf ${senderName}, terjadi kendala saat membuat file dokumen PDF faktur: ${err.message}`
      };
    }
  }

  /**
   * Membuat dan Mengirimkan File PDF Kartu Piutang Resmi
   */
  async handleSendPdfReceivables(text, senderName = 'Kak') {
    try {
      const summary = await this._collectReceivablesSummary(text);
      const matchedCustomer = summary.matchedCustomer;

      if (!matchedCustomer) {
        return {
          reply: `🤖 *[L-W.A.V.I.S]*\n` +
            `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
            `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
            `Halo ${senderName}! Untuk mengirimkan file dokumen PDF kartu piutang, mohon sebutkan nama toko / pelanggannya ya. 😊\n\n` +
            `💡 *Contoh:* ketik \`kirimkan file pdf piutang AFM\` atau \`pdf piutang SJJ\`.`
        };
      }

      const { custName, alias, allCustomerTransactions, unpaidInvoices, totalRemaining: totalDebt, lastPaymentInfo } = summary;

      const formatCleanDate = (dates) => {
        for (const raw of (dates || [])) {
          if (!raw) continue;
          if (typeof raw === 'string') {
            const trimmed = raw.trim();
            if (/^\d{2}\/\d{2}\/\d{4}/.test(trimmed)) return trimmed;
            const d = new Date(trimmed);
            if (!isNaN(d.getTime())) {
              return `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
            }
          } else if (raw?._seconds) {
            const d = new Date(raw._seconds * 1000);
            if (!isNaN(d.getTime())) {
              return `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
            }
          } else if (typeof raw?.toDate === 'function') {
            const d = raw.toDate();
            if (d && !isNaN(d.getTime())) {
              return `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
            }
          }
        }
        return '-';
      };

      const lastPayment = lastPaymentInfo
        ? {
            amount: lastPaymentInfo.amount,
            date: formatCleanDate(lastPaymentInfo.dates),
            bank: lastPaymentInfo.bank || '',
          }
        : null;

      const pdfData = {
        customer: matchedCustomer,
        unpaidInvoices,
        allTransactions: allCustomerTransactions,
        totalDebt,
        lastPayment
      };

      const pdfBuffer = WavisPdfGenerator.generateReceivablesPdf(pdfData);
      const safeAlias = (matchedCustomer.aliasName || matchedCustomer.customerName || 'Customer').replace(/[^a-zA-Z0-9]/g, '_');

      const caption = `📊 *[DOKUMEN RESMI KARTU PIUTANG]*\n` +
        `Pelanggan: ${custName}${alias}\n` +
        `Total Sisa Piutang: Rp ${Math.round(totalDebt).toLocaleString('id-ID')}\n` +
        `Faktur Belum Lunas: ${unpaidInvoices.length} Invoice\n` +
        `Dibuat otomatis oleh L-W.A.V.I.S ✨`;

      return {
        reply: caption,
        document: {
          buffer: pdfBuffer,
          mimetype: 'application/pdf',
          fileName: `Kartu_Piutang_${safeAlias}.pdf`,
          caption: caption
        }
      };
    } catch (err) {
      console.error('[L-W.A.V.I.S SEND PDF RECEIVABLES ERROR]', err.message);
      return {
        reply: `⚠️ Maaf ${senderName}, gagal membuat file PDF kartu piutang: ${err.message}`
      };
    }
  }

  /**
   * Membuat dan Mengirimkan File PDF Data Master Stok Barang Resmi (Persis Gambar 1)
   */
  async handleSendPdfStock(text, senderName = 'Kak') {
    await this.autoPoProcessor.refreshCacheIfNeeded(true);
    const products = this.autoPoProcessor.cachedProducts || [];

    if (!products || products.length === 0) {
      return {
        reply: `🤖 *[L-W.A.V.I.S]*\n` +
          `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
          `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
          `Halo ${senderName}! Saat ini data master produk belum termuat dari sistem. Mohon coba beberapa saat lagi ya. 🙏`
      };
    }

    try {
      const pdfBuffer = WavisPdfGenerator.generateStockPdf(products);

      let dateFileStr = '20261119';
      try {
        const d = new Date();
        const yyyy = d.getFullYear();
        const mm = String(d.getMonth() + 1).padStart(2, '0');
        const dd = String(d.getDate()).padStart(2, '0');
        dateFileStr = `${yyyy}${mm}${dd}`;
      } catch (_) {}

      const fileName = `Master_Barang_${dateFileStr}.pdf`;
      const caption = `📦 *[DATA MASTER BARANG CABANG JAWA TENGAH]*\n` +
        `PT PUTRA FIVA SEJAHTERA\n` +
        `Total Master Barang: ${products.length} Produk\n` +
        `Dokumen resmi format A4 siap cetak & tinjau stok.\n` +
        `Dibuat otomatis oleh L-W.A.V.I.S (Lucifax-Whatsapp Assistant Vision Interactive System) ✨`;

      return {
        reply: caption,
        document: {
          buffer: pdfBuffer,
          mimetype: 'application/pdf',
          fileName: fileName,
          caption: caption
        }
      };
    } catch (err) {
      console.error('[L-W.A.V.I.S SEND PDF STOCK ERROR]', err.message);
      return {
        reply: `⚠️ Maaf ${senderName}, terjadi kendala saat membuat file dokumen PDF stok master barang: ${err.message}`
      };
    }
  }

  /**
   * Kirim File Dokumen (PDF/Excel/PNG) WhatsApp via Baileys Socket
   */
  async sendDocumentReply(remoteJid, documentObj, caption = '', quotedMsg = null, senderPhone = null) {
    if (!documentObj || !documentObj.buffer) return false;
    return this._sendMediaReply(
      remoteJid,
      {
        mediaType: 'document',
        buffer: documentObj.buffer,
        mimetype: documentObj.mimetype || 'application/pdf',
        fileName: documentObj.fileName || 'dokumen.pdf',
        caption: caption || documentObj.caption || ''
      },
      quotedMsg,
      senderPhone
    );
  }

  /**
   * Kirim Foto Gambar (PNG/JPG) Langsung di Chat WhatsApp via Baileys Socket
   */
  async sendImageReply(remoteJid, imageObj, caption = '', quotedMsg = null, senderPhone = null) {
    if (!imageObj || !imageObj.buffer) return false;
    return this._sendMediaReply(
      remoteJid,
      {
        mediaType: 'image',
        buffer: imageObj.buffer,
        mimetype: imageObj.mimetype || 'image/png',
        fileName: imageObj.fileName || 'gambar.png',
        caption: caption || imageObj.caption || ''
      },
      quotedMsg,
      senderPhone
    );
  }

  async _sendMediaReply(remoteJid, { mediaType, buffer, mimetype, fileName, caption }, quotedMsg = null, senderPhone = null) {
    if (!remoteJid || !buffer) return false;
    const sock = this.sockGetter ? this.sockGetter() : null;
    if (!sock) {
      console.warn(`[L-W.A.V.I.S] ⚠️ Socket WhatsApp tidak terhubung. Kirim ${mediaType} dibatalkan.`);
      return false;
    }

    // STRICT: JANGAN PERNAH mengirim balasan interaktif bot ke grup WhatsApp (@g.us)!
    if (remoteJid.endsWith('@g.us')) {
      console.log(`[L-W.A.V.I.S SKIP] 🛑 Membatalkan pengiriman ${mediaType} ke grup WhatsApp (${remoteJid}).`);
      return false;
    }

    const targetJid = remoteJid;

    try {
      try {
        await sock.sendPresenceUpdate('composing', targetJid);
        await new Promise(r => setTimeout(r, 1200));
        await sock.sendPresenceUpdate('paused', targetJid);
      } catch (_) {}

      const options = {};
      if (quotedMsg && typeof quotedMsg === 'object' && quotedMsg.key) {
        options.quoted = quotedMsg;
      }

      const payload = mediaType === 'image'
        ? { image: buffer, mimetype: mimetype || 'image/png', caption: caption || '' }
        : { document: buffer, mimetype: mimetype || 'application/pdf', fileName: fileName || 'dokumen.pdf', caption: caption || '' };

      const sentMsg = await sock.sendMessage(targetJid, payload, options);
      console.log(`[L-W.A.V.I.S SUCCESS] ${mediaType === 'image' ? '🖼️ Foto' : '📄 File dokumen'} "${fileName}" berhasil dikirim ke ${targetJid}!`);

      if (sentMsg && sentMsg.key && sentMsg.message && typeof this.rawMessageStore === 'function') {
        const msgId = sentMsg.key.id;
        this.rawMessageStore(targetJid, msgId, sentMsg.message);
        if (remoteJid && remoteJid !== targetJid) {
          this.rawMessageStore(remoteJid, msgId, sentMsg.message);
        }
        if (senderPhone) {
          let cleanP = String(senderPhone).replace(/\D/g, '');
          if (cleanP.startsWith('08')) cleanP = '628' + cleanP.slice(2);
          if (cleanP) {
            this.rawMessageStore(`${cleanP}@s.whatsapp.net`, msgId, sentMsg.message);
          }
        }
      }

      return true;
    } catch (err) {
      console.error(`[L-W.A.V.I.S SEND ${mediaType.toUpperCase()} ERROR]`, err.message);
      return false;
    }
  }

  /**
   * Kirim Pesan Balasan WhatsApp via Baileys Socket
   */
  async sendReply(remoteJid, text, quotedMsg = null, senderPhone = null) {
    if (!remoteJid || !text) return false;
    const sock = this.sockGetter ? this.sockGetter() : null;
    if (!sock) {
      console.warn('[L-W.A.V.I.S] ⚠️ Socket WhatsApp tidak terhubung. Balasan dibatalkan.');
      return false;
    }

    // STRICT: JANGAN PERNAH mengirim balasan interaktif bot ke grup WhatsApp (@g.us)!
    if (remoteJid.endsWith('@g.us')) {
      console.log(`[L-W.A.V.I.S SKIP] 🛑 Membatalkan pengiriman balasan interaktif ke grup WhatsApp (${remoteJid}).`);
      return false;
    }

    // Target JID: Balas langsung ke remoteJid tempat pesan masuk
    // (Bila pesan masuk dari @lid, balas langsung ke @lid agar tetap di thread yang sama pada WA pengirim & penerima)
    const targetJid = remoteJid;

    try {
      // 1. Simulasi status mengetik ("composing presence")
      try {
        await sock.sendPresenceUpdate('composing', targetJid);
        await new Promise(r => setTimeout(r, 1200)); // jeda 1.2 detik agar natural
        await sock.sendPresenceUpdate('paused', targetJid);
      } catch (_) {}

      // 2. Kirim pesan balasan
      const options = {};
      if (quotedMsg && typeof quotedMsg === 'object' && quotedMsg.key) {
        options.quoted = quotedMsg;
      }

      const sentMsg = await sock.sendMessage(targetJid, { text }, options);
      console.log(`[L-W.A.V.I.S SUCCESS] 🤖 Pesan interaktif berhasil dikirim ke ${targetJid}!`);

      // Simpan pesan keluar ke dalam cache getMessage untuk antisipasi retry E2EE ("Menunggu pesan ini...")
      if (sentMsg && sentMsg.key && sentMsg.message && typeof this.rawMessageStore === 'function') {
        const msgId = sentMsg.key.id;
        this.rawMessageStore(targetJid, msgId, sentMsg.message);
        if (remoteJid && remoteJid !== targetJid) {
          this.rawMessageStore(remoteJid, msgId, sentMsg.message);
        }
        if (sentMsg.key.remoteJid && sentMsg.key.remoteJid !== targetJid) {
          this.rawMessageStore(sentMsg.key.remoteJid, msgId, sentMsg.message);
        }
        if (senderPhone) {
          let cleanP = String(senderPhone).replace(/\D/g, '');
          if (cleanP.startsWith('08')) cleanP = '628' + cleanP.slice(2);
          if (cleanP) {
            this.rawMessageStore(`${cleanP}@s.whatsapp.net`, msgId, sentMsg.message);
          }
        }
      }

      return true;
    } catch (err) {
      console.error('[L-W.A.V.I.S SEND ERROR]', err.message);
      return false;
    }
  }
}

module.exports = WavisInteractiveEngine;
