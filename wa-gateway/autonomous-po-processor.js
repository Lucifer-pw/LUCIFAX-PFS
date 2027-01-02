/**
 * Autonomous PO Processor for WhatsApp Gateway (Termux / Background Node.js)
 * Memungkinkan pembuatan PO / Faktur Penjualan secara mandiri dari HP (Termux)
 * saat laptop kasir mati / aplikasi Flutter belum dibuka.
 */
const APO_VERSION = '3.3.325'; // v3.3.325 - Safety guard anti-nomor telepon, batasan batas wajar kuantiti, dan deteksi dokumen ERP/faktur fisik

// Helper Fonetik & Jarak Kemiripan Kata Universal
function normalizePhonetic(w) {
  return (w || '').toLowerCase()
    .replace(/ll/g, 'l')
    .replace(/oo/g, 'o')
    .replace(/ck/g, 'k')
    .replace(/c(?=[eiy])/g, 's')
    .replace(/c/g, 'k')
    .replace(/q/g, 'k')
    .replace(/kh/g, 'k')
    .replace(/sy/g, 's')
    .replace(/z/g, 's')
    .replace(/ph/g, 'f')
    .replace(/v/g, 'f');
}

function levenshteinDistance(a, b) {
  if (a === b) return 0;
  if (!a.length) return b.length;
  if (!b.length) return a.length;
  const matrix = [];
  for (let i = 0; i <= b.length; i++) matrix[i] = [i];
  for (let j = 0; j <= a.length; j++) matrix[0][j] = j;
  for (let i = 1; i <= b.length; i++) {
    for (let j = 1; j <= a.length; j++) {
      matrix[i][j] = b.charAt(i - 1) === a.charAt(j - 1)
        ? matrix[i - 1][j - 1]
        : Math.min(matrix[i - 1][j - 1] + 1, matrix[i][j - 1] + 1, matrix[i - 1][j] + 1);
    }
  }
  return matrix[b.length][a.length];
}

function isFuzzyWordMatch(qWord, targetWord) {
  if (!qWord || !targetWord) return false;
  if (qWord === targetWord) return true;
  const nQ = normalizePhonetic(qWord);
  const nT = normalizePhonetic(targetWord);
  if (nQ === nT) return true;
  const minLen = Math.min(nQ.length, nT.length);
  if (minLen >= 4) {
    // Damerau-Levenshtein 1-transposition check (e.g. aaym <-> ayam, saip <-> sapi)
    if (nQ.length === nT.length) {
      for (let i = 0; i < nQ.length - 1; i++) {
        if (nQ[i] !== nT[i]) {
          const swapped = nQ.slice(0, i) + nQ[i + 1] + nQ[i] + nQ.slice(i + 2);
          if (swapped === nT) return true;
          break;
        }
      }
    }
    const d = levenshteinDistance(nQ, nT);
    if (d === 1 || (d === 2 && minLen >= 6)) return true;
  }
  return false;
}

function extractProductCategories(text) {
  const s = (text || '').toLowerCase();
  const cats = new Set();
  const hasBrs = /\b(brs|beres|beras)\b/.test(s);
  if (hasBrs) cats.add('brs');
  if (/\b(rollade|rolade|rolad)\b/.test(s)) cats.add('rollade');
  if (/\b(kornet|cornet|corned)\b/.test(s)) cats.add('kornet');
  if (/\b(bratwurst|bratwust|bratwurs|bratwrust)\b/.test(s)) cats.add('bratwurst');
  if (/\b(bakso|baso)\b/.test(s)) cats.add('bakso');
  // Slang Fiva: "Beres coktail merah" / "Beres sosis merah" tetap mengarah ke BRS, bukan Sosis Cocktail
  if (!hasBrs) {
    if (/\b(sosis)\b/.test(s)) cats.add('sosis');
    if (/\b(cocktail|coktail|coctail|cooktail)\b/.test(s)) cats.add('cocktail');
  }
  if (/\b(nugget|tempura|siomay|otak|scallop|miniku|burger|patty|dimsum)\b/.test(s)) {
    cats.add('other_frozen');
  }
  return cats;
}

function hasCategoryConflict(qCats, cCats) {
  if (!qCats || qCats.size === 0) return false;
  let shared = false;
  for (const c of qCats) {
    if (cCats.has(c)) {
      shared = true;
      break;
    }
  }
  if (!shared) return true;
  if (qCats.has('cocktail') && !cCats.has('cocktail')) return true;
  return false;
}

class AutonomousPoProcessor {
  constructor(firebaseAdapter, notificationDispatcher = null) {
    this.firebaseAdapter = firebaseAdapter;
    this.notificationDispatcher = notificationDispatcher;
    this.cachedCustomers = [];
    this.cachedProducts = [];
    this.cachedRules = [];
    this.lastCacheTime = 0;
    this.CACHE_TTL_MS = 10 * 60 * 1000; // 10 menit cache
    this.wavisEngine = null;
    this.isInteractiveChecker = null;
    this.roleChecker = null;
    this.replyClaimer = null;
  }

  setWavisEngine(engine) {
    this.wavisEngine = engine;
  }

  setIsInteractiveChecker(fn) {
    this.isInteractiveChecker = fn;
  }

  setRoleChecker(fn) {
    this.roleChecker = fn;
  }

  setReplyClaimer(fn) {
    this.replyClaimer = fn;
  }

  cleanPhone(p) {
    if (!p) return '';
    let s = p.toString().replace(/\D/g, '');
    if (s.startsWith('08')) s = '628' + s.slice(2);
    return s;
  }

  async refreshCacheIfNeeded(forceRefresh = false) {
    const now = Date.now();
    if (!forceRefresh && now - this.lastCacheTime < this.CACHE_TTL_MS && this.cachedCustomers.length > 0) {
      return;
    }

    try {
      console.log('[AUTONOMOUS PO] 🔄 Menyinkronkan cache Master Data (Customers, Products, Rules) dari Firestore...');
      const db = this.firebaseAdapter.db || this.firebaseAdapter.clientDb;
      const isClient = this.firebaseAdapter.mode === 'client';

      if (!isClient && this.firebaseAdapter.db) {
        // Mode Firebase Admin
        const custSnap = await db.collection('customers').get();
        this.cachedCustomers = custSnap.docs.map(d => ({ id: d.id, ...d.data() }));

        const prodSnap = await db.collection('products').get();
        this.cachedProducts = prodSnap.docs.map(d => ({ id: d.id, ...d.data() }));

        const rulesSnap = await db.collection('ai_knowledge_rules').get();
        this.cachedRules = rulesSnap.docs.map(d => ({ id: d.id, ...d.data() }));
      } else if (isClient && this.firebaseAdapter.clientSdk) {
        // Mode Client SDK
        const { collection, getDocs } = require('firebase/firestore');
        const custSnap = await getDocs(collection(db, 'customers'));
        this.cachedCustomers = custSnap.docs.map(d => ({ id: d.id, ...d.data() }));

        const prodSnap = await getDocs(collection(db, 'products'));
        this.cachedProducts = prodSnap.docs.map(d => ({ id: d.id, ...d.data() }));

        const rulesSnap = await getDocs(collection(db, 'ai_knowledge_rules'));
        this.cachedRules = rulesSnap.docs.map(d => ({ id: d.id, ...d.data() }));
      }

      this.lastCacheTime = now;
      console.log(`[AUTONOMOUS PO] ✅ Cache diperbarui: ${this.cachedCustomers.length} pelanggan, ${this.cachedProducts.length} produk, ${this.cachedRules.length} aturan.`);
    } catch (err) {
      console.warn('[AUTONOMOUS PO CACHE WARNING]', err.message);
    }
  }

  resolveCustomer(lines, senderPhone, pushName) {
    const cleanSender = this.cleanPhone(senderPhone);
    const custRules = this.cachedRules.filter(r => r.type === 'customer_alias');
    const qtyUnitRegex = /(?:^|\s|\.\.\.)\d+(?:[.,]\d+)?\s*(k|ktn|krton|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol|q)\b/i;
    const scheduleRegex = /^(krm|kirim|tgl|tanggal|hari|jam|note|catatan|nb)\b/i;

    const cityHintMap = {
      pkl: 'pekalongan',
      smg: 'semarang',
      slo: 'surakarta',
      solo: 'surakarta',
      byll: 'boyolali',
      byl: 'boyolali',
      wsb: 'wonosobo',
      jogja: 'yogyakarta',
      yk: 'yogyakarta',
      kds: 'kudus',
      pti: 'pati',
      jpr: 'jepara',
      mgl: 'magelang',
      sltg: 'salatiga',
      tgl: 'tegal',
      pwt: 'purwokerto',
      clcp: 'cilacap',
      kbmn: 'kebumen',
      kdl: 'kendal'
    };

    const stripOrderIntro = (raw) => raw
      .replace(/[^a-zA-Z0-9\s]/g, ' ')
      .trim()
      .toLowerCase()
      .replace(/^(?:assalam\s*u?\s*alaikum|waalaikum\s*salam|salam|permisi|punten|selamat\s+(?:pagi|siang|sore|malam)|halo|hai|pagi|siang|sore|malam)\s*/i, '')
      .replace(/^(?:(?:pak|bu|mas|mbak|kak|bos)\s+)?(?:(?:mau|tolong|mohon|minta)\s+)?(?:(?:order|pesan|po|pesen|buat|bikin|input)\s+)?(?:(?:nggih|njih|ya|yah|pak|bu|mas|mbak|kak|bos|dari|untuk|ke|toko|a\/n|an|atas\s+nama)\s+)*/i, '')
      .replace(/\s+/g, ' ')
      .trim();

    const greetingOnlyRegex = /^(?:assalam[a-z\s]*|waalaikum[a-z\s]*|permisi|punten|halo|hai|pagi|siang|sore|malam|order|pesan|nggih|njih|pak|bu|mas|mbak|kak|bos|terima\s*kasih|makasih|ok|oke|siap|\s)+$/i;
    const genericWords = new Set(['pak', 'bu', 'mas', 'mbak', 'kak', 'bos', 'order', 'pesan', 'kirim', 'tolong', 'minta', 'nggih', 'njih', 'assalam', 'alaikum', 'assalamualaikum', 'toko', 'dari', 'untuk']);

    let hasExplicitStoreLine = false;

    // 1. PRIORITAS UTAMA: Cek seluruh baris non-item untuk nama toko / alias / akronim
    for (let i = 0; i < lines.length; i++) {
      const rawLine = lines[i].trim();
      if (!rawLine || qtyUnitRegex.test(rawLine) || scheduleRegex.test(rawLine)) continue;
      if (greetingOnlyRegex.test(rawLine.replace(/[^a-zA-Z\s]/g, ' ').trim())) continue;

      const lineClean = stripOrderIntro(rawLine);
      if (!lineClean || lineClean.length < 2) continue;
      if (greetingOnlyRegex.test(lineClean) || genericWords.has(lineClean)) continue;
      if (/^(fax|tel|telp|phone|hp|wa|alamat|kepada|no\s*invoice|tgl|tanggal|subtotal|grand\s*total)/i.test(lineClean)) continue;
      const validLetters = lineClean.replace(/[^a-zA-Z]/g, '');
      if (validLetters.length < 2) continue;

      hasExplicitStoreLine = true;

      // Cek rule alias
      const ruleMatch = custRules.find(r => {
        const from = (r.keyword || r.from || '').toLowerCase().trim();
        return from && (lineClean === from || lineClean.startsWith(from + ' ') || lineClean.endsWith(' ' + from));
      });
      if (ruleMatch) {
        if (ruleMatch.targetId) {
          const byId = this.cachedCustomers.find(c => c.id === ruleMatch.targetId);
          if (byId) return byId;
        }
        const targetName = (ruleMatch.mappedValue || ruleMatch.to || '').toLowerCase().trim();
        const found = this.cachedCustomers.find(c =>
          (c.customerName || '').toLowerCase().includes(targetName) ||
          (c.aliasName || '').toLowerCase().includes(targetName)
        );
        if (found) return found;
      }

      // Cek nama customer / alias langsung dengan proteksi kata utuh (word boundary)
      const isSafeCustomerMatch = (targetName, queryLine) => {
        if (!targetName || !queryLine || targetName.length < 3 || queryLine.length < 3) return false;
        if (genericWords.has(targetName) || genericWords.has(queryLine)) return false;
        const validQueryLetters = queryLine.replace(/[^a-zA-Z]/g, '');
        if (validQueryLetters.length < 3) return false;
        if (targetName === queryLine) return true;
        const escapedTarget = targetName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
        if (new RegExp(`(?:^|\\s)${escapedTarget}(?:\\s|$)`, 'i').test(queryLine)) return true;
        if (queryLine.length >= 4) {
          const words = targetName.split(/\s+/).filter(w => w.length >= 3 && !genericWords.has(w));
          if (words.some(w => w === queryLine || (queryLine.length >= 5 && w.includes(queryLine)))) {
            return true;
          }
        }
        return false;
      };

      const directMatch = this.cachedCustomers.find(c => {
        const cn = (c.customerName || '').toLowerCase().trim();
        const an = (c.aliasName || '').toLowerCase().trim();
        return isSafeCustomerMatch(cn, lineClean) || isSafeCustomerMatch(an, lineClean);
      });
      if (directMatch) return directMatch;

      // Cek akronim / singkatan (misal: "MMM PKL" -> "MAJU MARKET MANDIRI" di "PEKALONGAN")
      const qWords = lineClean.split(/\s+/).filter(Boolean);
      const firstToken = qWords[0] || '';
      const secondToken = qWords[1] || '';
      const cityHint = cityHintMap[secondToken] || secondToken;

      if (firstToken.length >= 2 && firstToken.length <= 6) {
        const acronymMatches = this.cachedCustomers.filter(c => {
          const getInitials = (txt) => (txt || '')
            .toLowerCase()
            .replace(/[^a-z0-9\s]/g, ' ')
            .split(/\s+/)
            .filter(w => w && !['cv', 'pt', 'ud', 'tb', 'toko', 'ff'].includes(w))
            .map(w => w[0])
            .join('');
          const cnInit = getInitials(c.customerName);
          const anInit = getInitials(c.aliasName);
          return cnInit === firstToken || anInit === firstToken;
        });

        if (acronymMatches.length === 1) {
          return acronymMatches[0];
        }
        if (acronymMatches.length > 1 && cityHint) {
          const withCity = acronymMatches.find(c =>
            (c.city || '').toLowerCase().includes(cityHint) ||
            (c.customerName || '').toLowerCase().includes(cityHint)
          );
          if (withCity) return withCity;
        }
      }
    }

    // Jika pesan secara eksplisit menyebut nama toko baru yang belum dikenal di database,
    // JANGAN menimpa dengan nomor HP pengirim (mencegah salah pelanggan seperti MMM -> SETIAWAN).
    if (hasExplicitStoreLine) {
      return null;
    }

    // 2. Fallback nomor HP pengirim (hanya jika pesan tidak menulis nama toko sama sekali)
    if (cleanSender) {
      const byPhone = this.cachedCustomers.find(c => {
        const cp = this.cleanPhone(c.phone);
        return cp && (cleanSender.endsWith(cp) || cp.endsWith(cleanSender) || cleanSender === cp);
      });
      if (byPhone) return byPhone;
    }

    // 3. Fallback pushName WhatsApp
    if (pushName) {
      const pnClean = pushName.toLowerCase().trim();
      const byPush = this.cachedCustomers.find(c => {
        const cn = (c.customerName || '').toLowerCase().trim();
        const an = (c.aliasName || '').toLowerCase().trim();
        return (cn && (pnClean.includes(cn) || cn.includes(pnClean))) ||
               (an && (pnClean.includes(an) || an.includes(pnClean)));
      });
      if (byPush) return byPush;
    }

    return null;
  }

  resolveProduct(rawItemText) {
    let lower = rawItemText.toLowerCase();

    // Pisahkan angka yang menempel dengan satuan gram / kg (misal 215gr -> 215 gr)
    lower = lower.replace(/\b(\d+)\s*(gr|gram|g|kg)\b/gi, '$1 $2');

    // 1. Ekstrak kuantiti & satuan
    const qtyMatch = lower.match(/(?:^|\s|\.\.\.)\b(\d+(?:[.,]\d+)?)\s*(k|ktn|krton|krtn|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)\b/i);
    let qtyInput = 0;
    let qtyUnit = 'karton';
    if (qtyMatch) {
      qtyInput = parseFloat(qtyMatch[1].replace(',', '.'));
      const u = qtyMatch[2].toLowerCase();
      if (['k', 'ktn', 'krton', 'krtn', 'krt', 'karton', 'dus', 'box'].includes(u)) {
        qtyUnit = 'karton';
      } else if (['pack', 'pak', 'pcs', 'pc'].includes(u)) {
        qtyUnit = 'pcs';
      } else if (['bal', 'ball'].includes(u)) {
        qtyUnit = 'ball';
      } else if (['roll', 'rol'].includes(u)) {
        qtyUnit = 'roll';
      }
    } else {
      // Fallback kuantiti di akhir baris: misal "...10" (>50 tanpa satuan = pcs/pack, <=50 = karton)
      const endMatch = lower.match(/(?:\.\.\.|\s+)(\d+)\s*$/);
      if (endMatch) {
        qtyInput = parseFloat(endMatch[1]);
        qtyUnit = qtyInput > 50 ? 'pcs' : 'karton';
      }
    }

    if (qtyInput <= 0) return null;

    // Bersihkan teks barang dari kuantiti
    let cleanProd = lower
      .replace(/(?:^|\s|\.\.\.)\b(\d+(?:[.,]\d+)?)\s*(k|ktn|krton|krtn|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)\b/gi, ' ')
      .replace(/^[0-9]+[.)]\s*/, '')
      .replace(/\.\.\..*$/, '')
      .replace(/[^a-zA-Z0-9\s]/g, ' ')
      .trim();

    // Normalisasi slang produk frozen food
    cleanProd = cleanProd
      .replace(/\bberes\b/g, 'brs')
      .replace(/\bberas\b/g, 'brs')
      .replace(/\bbratwust\b/g, 'bratwurst');

    // 2. Cocokkan dengan rules produk
    const prodRules = this.cachedRules.filter(r => r.type === 'product_alias');
    for (const r of prodRules) {
      let from = (r.keyword || r.from || '').toLowerCase().trim();
      from = from.replace(/\bberes\b/g, 'brs').replace(/\bberas\b/g, 'brs');
      if (from && (cleanProd === from || cleanProd.includes(from) || isFuzzyWordMatch(cleanProd, from))) {
        // Jika rule punya targetId, gunakan langsung
        if (r.targetId) {
          const p = this.cachedProducts.find(prod => prod.id === r.targetId);
          if (p) {
            return this.buildTransactionItem(p, qtyInput, qtyUnit);
          }
        }
        // Fallback ke nama produk (normalize non-alphanumeric for matching)
        const toNorm = (r.mappedValue || r.to || '').toLowerCase().trim().replace(/[^a-z0-9]/g, '');
        const p = this.cachedProducts.find(prod => {
          const pn = (prod.productName || prod.name || '').toLowerCase().replace(/[^a-z0-9]/g, '');
          return pn === toNorm || pn.includes(toNorm) || toNorm.includes(pn);
        });
        if (p) {
          return this.buildTransactionItem(p, qtyInput, qtyUnit);
        }
      }
    }

    // 3. Cocokkan dengan katalog produk langsung
    const words = cleanProd.split(/\s+/).filter(w => w.length >= 2 || /^\d+$/.test(w));
    if (words.length > 0) {
      let bestProduct = null;
      let maxScore = 0;
      const queryCategories = extractProductCategories(cleanProd);

      for (const p of this.cachedProducts) {
        const pName = (p.productName || p.name || '').toLowerCase();
        if (hasCategoryConflict(queryCategories, extractProductCategories(pName))) {
          continue;
        }
        const pWords = pName.replace(/[^a-z0-9\s]/g, ' ').split(/\s+/);
        let score = 0;
        for (const w of words) {
          if (pWords.includes(w)) {
            score += 10;
          } else if (pWords.some(pw => isFuzzyWordMatch(w, pw))) {
            score += 8;
          } else if (pName.includes(w)) {
            score += 2;
          }
        }
        if (pName.includes('115') && !cleanProd.includes('115') && !cleanProd.includes('8')) {
          score -= 20;
        }
        if (score > maxScore) {
          maxScore = score;
          bestProduct = p;
        }
      }

      if (bestProduct && maxScore >= 12) {
        return this.buildTransactionItem(bestProduct, qtyInput, qtyUnit);
      }
    }

    return null;
  }


  buildTransactionItem(prod, qtyInput, qtyUnit, historyPricing = null) {
    const sizeGrams = Number(prod.sizeGrams) || 500;
    let pcsPerKtn = Number(prod.isiKarton) || 0;

    // Fallback: Deteksi isi karton dari nama produk jika isiKarton tidak ada di DB
    if (pcsPerKtn <= 0) {
      const pname = prod.productName || prod.name || '';
      if (sizeGrams >= 1000) {
        pcsPerKtn = 10;
      } else if (/\b24S?\b/i.test(pname)) {
        pcsPerKtn = 24;
      } else if (/\b13S?\b/i.test(pname)) {
        pcsPerKtn = 13;
      } else if (/\b7S?\b/i.test(pname)) {
        pcsPerKtn = 7;
      } else {
        pcsPerKtn = 15;
      }
    }

    let qtyPcs = qtyInput;
    if (qtyUnit === 'karton') {
      qtyPcs = qtyInput * pcsPerKtn;
    } else if (qtyUnit === 'ball') {
      qtyPcs = qtyInput * 25; // 1 ball = 25 pcs
    }

    // UPGRADE: Gunakan harga dari customer history jika tersedia
    let price = Number(prod.price) || 0;
    let discountPercent = 0;
    let discountAmount = 0;
    let pricingSource = 'LIST';

    if (historyPricing && historyPricing.price > 0) {
      price = historyPricing.price;
      discountPercent = historyPricing.discountPercent || 0;
      discountAmount = historyPricing.discountAmount || 0;
      pricingSource = `HISTORY (Invoice #${historyPricing.invoiceNo || '?'})`;
    }

    let subtotal = Math.round(qtyPcs * price);
    if (discountPercent > 0) {
      subtotal = Math.round(qtyPcs * price * (1 - discountPercent / 100));
    } else if (discountAmount > 0) {
      subtotal = Math.max(0, Math.round(qtyPcs * price - (discountAmount * qtyPcs)));
    }
    const productName = prod.productName || prod.name || 'PRODUK';

    console.log(`[AUTONOMOUS PO]   📦 ${productName} | Qty: ${qtyPcs} pcs (${qtyInput} ${qtyUnit}) | Harga: Rp ${price.toLocaleString('id-ID')} [${pricingSource}] | Diskon: ${discountPercent}% | Subtotal: Rp ${subtotal.toLocaleString('id-ID')}`);

    return {
      productId: prod.id || '',
      productName: productName,
      price: price,
      qty: qtyPcs,
      isiKarton: pcsPerKtn,
      cartonCount: qtyUnit === 'karton' ? qtyInput : (pcsPerKtn > 0 ? Math.round(qtyPcs / pcsPerKtn * 10) / 10 : 0),
      discountPercent: discountPercent,
      discountAmount: discountAmount,
      subtotal: subtotal,
      sizeGrams: sizeGrams,
      weightKg: Math.round(qtyPcs * sizeGrams / 1000 * 100) / 100,
      isBonus: false
    };
  }

  // BARU: Cocokkan produk dari history pembelian customer (sama seperti Flutter _matchProductFromCustomerHistory)
  matchProductFromHistory(productText, customerHistory) {
    if (!customerHistory || customerHistory.length === 0) return null;

    let cleanQ = productText.toLowerCase().replace(/[^a-z0-9\s]/g, ' ').trim();
    if (!cleanQ) return null;

    // Filter makanan / minuman matang restoran (ayam bakar, nasi goreng, es teh, dll)
    if (/\b(bakar|godog|lalapan|sambal|cething|porsi|kangkung|wader|lele|gurami|bawal|aqua|es teh|lemon tea|soda|sekoteng)\b/i.test(cleanQ)) {
      return null;
    }

    // PROTEIN MODIFIER GUARD: Kata 'ayam' atau 'sapi' saja TIDAK BISA mencocokkan produk
    // jika tidak ada kata kategori olahan frozen food (kornet, rollade, sosis, nugget, baso, brs, dll)
    const hasCategoryWord = /\b(kornet|rollade|rolade|sosis|nugget|baso|bakso|beres|brs|tempura|siomay|otak|scallop|miniku|kaki naga|burger|patty|dimsum|bratwurst|bratwust|cocktail|cooktail|coctail)\b/i.test(cleanQ);
    if (!hasCategoryWord) {
      return null;
    }

    // Pisahkan angka yang menempel dengan satuan gram / kg (misal 215gr -> 215 gr, 500g -> 500 g)
    cleanQ = cleanQ.replace(/\b(\d+)\s*(gr|gram|g|kg)\b/gi, '$1 $2').trim();

    // 1. Direct name match
    for (const h of customerHistory) {
      const hName = (h.productName || '').toLowerCase().replace(/[^a-z0-9\s]/g, ' ').trim();
      if (hName === cleanQ || (h.productId || '').toLowerCase() === cleanQ) {
        return h;
      }
    }

    // 2. Tokenized scoring (domain-aware matching, mirip Flutter)
    const qTokens = cleanQ.split(/\s+/).filter(w => w.length >= 2 || /^\d+$/.test(w));
    const queryHasBeres = qTokens.includes('beres') || qTokens.includes('beras') || qTokens.includes('brs');
    const queryHasMerah = qTokens.includes('merah');
    const queryHasCoklat = qTokens.includes('coklat') || qTokens.includes('cklt');
    const queryHasSapi = qTokens.some(t => ['sapi', 'sp', 'spai', 'saip', 'sapii'].includes(t));
    const queryHasAyam = qTokens.some(t => ['ayam', 'ay', 'aym', 'aaym', 'ayma', 'ayamm', 'yaam'].includes(t));
    const queryHasRoll = qTokens.includes('roll') || qTokens.includes('rol');
    const queryHasLoyang = qTokens.includes('loyang') || qTokens.includes('lyg');
    const queryHasPolos = qTokens.includes('polos');

    // Size disambiguation
    const queryHas13 = qTokens.includes('13') || qTokens.includes('13s');
    const queryHas24 = qTokens.includes('24') || qTokens.includes('24s');
    const queryHas7 = qTokens.includes('7') || qTokens.includes('7s');
    const queryHas215 = qTokens.includes('215') || cleanQ.includes('215');
    const queryHas250 = qTokens.includes('250') || cleanQ.includes('250');
    const queryHas400 = qTokens.includes('400') || cleanQ.includes('400');
    const queryHas500 = qTokens.includes('500') || cleanQ.includes('500');
    const queryHas1000 = qTokens.includes('1000') || qTokens.includes('1kg') || cleanQ.includes('1 kg') || cleanQ.includes('1000g');

    const queryCategories = extractProductCategories(cleanQ);
    let bestMatch = null;
    let maxScore = 0;

    for (const h of customerHistory) {
      const hName = (h.productName || '').toLowerCase();
      if (hasCategoryConflict(queryCategories, extractProductCategories(hName))) {
        continue;
      }
      const hTokens = new Set(hName.replace(/[^a-z0-9\s]/g, ' ').split(/\s+/));
      let score = 0;

      for (const qw of qTokens) {
        if (hTokens.has(qw)) {
          score += 10;
        } else {
          // Normalisasi typo & fuzzy universal
          let matched = false;
          for (const hw of hTokens) {
            if (isFuzzyWordMatch(qw, hw)) {
              score += 8;
              matched = true;
              break;
            }
          }
          if (!matched) {
            // 24 vs 24S, 13 vs 13S, 7 vs 7S
            if ((qw === '24' && hTokens.has('24s')) || (qw === '13' && hTokens.has('13s')) || (qw === '7' && hTokens.has('7s')) ||
                (qw === '24s' && hTokens.has('24')) || (qw === '13s' && hTokens.has('13')) || (qw === '7s' && hTokens.has('7'))) {
              score += 10;
              matched = true;
            }
          }
          if (!matched && hName.includes(qw)) {
            if (!((qw === 'roll' || qw === 'rol') && (hName.includes('rollade') || hName.includes('rolade')) && !hTokens.has(qw))) {
              score += 2;
            }
          }
        }
      }

      // Domain bonuses:
      // Beres matches BRS
      if (queryHasBeres && (hTokens.has('brs') || hName.includes('brs'))) score += 20;

      // Aturan Beres Merah vs Coklat (Sapi):
      if (queryHasMerah) {
        if (hTokens.has('merah') || hName.includes('merah')) score += 25;
        else if (hTokens.has('coklat') || hName.includes('coklat')) score -= 30;
      } else if (queryHasBeres) {
        // Query Beres TANPA kata "merah" (e.g. Beres 24, Beres 13, Beres 7)
        // Default industri Fiva: seri angka Beres tanpa warna adalah Beres Coklat (Sapi)
        if (hTokens.has('coklat') || hName.includes('coklat')) {
          score += 15;
        } else if (hTokens.has('merah') || hName.includes('merah')) {
          score -= 25; // Jangan ambil merah jika customer tidak menulis "merah"!
        }
      }

      if (queryHasCoklat) {
        if (hTokens.has('coklat') || hName.includes('coklat')) score += 25;
        else if (hTokens.has('merah') || hName.includes('merah')) score -= 25;
      }
      if (queryHasSapi) {
        if (hTokens.has('sapi') || hName.includes('sapi')) score += 25;
        else if (hTokens.has('ayam') || hName.includes('ayam')) score -= 25;
      }
      if (queryHasAyam) {
        if (hTokens.has('ayam') || hName.includes('ayam')) score += 25;
        else if (hTokens.has('sapi') || hName.includes('sapi')) score -= 25;
      }
      if (queryHasRoll && (hTokens.has('roll') || hTokens.has('rol'))) score += 15;
      if (queryHasLoyang && (hTokens.has('loyang') || hTokens.has('lyg'))) score += 15;
      if (queryHasPolos && hTokens.has('polos')) score += 15;
      if (!queryHasRoll && !queryHasLoyang && (hTokens.has('roll') || hTokens.has('rol') || hTokens.has('loyang'))) score -= 10;
      if (!queryHasPolos && hTokens.has('polos')) score -= 10;

      // Size number disambiguation (13 vs 24 vs 7)
      if (queryHas13 && !queryHas24 && !queryHas7) {
        if (hTokens.has('13') || hTokens.has('13s')) score += 25;
        if (hTokens.has('24') || hTokens.has('24s') || hTokens.has('7') || hTokens.has('7s')) score -= 60;
      }
      if (queryHas24 && !queryHas13 && !queryHas7) {
        if (hTokens.has('24') || hTokens.has('24s')) score += 25;
        if (hTokens.has('13') || hTokens.has('13s') || hTokens.has('7') || hTokens.has('7s')) score -= 60;
      }
      if (queryHas7 && !queryHas13 && !queryHas24) {
        if (hTokens.has('7') || hTokens.has('7s')) score += 25;
        if (hTokens.has('24') || hTokens.has('24s') || hTokens.has('13') || hTokens.has('13s')) score -= 60;
      }

      // Gramatur / Size disambiguation (215 vs 250 vs 400 vs 500 vs 1000)
      const hHas215 = hTokens.has('215') || hName.includes('215');
      const hHas250 = hTokens.has('250') || hName.includes('250');
      const hHas400 = hTokens.has('400') || hName.includes('400');
      const hHas1000 = hTokens.has('1000') || hName.includes('1000') || hName.includes('1kg') || hName.includes('1 kg');

      if (queryHas215) {
        if (hHas215) score += 35;
        else if (hHas250 || hHas400 || hHas1000) score -= 40;
      }
      if (queryHas250) {
        if (hHas250) score += 35;
        else if (hHas215 || hHas400 || hHas1000) score -= 40;
      }
      if (queryHas400) {
        if (hHas400) score += 35;
        else if (hHas215 || hHas250 || hHas1000) score -= 40;
      }
      if (queryHas1000) {
        if (hHas1000) score += 40;
        else score -= 50;
      } else {
        if (hHas1000) score -= 15;
      }

      // Reward pembelian sebelumnya yang sering (frequency)
      if (score > 0 && h.purchaseCount) {
        score += Math.min(Number(h.purchaseCount) || 1, 5) * 2;
      }

      // Minimum threshold: at least 1 core product word matched
      const coreWords = qTokens.filter(w => w.length >= 3 && !/^\d+$/.test(w));
      const coreMatched = coreWords.filter(w => hTokens.has(w) || hName.includes(w) || Array.from(hTokens).some(hw => isFuzzyWordMatch(w, hw))).length;
      if (coreMatched === 0 && score < 20) continue;

      if (score > maxScore) {
        maxScore = score;
        bestMatch = h;
      }
    }

    // Minimum score threshold to avoid false positives
    return maxScore >= 15 ? bestMatch : null;
  }

  // BARU: Cari varian serumpun di history (misal customer pernah beli 24S, chat tulis 24)
  findFamilyVariantInHistory(matchedProduct, customerHistory) {
    if (!matchedProduct || !customerHistory || customerHistory.length === 0) return null;
    const prodName = (matchedProduct.productName || matchedProduct.name || '').toLowerCase();
    // Normalisasi: hapus S dari angka size, hapus spasi
    const normalize = (s) => s.replace(/[^a-z0-9]/g, '').replace(/24s/g, '24').replace(/13s/g, '13').replace(/7s/g, '7').replace(/2500g/g, '500g');
    const prodNorm = normalize(prodName);
    if (!prodNorm) return null;

    for (const h of customerHistory) {
      const hNorm = normalize((h.productName || '').toLowerCase());
      if (hNorm && hNorm === prodNorm && h.price > 0) {
        return h;
      }
    }
    return null;
  }

  // BARU: Terapkan bonus rules (sama format seperti Flutter)
  applyBonusRules(items, customer) {
    const bonusRules = this.cachedRules.filter(r => r.type === 'bonus_rule');
    if (bonusRules.length === 0 || items.length === 0) return null;

    const cleanCust = (customer.customerName || '').toLowerCase().trim();
    const cleanAlias = (customer.aliasName || '').toLowerCase().trim();
    const combinedCust = `${cleanCust} ${cleanAlias}`.trim();
    const bonusItems = [];
    let bonusNote = null;

    for (const rule of bonusRules) {
      const keyParts = (rule.keyword || '').split('|');
      if (keyParts.length < 3) continue;

      const ruleCust = keyParts[0].trim().toLowerCase();
      const ruleProd = keyParts[1].trim().toLowerCase();
      const ruleMinQty = parseFloat(keyParts[2].trim()) || 0;

      // Cek customer match
      const custMatches = combinedCust.includes(ruleCust) ||
        (cleanCust && ruleCust.includes(cleanCust)) ||
        (cleanAlias && ruleCust.includes(cleanAlias));
      if (!custMatches) continue;

      // Parse mapped value: "BONUS_PRODUCT|BONUS_QTY|BONUS_UNIT"
      const valParts = (rule.mappedValue || '').split('|');
      if (valParts.length < 3) continue;

      const bonusProdName = valParts[0].trim();
      const bonusQty = parseFloat(valParts[1].trim()) || 1;
      const bonusUnit = valParts[2].trim().toLowerCase();

      // Sum karton qty untuk matching product
      let totalKartonForProduct = 0;
      const ruleProdClean = ruleProd.replace(/\s+/g, '').toLowerCase();

      for (const item of items) {
        const itemProdClean = (item.productName || '').replace(/\s+/g, '').toLowerCase();
        const isProdMatch = itemProdClean.includes(ruleProdClean) || ruleProdClean.includes(itemProdClean);
        if (isProdMatch) {
          // Item qty sudah dalam pcs, convert balik ke karton untuk threshold check
          // Kita simpan qtyInput di item sekarang
          totalKartonForProduct += item._qtyInputKarton || 0;
        }
      }

      // Cek threshold dan hitung kelipatan bonus
      if (ruleMinQty > 0 && totalKartonForProduct >= ruleMinQty) {
        const multiplier = Math.floor(totalKartonForProduct / ruleMinQty);
        if (multiplier <= 0) continue;

        const calculatedBonusQty = bonusQty * multiplier;

        // Resolve bonus product dari master
        let bonusProduct = this.cachedProducts.find(p =>
          (p.productName || p.name || '').toLowerCase() === bonusProdName.toLowerCase()
        );
        if (!bonusProduct) {
          bonusProduct = this.cachedProducts.find(p =>
            (p.productName || p.name || '').toLowerCase().includes(bonusProdName.toLowerCase())
          );
        }

        const bProdName = bonusProduct ? (bonusProduct.productName || bonusProduct.name) : bonusProdName;
        const bSizeGrams = bonusProduct ? (Number(bonusProduct.sizeGrams) || 500) : 500;
        const bIsiKarton = bonusProduct ? (Number(bonusProduct.isiKarton) || 20) : 20;

        let bonusQtyPcs = calculatedBonusQty;
        if (bonusUnit === 'karton') {
          bonusQtyPcs = calculatedBonusQty * bIsiKarton;
        }

        bonusItems.push({
          productId: bonusProduct ? bonusProduct.id : '',
          productName: bProdName,
          price: 0,
          qty: bonusQtyPcs,
          discountPercent: 0,
          discountAmount: 0,
          subtotal: 0,
          sizeGrams: bSizeGrams,
          weightKg: Math.round(bonusQtyPcs * bSizeGrams / 1000 * 100) / 100,
          isBonus: true
        });

        console.log(`[AUTONOMOUS PO]   🎁 BONUS: ${bProdName} x${calculatedBonusQty} ${bonusUnit} (Rule: ${rule.keyword})`);

        // Specific note for LG FF
        if (combinedCust.includes('lg ff') || combinedCust.includes('wimbo')) {
          const qtyStr = calculatedBonusQty % 1 === 0 ? calculatedBonusQty.toString() : calculatedBonusQty.toFixed(1);
          bonusNote = `NOTE : BONUS ${qtyStr} KARTON KORNET AYAM @400 G`;
        }
      }
    }

    // Append bonus items
    items.push(...bonusItems);
    return bonusNote;
  }

  async parseOrderChat(rawChat, senderPhone, pushName) {
    await this.refreshCacheIfNeeded();

    const lowerChat = rawChat.toLowerCase();
    // Guard 1: Deteksi dokumen faktur fisik Fiva (Bukan PO Penjualan Baru!)
    if ((lowerChat.includes('fiva solo food') || lowerChat.includes('putra fiva') || (lowerChat.includes('invoice') && lowerChat.includes('mbg'))) &&
        (lowerChat.includes('diterima oleh') || lowerChat.includes('diterima olah') || lowerChat.includes('hormat kami') || lowerChat.includes('pengirim') || lowerChat.includes('jatibening') || lowerChat.includes('021849') || lowerChat.includes('021-849'))) {
      console.log('[AUTONOMOUS PO] 📄 Terdeteksi foto/teks faktur fisik Fiva (Bukan PO). Skip.');
      return null;
    }

    const lines = rawChat.split('\n').map(l => l.trim()).filter(l => l.length > 0);
    if (lines.length === 0) return null;

    // Guard 2: Deteksi instruksi/laporan Masuk ERP tanpa pesanan eksplisit
    if (/^(?:assalam[a-z\s.,]*\n)?(?:total\s+rp[^\n]*\n)?\s*(?:msk\s*erp|masuk\s*erp|sync\s*erp|list\s*erp|laporan\s*erp)\b/i.test(rawChat.trim())) {
      const hasExplicitOrderItems = lines.some(l => /(?:^|\s|\.\.\.)\d+(?:[.,]\d+)?\s*(k|ktn|karton|dus|box|pack|pak|pcs|bal|ball|roll|rol)\b/i.test(l));
      if (!hasExplicitOrderItems) {
        console.log('[AUTONOMOUS PO] 📋 Terdeteksi instruksi/laporan Masuk ERP tanpa pesanan barang. Skip.');
        return null;
      }
    }

    // Guard 3: Deteksi informasi muatan armada / mobil box tanpa nama produk frozen food
    const hasLogisticsLoadingCue = /\b(mobil\s*box|adu\s*pantat|urutan\s*pengiriman|masuk\s*duluan|karton\s*kecil|karton\s*besar|total\s*karton|muat\s*duluan)\b/i.test(lowerChat);
    const hasFrozenProductCue = /\b(rolade|rollade|kornet|sosis|baso|bakso|beres|beras|brs|nugget|tempura|siomay|otak|kaki\s*naga|scallop|miniku|bratwurst|bratwust|cocktail|burger|patty|dimsum)\b/i.test(lowerChat);
    if (hasLogisticsLoadingCue && !hasFrozenProductCue) {
      console.log('[AUTONOMOUS PO] 🚚 Terdeteksi info muatan armada/mobil box tanpa produk frozen food. Skip.');
      return null;
    }

    // Guard 4: Deteksi screenshot Odoo ERP / UI Aplikasi / Terminal
    if (/(?:erpfivafood|stock\.quant|on\s+hand\s+quantity|available\s+quantity|update\s+quantity|unit\s+of\s+measure|physical\s+locations|detail\s+invoice\s*#?\d+|preview\s+skim\s+barang\s+datang)/i.test(lowerChat)) {
      console.log('[AUTONOMOUS PO] 🖥️ Terdeteksi screenshot Odoo ERP / UI aplikasi. Bukan PO penjualan. Skip.');
      return null;
    }

    const customer = this.resolveCustomer(lines, senderPhone, pushName);
    if (!customer) {
      console.log(`[AUTONOMOUS PO] ⚠️ Customer belum dapat dipastikan dari pengirim (+${senderPhone}). Menunggu konfirmasi kasir.`);
      return null;
    }

    // UPGRADE: Load Customer Product History dari Firestore
    console.log(`[AUTONOMOUS PO] 📋 Memuat history pembelian ${customer.customerName} (${customer.aliasName || '-'})...`);
    let customerHistory = [];
    try {
      customerHistory = await this.firebaseAdapter.getCustomerProductMemory(
        customer.id,
        customer.customerName,
        customer.aliasName
      );
      console.log(`[AUTONOMOUS PO] 📋 History ditemukan: ${customerHistory.length} produk untuk ${customer.customerName}`);
    } catch (err) {
      console.warn(`[AUTONOMOUS PO] ⚠️ Gagal memuat history: ${err.message}`);
    }

    const items = [];
    let activeCategoryPrefix = '';
    const categoryHeaderRegex = /^(?:(?:fiva|fv)\s+)?(beres|beras|brs|sosis|kornet|rolade|rollade|nugget|baso|bakso|bratwurst|bratwust|cocktail)\s*:?\s*$/i;
    const otherCategoryRegex = /\b(beres|beras|brs|sosis|kornet|rolade|rollade|nugget|baso|bakso|bratwurst|bratwust|cocktail|tempura|siomay|otak|scallop|miniku|kaki\s*naga|burger|patty|dimsum)\b/i;
    for (const line of lines) {
      const lower = line.toLowerCase();
      // Skip instruksi / sapaan / header toko / nomor surat / footer OCR
      if (lower.startsWith('krm') || lower.startsWith('kirim') || lower.startsWith('kirimkan') ||
          lower.startsWith('pengiriman') || lower.startsWith('salam') || lower.startsWith('pagi') ||
          lower.startsWith('siang') || lower.startsWith('catatan') || lower.startsWith('note') ||
          lower.startsWith('nb:') || lower.startsWith('jadwal') || lower.startsWith('titip') ||
          lower.startsWith('masuk erp') || lower.startsWith('faktur') ||
          lower.startsWith('fax') || lower.startsWith('tel') || lower.startsWith('phone') ||
          lower.startsWith('hp') || lower.startsWith('wa') || lower.startsWith('alamat') ||
          lower.startsWith('kepada') || lower.startsWith('no invoice') || lower.startsWith('tgl') ||
          lower.startsWith('tanggal') || lower.startsWith('nama barang') || lower.startsWith('subtotal') ||
          lower.startsWith('sub total') || lower.startsWith('grand total') || lower.startsWith('total rp') ||
          lower.startsWith('diterima') || lower.startsWith('hormat kami') ||
          lower.startsWith('fiva solo food') || lower.startsWith('cv fiva') ||
          lower.startsWith('putra fiva') || lower.startsWith('meat supply')) {
        continue;
      }
      // Skip makanan / minuman matang restoran (ayam bakar, nasi goreng, es teh, dll)
      if (/\b(bakar|godog|lalapan|sambal|cething|porsi|kangkung|wader|lele|gurami|bawal|aqua|es teh|lemon tea|soda|sekoteng|es batu)\b/i.test(lower)) {
        continue;
      }
      // Skip baris tanggal / nama hari (misal: "4 Nov 26", "04-11-2026", "Kamis, 4 Nov 26", "Kamis")
      if (/^(?:(?:senin|selasa|rabu|kamis|jumat|jum'at|sabtu|minggu|hari)\s*,?\s*)?\d{1,2}\s+(?:jan(?:uari)?|feb(?:ruari)?|mar(?:et)?|apr(?:il)?|mei|may|jun(?:i)?|jul(?:i)?|agu(?:stus)?|agt|aug|sep(?:tember)?|okt(?:ober)?|oct|nov(?:ember)?|des(?:ember)?|dec)\b(?:\s+\d{2,4})?$/i.test(lower.trim()) ||
          /^(?:(?:senin|selasa|rabu|kamis|jumat|jum'at|sabtu|minggu)\s*,?\s*)?\d{1,2}[\/\-.]\d{1,2}(?:[\/\-.]\d{2,4})?$/i.test(lower.trim()) ||
          /^(?:hari\s+)?(?:senin|selasa|rabu|kamis|jumat|jum'at|sabtu|minggu)$/i.test(lower.trim())) {
        continue;
      }
      if (customer.aliasName && lower.includes(customer.aliasName.toLowerCase())) continue;
      if (customer.customerName && lower.includes(customer.customerName.toLowerCase())) continue;

      // Deteksi judul kategori tanpa kuantiti (misal "Beres :", "Sosis :")
      if (!/\d/.test(line)) {
        const catMatch = line.trim().match(categoryHeaderRegex);
        if (catMatch) {
          activeCategoryPrefix = catMatch[1] || '';
          continue;
        }
        if (line.trim().endsWith(':')) {
          continue;
        }
      }

      let effectiveLine = line;
      if (activeCategoryPrefix) {
        if (otherCategoryRegex.test(lower) && !lower.includes(activeCategoryPrefix.toLowerCase())) {
          activeCategoryPrefix = '';
        } else if (!lower.includes(activeCategoryPrefix.toLowerCase())) {
          effectiveLine = `${activeCategoryPrefix} ${line.trim()}`;
        }
      }

      const item = await this.resolveProductWithHistory(effectiveLine, customerHistory, customer);
      if (item) {
        items.push(item);
      }
    }

    if (items.length === 0) {
      return null;
    }

    // Apply Bonus Rules
    const bonusNote = this.applyBonusRules(items, customer);

    const grandTotal = items.reduce((sum, it) => sum + (it.subtotal || 0), 0);

    // Safety guard: Cegah grand total / kuantiti tidak wajar (> Rp 500 Jt atau > 20.000 pcs)
    if (grandTotal > 500000000 || items.some(it => (it.qty || 0) > 20000)) {
      console.warn(`[AUTONOMOUS PO] ⛔ GrandTotal Rp ${grandTotal} atau kuantiti melebihi batas wajar (> Rp 500 Jt atau > 20.000 pcs). Auto-PO dibatalkan.`);
      return null;
    }

    // Clean up internal fields
    for (const item of items) {
      delete item._qtyInputKarton;
    }

    return {
      customer,
      items,
      grandTotal,
      bonusNote
    };
  }

  // UPGRADE: resolveProduct dengan customer history pricing
  async resolveProductWithHistory(rawItemText, customerHistory, customer) {
    let lower = rawItemText.toLowerCase();

    // 0. Pisahkan angka yang menempel dengan satuan gram / kg (misal 215gr -> 215 gr)
    lower = lower.replace(/\b(\d+)\s*(gr|gram|g|kg)\b/gi, '$1 $2');

    // 1. Ekstrak kuantiti & satuan
    const qtyMatch = lower.match(/(?:^|\s|\.\.\.)\b(\d+(?:[.,]\d+)?)\s*(k|ktn|krton|krtn|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)\b/i);
    let qtyInput = 0;
    let qtyUnit = 'karton';
    if (qtyMatch) {
      qtyInput = parseFloat(qtyMatch[1].replace(',', '.'));
      const u = qtyMatch[2].toLowerCase();
      if (['k', 'ktn', 'krton', 'krtn', 'krt', 'karton', 'dus', 'box'].includes(u)) qtyUnit = 'karton';
      else if (['pack', 'pak', 'pcs', 'pc'].includes(u)) qtyUnit = 'pcs';
      else if (['bal', 'ball'].includes(u)) qtyUnit = 'ball';
      else if (['roll', 'rol'].includes(u)) qtyUnit = 'roll';
    } else {
      const endMatch = lower.match(/(?:\.\.\.|\s+)(\d+)\s*$/);
      if (endMatch) {
        qtyInput = parseFloat(endMatch[1]);
        qtyUnit = qtyInput > 50 ? 'pcs' : 'karton';
      }
    }
    if (qtyInput <= 0 || qtyInput >= 50000 || (qtyUnit === 'karton' && qtyInput > 5000)) return null;

    // Bersihkan teks barang
    let cleanProd = lower
      .replace(/(?:^|\s|\.\.\.)\b(\d+(?:[.,]\d+)?)\s*(k|ktn|krton|krtn|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)\b/gi, ' ')
      .replace(/^[0-9]+[.)]\s*/, '')
      .replace(/(?:\.\.\.|\s+)\d+\s*$/, '')
      .replace(/\.\.\..*$/, '')
      .replace(/[^a-zA-Z0-9\s]/g, ' ')
      .trim();

    const validLetters = cleanProd.replace(/[^a-zA-Z]/g, '');
    if (validLetters.length < 3) return null;

    // Normalisasi slang
    cleanProd = cleanProd
      .replace(/\bberes\b/g, 'brs')
      .replace(/\bberas\b/g, 'brs')
      .replace(/\bbratwust\b/g, 'bratwurst');

    // Strip revision words
    cleanProd = cleanProd.replace(/^(tambah|tmbh|revisi)\s+/i, '').trim();
    // Strip brand prefix
    cleanProd = cleanProd.replace(/^(fiva|fv)\s+/i, '').trim();

    if (cleanProd.length < 2 || !/[a-zA-Z]/.test(cleanProd)) return null;

    let matchedProduct = null;
    let historyPricing = null;

    // PRIORITAS 1: Cek Customer History (AI belajar dari kebiasaan customer)
    if (customerHistory.length > 0) {
      const histMatch = this.matchProductFromHistory(cleanProd, customerHistory);
      if (histMatch) {
        // Cari product di master berdasarkan history match
        matchedProduct = this.cachedProducts.find(p =>
          (histMatch.productId && p.id === histMatch.productId) ||
          (p.productName || p.name || '').toLowerCase() === histMatch.productName.toLowerCase()
        );
        if (!matchedProduct) {
          matchedProduct = this.cachedProducts.find(p =>
            (p.productName || p.name || '').toLowerCase().includes(histMatch.productName.toLowerCase())
          );
        }
        if (!matchedProduct) {
          matchedProduct = { id: histMatch.productId, name: histMatch.productName, price: histMatch.price, isiKarton: 15, sizeGrams: 500 };
        }
        historyPricing = histMatch;
        console.log(`[AUTONOMOUS PO]   🎯 History match: "${cleanProd}" → ${histMatch.productName} (Harga: Rp ${histMatch.price.toLocaleString('id-ID')}, Invoice #${histMatch.invoiceNo})`);
      }
    }

    // PRIORITAS 2: Cocokkan dengan AI Knowledge Rules
    if (!matchedProduct) {
      const prodRules = this.cachedRules.filter(r => r.type === 'product_alias');
      for (const r of prodRules) {
        let from = (r.keyword || r.from || '').toLowerCase().trim();
        from = from.replace(/\bberes\b/g, 'brs').replace(/\bberas\b/g, 'brs');
        if (from && (cleanProd === from || cleanProd.includes(from) || isFuzzyWordMatch(cleanProd, from))) {
          if (r.targetId) {
            const p = this.cachedProducts.find(prod => prod.id === r.targetId);
            if (p) { matchedProduct = p; break; }
          }
          const toNorm = (r.mappedValue || r.to || '').toLowerCase().trim().replace(/[^a-z0-9]/g, '');
          const p = this.cachedProducts.find(prod => {
            const pn = (prod.productName || prod.name || '').toLowerCase().replace(/[^a-z0-9]/g, '');
            return pn === toNorm || pn.includes(toNorm) || toNorm.includes(pn);
          });
          if (p) { matchedProduct = p; break; }
        }
      }
    }

    // PRIORITAS 3: Fuzzy match ke master produk
    if (!matchedProduct) {
      const prepProd = cleanProd.replace(/\b(\d+)\s*(gr|gram|g|kg)\b/gi, '$1 $2');
      const words = prepProd.split(/\s+/).filter(w => w.length >= 2 || /^\d+$/.test(w));
      if (words.length > 0) {
        const queryCategories = extractProductCategories(prepProd);
        let bestProduct = null;
        let maxScore = 0;
        for (const p of this.cachedProducts) {
          const pName = (p.productName || p.name || '').toLowerCase();
          if (hasCategoryConflict(queryCategories, extractProductCategories(pName))) {
            continue;
          }
          const pWords = pName.replace(/[^a-z0-9\s]/g, ' ').split(/\s+/);
          let score = 0;
          for (const w of words) {
            if (pWords.includes(w)) {
              score += 10;
            } else if (pWords.some(pw => isFuzzyWordMatch(w, pw))) {
              score += 8;
            } else if (pName.includes(w)) {
              score += 2;
            }
          }
          // Prioritaskan produk induk/reguler jika skor sama (misal BRS MERAH 24 500G lebih diutamakan daripada BRS MERAH 8 115 G jika tidak ada angka 8/115)
          if (pName.includes('115') && !prepProd.includes('115') && !prepProd.includes('8')) {
            score -= 20; // Jangan pilih 115g jika chat tidak minta 115g atau 8
          }
          if (score > maxScore) { maxScore = score; bestProduct = p; }
        }
        if (bestProduct && maxScore >= 12) {
          matchedProduct = bestProduct;
        }
      }
    }

    if (!matchedProduct) return null;

    // UPGRADE: Jika belum ada history pricing, cek variant family + fallback scan transaksi
    if (!historyPricing && customerHistory.length > 0) {
      // Cek exact match di history by productId/name
      const directHist = customerHistory.find(h =>
        (h.productId && h.productId === matchedProduct.id) ||
        (h.productName || '').toLowerCase() === (matchedProduct.productName || matchedProduct.name || '').toLowerCase()
      );
      if (directHist && directHist.price > 0) {
        historyPricing = directHist;
      } else {
        // Cek variant family (24 vs 24S)
        const familyMatch = this.findFamilyVariantInHistory(matchedProduct, customerHistory);
        if (familyMatch) {
          historyPricing = familyMatch;
          // Switch ke product varian yang customer biasa beli
          const variantProd = this.cachedProducts.find(p =>
            (familyMatch.productId && p.id === familyMatch.productId) ||
            (p.productName || p.name || '').toLowerCase() === familyMatch.productName.toLowerCase()
          );
          if (variantProd) {
            matchedProduct = variantProd;
            console.log(`[AUTONOMOUS PO]   🔄 Variant switch: → ${familyMatch.productName} (sesuai kebiasaan customer)`);
          }
        }
      }
    }

    // UPGRADE: Fallback scan transaksi terakhir jika masih tidak ada history pricing
    if (!historyPricing) {
      try {
        const fallbackPricing = await this.firebaseAdapter.getLastCustomerProductPricing(
          customer.customerName,
          matchedProduct.id || '',
          customer.id,
          matchedProduct.productName || matchedProduct.name
        );
        if (fallbackPricing) {
          historyPricing = fallbackPricing;
          // Kalau product name berbeda (variant), switch
          const histPName = (fallbackPricing.productName || '').trim();
          if (histPName && histPName.toLowerCase() !== (matchedProduct.productName || matchedProduct.name || '').toLowerCase()) {
            const variantProd = this.cachedProducts.find(p =>
              (p.productName || p.name || '').toLowerCase() === histPName.toLowerCase()
            );
            if (variantProd) {
              matchedProduct = variantProd;
              console.log(`[AUTONOMOUS PO]   🔄 Fallback variant switch: → ${histPName}`);
            }
          }
          console.log(`[AUTONOMOUS PO]   💰 Fallback pricing: Rp ${fallbackPricing.price.toLocaleString('id-ID')} (Invoice #${fallbackPricing.invoiceNo})`);
        }
      } catch (err) {
        console.warn(`[AUTONOMOUS PO]   ⚠️ Fallback pricing error: ${err.message}`);
      }
    }

    const item = this.buildTransactionItem(matchedProduct, qtyInput, qtyUnit, historyPricing);
    // Simpan qtyInput karton untuk bonus calculation
    if (qtyUnit === 'karton') item._qtyInputKarton = qtyInput;
    return item;
  }

  async processAutonomousPo(chatDocId, chatPayload, options = {}) {
    let didAcquireClaim = Boolean(options?.alreadyClaimed);
    try {
      // 0. CEK ULANG status chat & klaim atomik autoClaimUntil (anti duplikat antara Flutter Web/HP vs Termux)
      const chatDoc = await this.firebaseAdapter.getChatDocument(chatDocId);
      if (chatDoc && (chatDoc.status === 'processed' || chatDoc.status === 'dismissed')) {
        console.log(`[AUTONOMOUS PO] ⏭️ Chat ${chatDocId} sudah berstatus ${chatDoc.status} (Invoice #${chatDoc.createdInvoiceNo || '?'}). SKIP duplikat.`);
        return null;
      }

      // 1. Jangan proses jika quoted reply / revisi (harus melalui verifikasi kasir)
      if (chatPayload.isQuotedReply) {
        console.log(`[AUTONOMOUS PO] ℹ️ Chat adalah QUOTED_REPLY (Revisi/Balasan). Dibiarkan pending untuk review kasir.`);
        return null;
      }

      // 1b. ROLE GUARD: Hanya kontak KANTOR (OFFICE) yang boleh diproses menjadi Auto-PO otomatis
      if (this.roleChecker) {
        const senderRole = this.roleChecker(chatPayload.senderPhone, chatPayload.senderJid || chatPayload.remoteJid);
        if (senderRole !== 'OFFICE') {
          console.log(`[AUTONOMOUS PO BLOCKED] 🛡️ Pengirim ${chatPayload.senderName} (+${chatPayload.senderPhone}) berstatus [${senderRole}] (Umum). Auto-PO dibatalkan.`);
          return null;
        }
      }

      if (!didAcquireClaim && chatDocId && typeof this.firebaseAdapter?.claimChatForAutoPo === 'function') {
        const claimed = await this.firebaseAdapter.claimChatForAutoPo(chatDocId, 60000);
        if (!claimed) {
          console.log(`[AUTONOMOUS PO CLAIM SKIP] ⏭️ Chat ${chatDocId} sudah diklaim atau diproses perangkat lain. SKIP duplikat.`);
          return null;
        }
        didAcquireClaim = true;
      }

      console.log(`[AUTONOMOUS PO] 🤖 Memulai analisis otonom pesanan dari ${chatPayload.senderName} (+${chatPayload.senderPhone})...`);
      const parsed = await this.parseOrderChat(
        chatPayload.messageText,
        chatPayload.senderPhone,
        chatPayload.senderName
      );

      if (!parsed || parsed.items.length === 0) {
        console.log(`[AUTONOMOUS PO] ⏳ Format pesanan belum lengkap atau butuh verifikasi manual. Chat dikembalikan ke pending.`);
        if (didAcquireClaim && chatDocId && typeof this.firebaseAdapter?.releaseAutoPoClaim === 'function') {
          await this.firebaseAdapter.releaseAutoPoClaim(chatDocId, 'pending');
        }
        if (this.notificationDispatcher) {
          this.notificationDispatcher.sendReviewNeededAlert({
            senderName: chatPayload.senderName,
            reason: 'Format pesanan belum lengkap / produk tidak cocok',
            rawChat: chatPayload.messageText
          });
        }
        return null;
      }

      console.log(`[AUTONOMOUS PO] 🎯 Pelanggan: ${parsed.customer.customerName} (${parsed.customer.aliasName || '-'}), ${parsed.items.length} item barang, Grand Total: Rp ${parsed.grandTotal.toLocaleString('id-ID')}`);

      // 2. CEK LAGI sebelum create (double check anti race condition)
      const chatDocRecheck = await this.firebaseAdapter.getChatDocument(chatDocId);
      if (chatDocRecheck && chatDocRecheck.status === 'processed') {
        console.log(`[AUTONOMOUS PO] ⏭️ Chat ${chatDocId} sudah diproses saat parsing. SKIP.`);
        return null;
      }

      // 2b. DEDUPLICATION GUARD (Rentang 12 - 24 Jam):
      // Cegah pembuatan faktur ganda jika customer yang sama memesan barang & kuantiti yang identik persis dalam 24 jam
      const duplicateTr = await this.firebaseAdapter.findRecentDuplicateTransaction(
        parsed.customer.id,
        parsed.customer.customerName || parsed.customer.aliasName,
        parsed.items,
        24 // Window 24 jam (1 hari operasional)
      );

      if (duplicateTr) {
        console.log(`[AUTONOMOUS PO DEDUP] 🛡️⚠️ Terdeteksi pesanan kembar identik untuk ${parsed.customer.customerName} (Invoice #${duplicateTr.invoiceNo} dibuat ${duplicateTr.diffHours} jam lalu). Auto-PO baru DIBATALKAN untuk mencegah duplikasi faktur.`);

        if (chatDocId) {
          await this.firebaseAdapter.markChatAsDuplicate(
            chatDocId,
            duplicateTr.invoiceNo,
            `Pesanan kembar identik dengan Faktur #${duplicateTr.invoiceNo} (${duplicateTr.diffHours} jam lalu)`
          );
        }

        // Kirim konfirmasi informatif ke WhatsApp agar pengirim tahu pesanannya sudah masuk di faktur sebelumnya
        if (this.wavisEngine && chatPayload.senderJid) {
          try {
            const senderGreeting = chatPayload.senderName || 'Kak';
            const dedupReply = `🤖 *[L-W.A.V.I.S: NOTIFIKASI PESANAN]*\n` +
              `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n` +
              `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
              `Halo ${senderGreeting}! 👋\n\n` +
              `Pesanan ini identik dengan pesanan yang sudah tercatat sebelumnya di *Faktur #${duplicateTr.invoiceNo}* (${duplicateTr.diffHours} jam lalu).\n\n` +
              `✅ *Faktur #${duplicateTr.invoiceNo}* sudah aman di antrean kasir kami dan tidak dibuatkan faktur dobel ya. Terima kasih! 🙏😊`;
            await this.wavisEngine.sendReply(chatPayload.senderJid, dedupReply, null, chatPayload.senderPhone);
            if (chatDocId) {
              await this.firebaseAdapter.updateChatDocument(chatDocId, { isReplySent: true });
            }
          } catch (replyErr) {
            console.warn('[DEDUP REPLY WARN]', replyErr.message);
          }
        }

        return null;
      }

      // 3. Generate Nomor Faktur resmi via transaction
      const invoiceNo = await this.firebaseAdapter.getNextInvoiceNo();
      if (!invoiceNo) {
        throw new Error('Gagal menghasilkan nomor faktur transaksi');
      }

      // 4. Simpan Transaksi baru ke Firestore (Status: PENDING)
      const now = new Date();
      const transactionDoc = {
        invoiceNo: String(invoiceNo),
        customerId: parsed.customer.id || '',
        customerName: parsed.customer.customerName || '',
        aliasName: parsed.customer.aliasName || '',
        date: now,
        deliveryDate: null,
        city: parsed.customer.city || 'SEMARANG',
        province: parsed.customer.province || 'JAWA TENGAH',
        country: 'INDONESIA',
        items: parsed.items,
        grandTotal: parsed.grandTotal,
        note: parsed.bonusNote || '',
        status: 'PENDING',
        statusTransfer: parsed.grandTotal <= 0 ? 'PAID' : 'UNPAID',
        transferDate: null,
        createdBy: 'AI Auto-PO Termux Gateway',
        createdAt: now,
        sourceInvoices: [],
        lampiranInvoiceNo: '',
        isLampiran: false
      };

      await this.firebaseAdapter.saveTransaction(invoiceNo, transactionDoc);

      // Tentukan apakah Termux akan langsung mengirim konfirmasi WA agar isReplySent langsung dikunci atomik bersama markChatAsProcessed
      const remoteJid = chatPayload ? (chatPayload.senderJid || chatPayload.remoteJid) : '';
      const phone = chatPayload ? (chatPayload.senderPhone || '') : '';
      const isInteractive = this.isInteractiveChecker ? this.isInteractiveChecker(phone, remoteJid) : true;
      const isOffice = this.roleChecker ? (this.roleChecker(phone, remoteJid) === 'OFFICE') : true;
      const willSendWaReply = Boolean(this.wavisEngine && chatPayload && isInteractive && isOffice && remoteJid);

      // 5. Update dokumen incoming_po_chats menjadi processed (beserta isReplySent: true jika langsung dikirim di sini agar listener tidak kirim ganda)
      if (chatDocId) {
        if (willSendWaReply && typeof this.replyClaimer === 'function') {
          this.replyClaimer(chatDocId);
        }
        await this.firebaseAdapter.markChatAsProcessed(
          chatDocId,
          invoiceNo,
          willSendWaReply ? { isReplySent: true } : {}
        );
      }

      console.log(`[AUTONOMOUS PO SUCCESS] 🚀🎉 FAKTUR #${invoiceNo} (${parsed.customer.customerName}) BERHASIL DIBUAT DARI TERMUX! Grand Total: Rp ${parsed.grandTotal.toLocaleString('id-ID')}`);

      // NOTIFIKASI TAHAP 2: PO BERHASIL DIBUAT (RINCIAN LENGKAP VIA FCM KE HP)
      if (this.notificationDispatcher) {
        this.notificationDispatcher.sendPoSuccessAlert({
          invoiceNo: String(invoiceNo),
          customerName: parsed.customer.customerName,
          items: parsed.items,
          grandTotal: parsed.grandTotal
        });
      }

      // BALASAN INTERAKTIF L-W.A.V.I.S (TAHAP 3) - HANYA untuk kontak KANTOR (OFFICE) dengan Interactive ON
      if (this.wavisEngine && chatPayload) {
        if (willSendWaReply) {
          try {
            console.log(`[L-W.A.V.I.S AUTO-REPLY] 🤖 Menyusun konfirmasi faktur #${invoiceNo} untuk ${parsed.customer.customerName}...`);
            const replyText = this.wavisEngine.formatPoConfirmation({
              invoiceNo: String(invoiceNo),
              customerName: parsed.customer.customerName,
              aliasName: parsed.customer.aliasName,
              city: parsed.customer.city,
              province: parsed.customer.province,
              date: now,
              status: 'PENDING',
              statusTransfer: parsed.grandTotal <= 0 ? 'PAID' : 'UNPAID',
              items: parsed.items,
              grandTotal: parsed.grandTotal,
              note: parsed.bonusNote || ''
            }, chatPayload.senderName || 'Kak');

            const sent = await this.wavisEngine.sendReply(remoteJid, replyText, chatPayload.rawMessage || null, phone);
            if (!sent && chatDocId) {
              await this.firebaseAdapter.updateChatDocument(chatDocId, { isReplySent: false });
            }
          } catch (replyErr) {
            console.warn('[L-W.A.V.I.S REPLY WARNING]', replyErr.message);
            if (chatDocId) {
              await this.firebaseAdapter.updateChatDocument(chatDocId, { isReplySent: false }).catch(() => {});
            }
          }
        } else {
          console.log(`[L-W.A.V.I.S SILENT] 🤫 Nomor ${phone} memiliki status Interactive OFF. Tidak mengirim balasan WA.`);
        }
      }
      return {
        success: true,
        invoiceNo: String(invoiceNo),
        customerName: parsed.customer.customerName,
        grandTotal: parsed.grandTotal
      };
    } catch (err) {
      console.error('[AUTONOMOUS PO ERROR]', err.message);
      if (didAcquireClaim && chatDocId && typeof this.firebaseAdapter?.releaseAutoPoClaim === 'function') {
        await this.firebaseAdapter.releaseAutoPoClaim(chatDocId, 'pending');
      }
      return null;
    }
  }

  /**
   * Ekstrak kuantiti, satuan, dan teks produk bersih dari satu baris order.
   */
  _parseQtyAndProductText(rawItemText) {
    let lower = String(rawItemText || '').toLowerCase();
    lower = lower.replace(/\b(\d+)\s*(gr|gram|g|kg)\b/gi, '$1 $2');

    const qtyMatch = lower.match(/(?:^|\s|\.\.\.)\b(\d+(?:[.,]\d+)?)\s*(k|ktn|krton|krtn|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)\b/i);
    let qtyInput = 0;
    let qtyUnit = 'karton';
    let qtyTokenText = '';
    if (qtyMatch) {
      qtyInput = parseFloat(qtyMatch[1].replace(',', '.'));
      qtyTokenText = qtyMatch[0].trim();
      const u = qtyMatch[2].toLowerCase();
      if (['k', 'ktn', 'krton', 'krtn', 'krt', 'karton', 'dus', 'box'].includes(u)) {
        qtyUnit = 'karton';
      } else if (['pack', 'pak', 'pcs', 'pc'].includes(u)) {
        qtyUnit = 'pcs';
      } else if (['bal', 'ball'].includes(u)) {
        qtyUnit = 'ball';
      } else if (['roll', 'rol'].includes(u)) {
        qtyUnit = 'roll';
      }
    } else {
      const endMatch = lower.match(/(?:\.\.\.|\s+)(\d+)\s*$/);
      if (endMatch) {
        qtyInput = parseFloat(endMatch[1]);
        qtyUnit = qtyInput > 50 ? 'pcs' : 'karton';
        qtyTokenText = endMatch[1];
      }
    }

    if (qtyInput <= 0) return null;

    let cleanProd = lower
      .replace(/(?:^|\s|\.\.\.)\b(\d+(?:[.,]\d+)?)\s*(k|ktn|krton|krtn|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)\b/gi, ' ')
      .replace(/^[0-9]+[.)]\s*/, '')
      .replace(/(?:\.\.\.|\s+)\d+\s*$/, '')
      .replace(/\.\.\..*$/, '')
      .replace(/[^a-zA-Z0-9\s]/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();

    cleanProd = cleanProd
      .replace(/\bberes\b/g, 'brs')
      .replace(/\bberas\b/g, 'brs')
      .replace(/\bbratwust\b/g, 'bratwurst')
      .replace(/^(tambah|tmbh|revisi)\s+/i, '')
      .replace(/^(fiva|fv)\s+/i, '')
      .trim();

    if (cleanProd.length < 2 || !/[a-zA-Z]/.test(cleanProd)) return null;
    return { qtyInput, qtyUnit, qtyTokenText, cleanProd };
  }

  /**
   * Key varian kanonik dari nama produk master untuk mengelompokkan pilihan (lintas semua kategori).
   */
  _getCanonicalVariantInfo(productName) {
    const p = String(productName || '').toLowerCase();
    const cats = extractProductCategories(p);
    const category = cats.size > 0 ? Array.from(cats)[0] : 'other';
    const hasSapi = /\bsapi\b/.test(p);
    const hasAyam = /\bayam\b/.test(p);
    const protein = hasSapi ? 'sapi' : (hasAyam ? 'ayam' : '');

    if (category === 'rollade') {
      if (/\bstiker\b/.test(p)) return { key: `${protein}_stiker`, keyword: 'stiker 1:36', label: productName };
      if (/\broll\b/.test(p)) return { key: `${protein}_roll_400`, keyword: 'roll', label: productName };
      if (/\b1000\b/.test(p)) return { key: `${protein}_1000`, keyword: '1kg', label: productName };
      if (/\b250\b/.test(p)) return { key: `${protein}_250`, keyword: '250g', label: productName };
      if (/\b215\b/.test(p)) return { key: `${protein}_215`, keyword: '215g', label: productName };
    }
    if (category === 'kornet') {
      if (/\bloyang\b/.test(p)) return { key: 'loyang_400', keyword: 'loyang', label: productName };
      if (/\bluncheon\b/.test(p)) return { key: 'luncheon_400', keyword: 'luncheon', label: productName };
      if (/\b1000\b/.test(p)) return { key: '1000', keyword: '1kg', label: productName };
      if (/\b250\b/.test(p)) return { key: '250', keyword: '250g', label: productName };
    }
    if (category === 'bratwurst') {
      if (/\bori\b/.test(p)) return { key: `${protein}_ori`, keyword: 'ori', label: productName };
      if (/\bmini\b/.test(p)) return { key: `${protein}_mini`, keyword: 'mini', label: productName };
    }
    if (category === 'bakso') {
      if (/\b1000\b/.test(p)) return { key: `${protein}_1000`, keyword: '1kg', label: productName };
      if (/\b250\b/.test(p)) return { key: `${protein}_250`, keyword: '250g', label: productName };
    }
    if (category === 'brs') {
      if (/\bmerah\b/.test(p)) {
        if (/\b115\b|\b8\b/.test(p)) return { key: 'merah_115', keyword: 'merah 115g', label: productName };
        return { key: 'merah_24', keyword: 'merah', label: productName };
      }
      if (/\b24s?\b/.test(p)) return { key: 'coklat_24', keyword: '24', label: productName };
      if (/\b13s?\b/.test(p)) return { key: 'coklat_13', keyword: '13', label: productName };
      if (/\b7s?\b/.test(p)) return { key: 'coklat_7', keyword: '7', label: productName };
    }
    if (category === 'sosis' || category === 'cocktail') {
      if (/\bcocktail\b/.test(p)) return { key: 'cocktail_250', keyword: 'cocktail', label: productName };
      if (hasSapi) return { key: 'sapi_250', keyword: 'sapi', label: productName };
      if (hasAyam) return { key: 'ayam_250', keyword: 'ayam', label: productName };
    }
    return { key: p.replace(/[^a-z0-9]/g, '_'), keyword: p, label: productName };
  }

  /**
   * Cek apakah suatu baris item PO memiliki varian ambigu di katalog atau riwayat customer.
   * Berlaku dinamis untuk semua kategori produk (Rollade, Kornet, Bratwurst, Bakso, Beres, Sosis).
   */
  _checkLineAmbiguity(line, qtyInfo, customerHistory = []) {
    const cleanProd = qtyInfo.cleanProd;
    const cats = extractProductCategories(cleanProd);
    if (cats.size === 0) return null;
    const category = Array.from(cats)[0];

    // 1. Hormati Kamus AI (product_alias) jika sudah ada aturan eksplisit yang cocok
    const prodRules = (this.cachedRules || []).filter(r => r.type === 'product_alias');
    for (const r of prodRules) {
      let from = (r.keyword || r.from || '').toLowerCase().trim();
      from = from.replace(/\bberes\b/g, 'brs').replace(/\bberas\b/g, 'brs');
      if (!from) continue;
      const fromTokens = from.split(/\s+/).filter(w => w.length >= 2 || /^\d+$/.test(w));
      const cleanTokens = cleanProd.split(/\s+/);
      const exactMatch = cleanProd === from;
      const multiTokenMatch = fromTokens.length >= 2 && fromTokens.every(t => cleanTokens.includes(t) || cleanTokens.some(ct => isFuzzyWordMatch(t, ct)));
      if (exactMatch || multiTokenMatch) {
        return null; // Sudah dikunci Kamus AI -> tidak ambigu
      }
    }

    const qTokens = cleanProd.split(/\s+/);
    const hasSapi = qTokens.some(t => ['sapi', 'sp', 'spai', 'saip', 'sapii'].includes(t));
    const hasAyam = qTokens.some(t => ['ayam', 'ay', 'aym', 'aaym', 'ayma', 'ayamm', 'yaam'].includes(t));
    const queryProtein = hasSapi ? 'sapi' : (hasAyam ? 'ayam' : '');

    // 2. Cek apakah kata kunci varian spesifik SUDAH disebutkan dalam baris chat
    const hasRoll = qTokens.some(t => t === 'roll' || t === 'rol') || qtyInfo.qtyUnit === 'roll';
    const has1000 = /\b(1000|1kg|1\s*kg|mbg)\b/i.test(cleanProd);
    const has250 = /\b250\b/i.test(cleanProd);
    const has215 = /\b215\b/i.test(cleanProd);
    const has400 = /\b400\b/i.test(cleanProd);
    const hasPolos = /\bpolos\b/i.test(cleanProd);
    const hasStiker = /\bstiker\b/i.test(cleanProd);
    const hasLoyang = /\b(loyang|lyg)\b/i.test(cleanProd);
    const hasLuncheon = /\bluncheon\b/i.test(cleanProd);
    const hasOri = /\b(ori|original)\b/i.test(cleanProd);
    const hasMini = /\bmini\b/i.test(cleanProd);
    const hasCountSize = qTokens.some(t => /^(24s?|13s?|7s?)$/i.test(t));
    const hasMerah = qTokens.includes('merah');
    const hasCocktail = qTokens.some(t => ['cocktail', 'coktail', 'coctail', 'cooktail'].includes(t));

    if (category === 'rollade') {
      if (queryProtein && (hasRoll || has1000 || has250 || has215 || has400 || hasPolos || hasStiker)) {
        return null;
      }
    } else if (category === 'kornet') {
      if (hasLoyang || hasLuncheon || has250 || has1000 || has400) {
        return null;
      }
    } else if (category === 'bratwurst') {
      if (queryProtein && (hasOri || hasMini)) {
        return null;
      }
    } else if (category === 'bakso') {
      if (queryProtein && (has250 || has1000)) {
        return null;
      }
    } else if (category === 'brs') {
      // "Beres merah" atau "Beres 24/13/7" sudah jelas (tier 24 vs 24S ditangani riwayat/default)
      if (hasMerah || hasCountSize) {
        return null;
      }
    } else if (category === 'sosis') {
      if (hasSapi || hasAyam || hasCocktail) {
        return null;
      }
    } else {
      return null;
    }

    // 3. Kumpulkan kandidat unik dari riwayat customer + katalog master (38 produk)
    const matchesCategoryAndProtein = (pNameLower) => {
      const pCats = extractProductCategories(pNameLower);
      if (!pCats.has(category)) {
        if (!(category === 'sosis' && pCats.has('cocktail'))) return false;
      }
      if (queryProtein === 'sapi' && !/\bsapi\b/.test(pNameLower)) return false;
      if (queryProtein === 'ayam' && !/\bayam\b/.test(pNameLower)) return false;
      return true;
    };

    const isSecondaryPackagingDuplicate = (pNameLower) => {
      if (/\b2\s+(?:400|500)\b/.test(pNameLower) || /\b2\s*400g\b/.test(pNameLower)) return true;
      if (/\bstiker\b/.test(pNameLower) && !hasStiker) return true;
      if (/\b115\b/.test(pNameLower) && !/\b(115|8)\b/.test(cleanProd)) return true;
      return false;
    };

    // 3a. Cek riwayat customer untuk kategori + protein ini
    const histMap = new Map();
    for (const h of (customerHistory || [])) {
      const hName = String(h.productName || '');
      const hLower = hName.toLowerCase();
      if (!matchesCategoryAndProtein(hLower)) continue;
      const vInfo = this._getCanonicalVariantInfo(hName);
      if (vInfo.key.includes('stiker') && !hasStiker) continue;
      if (vInfo.key === 'merah_115' && !/\b(115|8)\b/.test(cleanProd)) continue;
      const existing = histMap.get(vInfo.key);
      const count = Number(h.purchaseCount) || 1;
      if (!existing || count > existing.purchaseCount || (count === existing.purchaseCount && !/\b2\s*400/.test(hLower))) {
        histMap.set(vInfo.key, {
          key: vInfo.key,
          keyword: vInfo.keyword,
          productName: /\b2\s*400/.test(hLower) ? hName.replace(/\b2\s+400\s*G\b/i, '400 G') : hName,
          purchaseCount: count,
          fromHistory: true
        });
      }
    }

    // Anti-cerewet: jika customer HANYA punya 1 varian di riwayatnya untuk produk & protein ini -> pakai langsung!
    if (histMap.size === 1) {
      return null;
    }

    let options = [];
    if (histMap.size >= 2) {
      options = Array.from(histMap.values()).sort((a, b) => b.purchaseCount - a.purchaseCount);
    } else {
      // Customer belum punya riwayat di kategori ini -> cek master catalog
      const catMap = new Map();
      for (const p of (this.cachedProducts || [])) {
        const pName = String(p.productName || p.name || '');
        const pLower = pName.toLowerCase();
        if (!matchesCategoryAndProtein(pLower)) continue;
        if (isSecondaryPackagingDuplicate(pLower)) continue;
        const vInfo = this._getCanonicalVariantInfo(pName);
        const existing = catMap.get(vInfo.key);
        if (!existing || (pLower.includes('mbg') && !existing.productName.toLowerCase().includes('mbg'))) {
          catMap.set(vInfo.key, {
            key: vInfo.key,
            keyword: vInfo.keyword,
            productName: pName,
            purchaseCount: 0,
            fromHistory: false
          });
        }
      }
      if (catMap.size < 2) {
        return null;
      }
      options = Array.from(catMap.values()).slice(0, 4);
    }

    return {
      originalLine: line,
      cleanProd,
      category,
      protein: queryProtein,
      qtyInput: qtyInfo.qtyInput,
      qtyUnit: qtyInfo.qtyUnit,
      options
    };
  }

  /**
   * Analisis PO sebelum eksekusi otomatis: deteksi item ambigu di semua kategori produk.
   */
  async detectAmbiguousOrderItems(rawChat, senderPhone = '', pushName = '', options = {}) {
    if (!options.skipRefresh) {
      await this.refreshCacheIfNeeded();
    }
    const text = String(rawChat || '').trim();
    if (!text) return { customer: null, customerName: '', ambiguousItems: [] };

    const customer = options.customer || this.resolveCustomer(text, senderPhone, pushName);
    let customerHistory = Array.isArray(options.customerHistory) ? options.customerHistory : [];
    if (customer && customerHistory.length === 0 && !options.skipHistoryFetch) {
      try {
        customerHistory = await this.firebaseAdapter.getCustomerProductMemory(
          customer.id,
          customer.customerName,
          customer.aliasName
        );
      } catch (_) {}
    }

    const lines = text.split('\n').map(l => l.trim()).filter(Boolean);
    const ambiguousItems = [];
    let activeCategoryPrefix = '';
    const categoryHeaderRegex = /^(?:(?:fiva|fv)\s+)?(beres|beras|brs|sosis|kornet|rolade|rollade|nugget|baso|bakso|bratwurst|bratwust|cocktail)\s*:?\s*$/i;
    const otherCategoryRegex = /\b(beres|beras|brs|sosis|kornet|rolade|rollade|nugget|baso|bakso|bratwurst|bratwust|cocktail|tempura|siomay|otak|scallop|miniku|kaki\s*naga|burger|patty|dimsum)\b/i;

    for (let idx = 0; idx < lines.length; idx++) {
      const line = lines[idx];
      const lower = line.toLowerCase();
      if (lower.startsWith('krm') || lower.startsWith('kirim') || lower.startsWith('kirimkan') ||
          lower.startsWith('pengiriman') || lower.startsWith('salam') || lower.startsWith('pagi') ||
          lower.startsWith('siang') || lower.startsWith('catatan') || lower.startsWith('note') ||
          lower.startsWith('nb:') || lower.startsWith('jadwal') || lower.startsWith('titip') ||
          lower.startsWith('masuk erp') || lower.startsWith('faktur') ||
          lower.startsWith('fax') || lower.startsWith('tel') || lower.startsWith('phone') ||
          lower.startsWith('hp') || lower.startsWith('wa') || lower.startsWith('alamat') ||
          lower.startsWith('kepada') || lower.startsWith('no invoice') || lower.startsWith('tgl') ||
          lower.startsWith('tanggal') || lower.startsWith('nama barang') || lower.startsWith('subtotal') ||
          lower.startsWith('sub total') || lower.startsWith('grand total') || lower.startsWith('total rp') ||
          lower.startsWith('diterima') || lower.startsWith('hormat kami') || lower.startsWith('po ')) {
        continue;
      }
      if (customer && customer.aliasName && lower.includes(customer.aliasName.toLowerCase())) continue;
      if (customer && customer.customerName && lower.includes(customer.customerName.toLowerCase())) continue;

      if (!/\d/.test(line)) {
        const catMatch = line.trim().match(categoryHeaderRegex);
        if (catMatch) {
          activeCategoryPrefix = catMatch[1] || '';
          continue;
        }
        if (line.trim().endsWith(':')) continue;
      }

      let effectiveLine = line;
      if (activeCategoryPrefix) {
        if (otherCategoryRegex.test(lower) && !lower.includes(activeCategoryPrefix.toLowerCase())) {
          activeCategoryPrefix = '';
        } else if (!lower.includes(activeCategoryPrefix.toLowerCase())) {
          effectiveLine = `${activeCategoryPrefix} ${line.trim()}`;
        }
      }

      const qtyInfo = this._parseQtyAndProductText(effectiveLine);
      if (!qtyInfo) continue;

      const amb = this._checkLineAmbiguity(line, qtyInfo, customerHistory);
      if (amb) {
        amb.lineIndex = idx;
        ambiguousItems.push(amb);
      }
    }

    const custLabel = customer
      ? (customer.aliasName ? `${customer.aliasName} (${customer.customerName})` : customer.customerName)
      : 'Pelanggan terkait';

    return {
      customer,
      customerName: custLabel,
      ambiguousItems
    };
  }

  /**
   * Susun pesan pertanyaan klarifikasi singkat & jelas ke pengirim WhatsApp.
   */
  formatClarificationQuestion(customerName, ambiguousItems, senderName = 'Pak Joko') {
    const first = ambiguousItems[0];
    const exampleKeywords = Array.from(new Set(first.options.map(o => o.keyword))).slice(0, 2);
    const sameKeywordHint = ambiguousItems.length > 1
      ? `• Ketik *semua ${exampleKeywords[0] || 'roll'}* (jika semuanya sama)\n`
      : '';
    const multiExample = ambiguousItems.length > 1
      ? `• Atau per nomor: *1. ${exampleKeywords[0] || 'roll'}, 2. ${exampleKeywords[1] || exampleKeywords[0] || '1kg'}*`
      : `• Cukup balas singkat: *${exampleKeywords[0] || 'roll'}* atau *${exampleKeywords[1] || '1kg'}*`;

    let msg = `🤖 *[L-W.A.V.I.S: BUTUH KLARIFIKASI VARIAN]*\n` +
      `_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
      `Halo ${senderName}! Pesanan untuk *${customerName}* belum langsung dibuatkan faktur karena ada item yang masih memiliki beberapa varian:\n\n`;

    ambiguousItems.forEach((item, idx) => {
      const optList = item.options
        .map(o => `*${o.keyword}* (${o.productName}${o.fromHistory ? ` - ${o.purchaseCount}x` : ''})`)
        .join(' atau ');
      msg += `${idx + 1}️⃣ *"${item.originalLine}"*\n   Maksudnya: ${optList}?\n\n`;
    });

    msg += `💬 *Cara balas cepat:*\n${sameKeywordHint}${multiExample}\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
      `Setelah dibalas, W.A.V.I.S otomatis memproses fakturnya seketika! 🙏😊`;
    return msg;
  }

  /**
   * Terapkan jawaban klarifikasi user ke teks PO awal sehingga item menjadi tidak ambigu.
   */
  applyClarificationReply(originalChatText, replyText, ambiguousItems = []) {
    const rawReply = String(replyText || '').trim();
    const lowerReply = rawReply.toLowerCase();
    if (!rawReply || !Array.isArray(ambiguousItems) || ambiguousItems.length === 0) {
      return { resolvedCount: 0, totalAmbiguous: ambiguousItems?.length || 0, clarifiedText: originalChatText };
    }

    const matchOptionByReplyFragment = (fragment, item) => {
      const frag = fragment.toLowerCase().replace(/[^a-z0-9\s:]/g, ' ').replace(/\s+/g, ' ').trim();
      if (!frag) return null;
      for (const opt of (item.options || [])) {
        const kw = String(opt.keyword || '').toLowerCase();
        if (kw && (frag === kw || frag.includes(kw))) {
          return opt;
        }
        if (kw === 'roll' && /\b(roll|rol|400)\b/.test(frag)) return opt;
        if ((kw === '1kg' || kw === '1000g') && /\b(1\s*kg|1kg|1000\s*g?r?|polos|mbg)\b/.test(frag)) return opt;
        if (kw === '250g' && /\b250\b/.test(frag)) return opt;
        if (kw === '215g' && /\b215\b/.test(frag)) return opt;
        if (kw === 'ori' && /\b(ori|original)\b/.test(frag)) return opt;
        if (kw === 'mini' && /\bmini\b/.test(frag)) return opt;
        if (kw === 'loyang' && /\b(loyang|lyg)\b/.test(frag)) return opt;
        if (kw === 'luncheon' && /\bluncheon\b/.test(frag)) return opt;
        if (kw === 'merah' && /\bmerah\b/.test(frag)) return opt;
        if ((kw === '24' || kw === '13' || kw === '7') && new RegExp(`\\b${kw}s?\\b`).test(frag)) return opt;
      }
      if (/\b(roll|rol|1\s*kg|1kg|1000|250|215|400|polos|ori|mini|loyang|luncheon|merah|coklat|24s?|13s?|7s?)\b/.test(frag)) {
        return { keyword: frag, productName: '' };
      }
      return null;
    };

    const injectQualifierIntoLine = (origLine, qualifierToken) => {
      const cleanToken = String(qualifierToken || '').trim();
      if (!cleanToken) return origLine;
      const qtySuffixRegex = /((?:\.\.\.|\s+)\d+(?:[.,]\d+)?\s*(?:k|ktn|krton|krtn|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol)?\s*)$/i;
      if (qtySuffixRegex.test(origLine)) {
        return origLine.replace(qtySuffixRegex, ` ${cleanToken}$1`).replace(/\s+/g, ' ').trim();
      }
      return `${origLine} ${cleanToken}`.replace(/\s+/g, ' ').trim();
    };

    const lines = String(originalChatText || '').split('\n');
    const perItemAssignments = new Map();

    // Cek pola bernomor: "1. roll, 2. 1kg" atau multi-baris "1. roll\n2. 1kg"
    const numberedRegex = /(?:^|[\n,;])\s*(\d+)\s*[.):\-]\s*([^\n,;]+)/g;
    let m;
    while ((m = numberedRegex.exec(rawReply)) !== null) {
      const itemNum = parseInt(m[1], 10);
      const frag = m[2].trim();
      if (itemNum >= 1 && itemNum <= ambiguousItems.length) {
        const targetItem = ambiguousItems[itemNum - 1];
        const chosen = matchOptionByReplyFragment(frag, targetItem);
        if (chosen) {
          perItemAssignments.set(itemNum - 1, chosen);
        }
      }
    }

    // Jika tidak pakai penomoran, cek apakah jawaban tunggal / "semua ..." berlaku untuk semua item
    if (perItemAssignments.size === 0) {
      const cleanedSingle = lowerReply
        .replace(/\b(semuanya|semua|sama|aja|saja|yg|yang|maksudnya|pakai|pake|pilih|iya|ya|ok|oke)\b/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();

      if (cleanedSingle.length > 0) {
        for (let i = 0; i < ambiguousItems.length; i++) {
          const chosen = matchOptionByReplyFragment(cleanedSingle, ambiguousItems[i]);
          if (chosen) {
            perItemAssignments.set(i, chosen);
          }
        }
      }
    }

    if (perItemAssignments.size === 0) {
      return { resolvedCount: 0, totalAmbiguous: ambiguousItems.length, clarifiedText: originalChatText };
    }

    for (const [idx, chosen] of perItemAssignments.entries()) {
      const item = ambiguousItems[idx];
      let targetLineIdx = item.lineIndex;
      if (targetLineIdx === undefined || lines[targetLineIdx] === undefined || lines[targetLineIdx].trim() !== item.originalLine.trim()) {
        targetLineIdx = lines.findIndex(l => l.trim() === item.originalLine.trim());
      }
      if (targetLineIdx >= 0) {
        const kwToken = chosen.keyword === '1kg' ? '1000g' : (chosen.keyword || '');
        lines[targetLineIdx] = injectQualifierIntoLine(lines[targetLineIdx], kwToken);
      }
    }

    return {
      resolvedCount: perItemAssignments.size,
      totalAmbiguous: ambiguousItems.length,
      clarifiedText: lines.join('\n')
    };
  }
}

module.exports = AutonomousPoProcessor;
