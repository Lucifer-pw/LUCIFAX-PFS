require('dotenv').config();

// Filter console.error dari libsignal agar frame sinkronisasi Bad MAC multi-device tidak mencemari terminal
const _originalConsoleError = console.error;
console.error = function (...args) {
  const combined = args.map(a => (a?.stack || a?.message || String(a || ''))).join(' ');
  if (
    combined.includes('Bad MAC') ||
    combined.includes('Failed to decrypt message with any known session') ||
    combined.includes('SessionError: No matching sessions found') ||
    combined.includes('No matching sessions found for message') ||
    combined.includes('Over 2000 messages into the future') ||
    combined.includes('messages into the future') ||
    combined.includes('MessageCounterError') ||
    combined.includes('Session error:SessionError') ||
    combined.includes('SessionError')
  ) {
    if (
      combined.includes('messages into the future') ||
      combined.includes('Over 2000') ||
      combined.includes('Bad MAC') ||
      combined.includes('Failed to decrypt message with any known session') ||
      combined.includes('MessageCounterError') ||
      combined.includes('No matching sessions found')
    ) {
      if (!global._lastSignalNotice || Date.now() - global._lastSignalNotice > 10000) {
        global._lastSignalNotice = Date.now();
        console.log(`[SIGNAL DECRYPT NOTICE] ⚠️ ${combined.split('\n')[0].slice(0, 140)}`);
      }
    }
    return; // Abaikan stack trace panjang libsignal (JANGAN hapus session-*.json agar kontak @lid tidak macet stubType=2)
  }
  _originalConsoleError.apply(console, args);
};

const GATEWAY_VERSION = '3.3.426'; // v3.3.426 - Deteksi kontekstual pelanggan singkatan 2 huruf (Piutang LG / LG FROZEN FOOD WONOSOBO) & memori follow-up pertanyaan 5 menit
const express = require('express');
const cors = require('cors');
const qrcode = require('qrcode');
const pino = require('pino');
const path = require('path');
const fs = require('fs');
const os = require('os');
const crypto = require('crypto');
const {
  default: makeWASocket,
  useMultiFileAuthState,
  DisconnectReason,
  fetchLatestBaileysVersion,
  downloadMediaMessage,
  makeCacheableSignalKeyStore
} = require('@whiskeysockets/baileys');

const ocrEngine = require('./ocr-engine');
const bankSlipParser = require('./bank-slip-parser');
const onnxVisualMatcher = require('./onnx-visual-matcher');

const firebaseAdapter = require('./firebase-adapter');
const { NotificationDispatcher, NOTIF_VERSION } = require('./notification-dispatcher');
const notificationDispatcher = new NotificationDispatcher(firebaseAdapter);
const AutonomousPoProcessor = require('./autonomous-po-processor');
const autoPoProcessor = new AutonomousPoProcessor(firebaseAdapter, notificationDispatcher);
const WavisInteractiveEngine = require('./wavis-interactive-engine');
const WavisPdfGenerator = require('./wavis-pdf-generator');
const wavisEngine = new WavisInteractiveEngine(firebaseAdapter, autoPoProcessor);
wavisEngine.setSocketGetter(() => currentSock);
autoPoProcessor.setWavisEngine(wavisEngine);
if (firebaseAdapter && typeof firebaseAdapter.setNotificationDispatcher === 'function') {
  firebaseAdapter.setNotificationDispatcher(notificationDispatcher);
}

const app = express();
const HOST = process.env.HOST || '127.0.0.1';
const PORT = process.env.PORT || 7419;
const AUTH_DIR = path.join(__dirname, 'auth_info_baileys');

// Token acak per sesi di memori (atau override via GATEWAY_API_TOKEN di .env)
const LOCAL_API_TOKEN = (process.env.GATEWAY_API_TOKEN && process.env.GATEWAY_API_TOKEN.trim())
  ? process.env.GATEWAY_API_TOKEN.trim()
  : crypto.randomBytes(32).toString('hex');

const _authFailures = new Map();
const AUTH_WINDOW_MS = 60 * 1000;
const AUTH_MAX_FAILURES = 10;

function requireLocalApiToken(req, res, next) {
  const clientKey = req.ip || 'local';
  const now = Date.now();
  const rec = _authFailures.get(clientKey);
  if (rec && now - rec.firstAttempt < AUTH_WINDOW_MS && rec.count >= AUTH_MAX_FAILURES) {
    return res.status(429).json({ success: false, error: 'Terlalu banyak percobaan token gagal. Coba lagi nanti.' });
  }

  const provided = req.get('x-gateway-token') || '';
  const expectedBuf = Buffer.from(LOCAL_API_TOKEN, 'utf8');
  const providedBuf = Buffer.from(provided, 'utf8');
  const isValid = providedBuf.length === expectedBuf.length && crypto.timingSafeEqual(providedBuf, expectedBuf);

  if (!isValid) {
    if (!rec || now - rec.firstAttempt >= AUTH_WINDOW_MS) {
      _authFailures.set(clientKey, { count: 1, firstAttempt: now });
    } else {
      rec.count += 1;
    }
    return res.status(401).json({ success: false, error: 'Unauthorized: Token lokal tidak valid atau tidak disertakan.' });
  }

  _authFailures.delete(clientKey);
  return next();
}

// Auto-Heal Corrupted Signal Sessions (Over 2000 messages into the future)
// Membersihkan file session-*.json yang macet tanpa menghapus creds.json (tidak perlu scan QR ulang)
let _isCleaningCorruptedSessions = false;
let _lastSessionCleanupTime = 0;
function cleanupCorruptedSessions(force = false, reason = 'AUTO-HEAL') {
  const now = Date.now();
  if (_isCleaningCorruptedSessions || (!force && (now - _lastSessionCleanupTime < 30000))) return;
  _isCleaningCorruptedSessions = true;
  _lastSessionCleanupTime = now;
  try {
    if (fs.existsSync(AUTH_DIR)) {
      const files = fs.readdirSync(AUTH_DIR);
      let cleaned = 0;
      for (const file of files) {
        if (file.startsWith('session-') && file.endsWith('.json')) {
          try {
            fs.unlinkSync(path.join(AUTH_DIR, file));
            cleaned++;
          } catch (_) {}
        }
      }
      if (cleaned > 0) {
        console.log(`[L-W.A.V.I.S ${reason}] Berhasil mereset ${cleaned} file session-*.json lama (creds.json tetap aman, tidak perlu scan QR ulang).`);
      }
    }
  } catch (err) {
    // Abaikan error background
  } finally {
    _isCleaningCorruptedSessions = false;
  }
}

app.use(cors({
  origin: (origin, callback) => {
    if (!origin || /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/i.test(origin)) {
      return callback(null, true);
    }
    return callback(new Error('Origin tidak diizinkan oleh kebijakan CORS lokal WA Gateway'));
  },
  methods: ['GET', 'POST'],
  allowedHeaders: ['Content-Type', 'x-gateway-token']
}));
app.use(express.json({ limit: '15mb' }));

// Device Identification & Multi-Device Preemption
let lastClaimTime = Date.now();
const INSTANCE_ID = `inst_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`;
function detectDeviceName() {
  if (process.env.DEVICE_NAME && process.env.DEVICE_NAME.trim()) {
    return process.env.DEVICE_NAME.trim();
  }
  const hostname = os.hostname() || '';
  const isAndroid = process.platform === 'android' || !!process.env.TERMUX_VERSION || fs.existsSync('/data/data/com.termux');
  const isWindows = process.platform === 'win32';

  if (isWindows) {
    if (hostname.toUpperCase().includes('REDMI')) {
      return `💻 Laptop Lenovo (${hostname})`;
    }
    return `💻 Laptop Kasir (${hostname || 'Windows'})`;
  }
  if (isAndroid) {
    try {
      const { execSync } = require('child_process');
      const model = execSync('getprop ro.product.model', { encoding: 'utf8', timeout: 500 }).trim();
      const brand = execSync('getprop ro.product.brand', { encoding: 'utf8', timeout: 500 }).trim();
      if (model || brand) {
        let name = brand ? brand.toUpperCase() : 'ANDROID';
        if (model && !name.includes(model.toUpperCase())) name += ` ${model}`;
        return `📱 HP ${name}`;
      }
    } catch (_) {}

    if (hostname && hostname !== 'localhost') {
      return `📱 HP Android (${hostname})`;
    }
    return '📱 HP Android (Termux)';
  }
  return `🖥️ Server (${hostname || process.platform})`;
}
const DEVICE_NAME = detectDeviceName();
let isStandby = false;
let heartbeatTimer = null;

function getDeviceDetails() {
  const isAndroid = process.platform === 'android' || !!process.env.TERMUX_VERSION || fs.existsSync('/data/data/com.termux');
  const isWindows = process.platform === 'win32';

  let brand = '';
  let model = '';
  let androidVer = '';
  let battery = '';
  let batteryStatus = '';

  if (isAndroid) {
    try {
      const { execSync } = require('child_process');
      brand = execSync('getprop ro.product.brand', { encoding: 'utf8', timeout: 500 }).trim();
      model = execSync('getprop ro.product.model', { encoding: 'utf8', timeout: 500 }).trim();
      androidVer = execSync('getprop ro.build.version.release', { encoding: 'utf8', timeout: 500 }).trim();
    } catch (_) {}

    try {
      if (fs.existsSync('/sys/class/power_supply/battery/capacity')) {
        battery = fs.readFileSync('/sys/class/power_supply/battery/capacity', 'utf8').trim() + '%';
      }
      if (fs.existsSync('/sys/class/power_supply/battery/status')) {
        batteryStatus = fs.readFileSync('/sys/class/power_supply/battery/status', 'utf8').trim();
      }
    } catch (_) {}
  }

  const totalRamGb = (os.totalmem() / (1024 * 1024 * 1024)).toFixed(1);
  const freeRamGb = (os.freemem() / (1024 * 1024 * 1024)).toFixed(1);

  let fullModelName = '';
  if (isAndroid) {
    const b = (brand || '').toUpperCase();
    const m = model || '';
    if (b && m) {
      fullModelName = b === m.split(' ')[0].toUpperCase() ? m : `${b} ${m}`;
    } else {
      fullModelName = b || m || 'Android Device';
    }
  } else if (isWindows) {
    fullModelName = `Laptop (${os.hostname() || 'Windows PC'})`;
  } else {
    fullModelName = os.hostname() || process.platform;
  }

  let localIp = '127.0.0.1';
  try {
    const interfaces = os.networkInterfaces();
    for (const name of Object.keys(interfaces)) {
      for (const iface of interfaces[name]) {
        if (iface.family === 'IPv4' && !iface.internal) {
          localIp = iface.address;
          break;
        }
      }
      if (localIp !== '127.0.0.1') break;
    }
  } catch (_) {}

  return {
    gatewayVersion: GATEWAY_VERSION,
    brand: brand ? brand.toUpperCase() : (isWindows ? 'PC/Laptop' : 'Android'),
    model: model || (isWindows ? os.hostname() : 'Termux'),
    fullModelName: fullModelName.trim(),
    osVersion: isAndroid ? (androidVer ? `Android ${androidVer}` : 'Android (Termux)') : `${os.type()} ${os.release()}`,
    ramInfo: `${freeRamGb} GB free / ${totalRamGb} GB`,
    batteryInfo: battery ? `${battery}${batteryStatus ? ` (${batteryStatus})` : ''}` : null,
    hostname: os.hostname() || '',
    localIp: localIp,
    platform: process.platform,
    nodeVersion: process.version
  };
}

console.log(`[DEVICE IDENTIFIER] Perangkat: ${DEVICE_NAME} (ID: ${INSTANCE_ID})`);

// Claim master upfront so any older running device on another phone yields immediately
firebaseAdapter.claimMaster(INSTANCE_ID, DEVICE_NAME, process.platform).catch(() => {});

// Global process error handlers to prevent unexpected crashes & handle Bad MAC gracefully
process.on('uncaughtException', (err) => {
  const msg = err?.message || String(err || '');
  if (msg.includes('Bad MAC') || err?.stack?.includes('Bad MAC')) {
    console.warn('[E2EE NOTICE] ℹ️ Terdeteksi frame sinkronisasi multi-perangkat tertaut (Bad MAC diabaikan secara aman).');
    return;
  }
  console.error('[GATEWAY PROCESS EXCEPTION]', msg);
});
process.on('unhandledRejection', (reason) => {
  const msg = reason?.message || String(reason || '');
  if (msg.includes('Bad MAC') || reason?.stack?.includes('Bad MAC')) {
    console.warn('[E2EE NOTICE] ℹ️ Terdeteksi frame sinkronisasi multi-perangkat tertaut (Bad MAC diabaikan secara aman).');
    return;
  }
  console.error('[GATEWAY UNHANDLED REJECTION]', msg);
  if (reason?.stack) {
    console.error('[REJECTION STACK]', reason.stack.split('\n').slice(0, 5).join('\n'));
  }
});

// Singleton State Management
let currentSock = null;
let currentQrDataUrl = null;
let gatewayStatus = 'DISCONNECTED'; // 'CONNECTING', 'QR_READY', 'CONNECTED', 'DISCONNECTED'
let connectedUser = null;
let recentChats = [];
let isConnecting = false;
let reconnectTimer = null;
let lastGatewayConnectedAt = 0; // Waktu koneksi Baileys saat ini untuk mendeteksi pesan sebelum koneksi

// Continuous Cluster Node Heartbeat (runs every 50s to optimize Firestore writes & stay within free tier)
setInterval(async () => {
  try {
    const curStatus = isStandby ? 'STANDBY' : gatewayStatus;
    const curDetails = getDeviceDetails();
    const hbRes = await firebaseAdapter.sendHeartbeat(
      INSTANCE_ID,
      curDetails.fullModelName || DEVICE_NAME,
      process.platform,
      curDetails,
      curStatus
    );
    if (hbRes && hbRes.preemptedBy && typeof handleMasterSnapshot === 'function') {
      await handleMasterSnapshot(hbRes.preemptedBy);
    }
  } catch (_) {}
}, 50000);

// Dynamic Whitelist Settings & WhatsApp LID Resolution
let strictWhitelistOnly = true;
let whitelistNumbers = new Set(
  (process.env.TARGET_PHONE_NUMBERS || '')
    .split(',')
    .map(s => s.trim().replace(/\D/g, ''))
    .filter(Boolean)
);
let whitelistContactsList = []; // [{ name: 'ROGUE', phone: '6287789733632' }]
let whitelistLids = new Set(); // Set of LID digits e.g. '33668835856433'
let disabledNumbers = new Set(); // Set of numbers turned OFF in settings
let disabledLids = new Set(); // Set of WhatsApp LIDs belonging to OFF numbers
let lidToPhoneMap = new Map(); // '33668835856433' -> '6287789733632'
let phoneToLidMap = new Map(); // '6287789733632' -> '33668835856433'
const LID_CACHE_PATH = path.join(__dirname, 'lid-cache.json');
let _lidSaveTimer = null;

function recordLidMapping(lidDigits, phoneDigits) {
  const cleanLid = (lidDigits || '').toString().split('@')[0].split(':')[0].replace(/\D/g, '');
  const cleanP = cleanPhone(phoneDigits);
  if (!cleanLid || !cleanP || cleanP.length < 7) return false;
  const changed = lidToPhoneMap.get(cleanLid) !== cleanP || phoneToLidMap.get(cleanP) !== cleanLid;
  lidToPhoneMap.set(cleanLid, cleanP);
  phoneToLidMap.set(cleanP, cleanLid);
  if (Array.from(whitelistNumbers).some(wn => cleanPhone(wn) === cleanP || cleanP.endsWith(cleanPhone(wn)) || cleanPhone(wn).endsWith(cleanP))) {
    if (!disabledNumbers.has(cleanP)) {
      whitelistLids.add(cleanLid);
    }
  }
  return changed;
}

function saveLidCacheToDisk() {
  if (_lidSaveTimer) clearTimeout(_lidSaveTimer);
  _lidSaveTimer = setTimeout(() => {
    try {
      const payload = {
        updatedAt: new Date().toISOString(),
        lidToPhone: Object.fromEntries(lidToPhoneMap.entries()),
      };
      fs.writeFileSync(LID_CACHE_PATH, JSON.stringify(payload, null, 2), 'utf8');
    } catch (_) {}
  }, 300);
}

function loadLidCacheFromDisk() {
  let loadedCount = 0;
  try {
    if (fs.existsSync(LID_CACHE_PATH)) {
      const raw = JSON.parse(fs.readFileSync(LID_CACHE_PATH, 'utf8'));
      const mapObj = raw?.lidToPhone || raw || {};
      for (const [lid, phone] of Object.entries(mapObj)) {
        if (recordLidMapping(lid, phone)) loadedCount++;
      }
    }
  } catch (_) {}

  // Baca juga file lid-mapping-* bawaan Baileys v7 di auth_info_baileys
  try {
    if (fs.existsSync(AUTH_DIR)) {
      const files = fs.readdirSync(AUTH_DIR);
      for (const f of files) {
        if (!f.startsWith('lid-mapping-') || !f.endsWith('.json')) continue;
        try {
          const val = JSON.parse(fs.readFileSync(path.join(AUTH_DIR, f), 'utf8'));
          const valDigits = (val || '').toString().replace(/\D/g, '');
          if (!valDigits) continue;
          if (f.endsWith('_reverse.json')) {
            const lidDigits = f.slice('lid-mapping-'.length, -'_reverse.json'.length).replace(/\D/g, '');
            if (recordLidMapping(lidDigits, valDigits)) loadedCount++;
          } else {
            const phoneDigits = f.slice('lid-mapping-'.length, -'.json'.length).replace(/\D/g, '');
            if (recordLidMapping(valDigits, phoneDigits)) loadedCount++;
          }
        } catch (_) {}
      }
    }
  } catch (_) {}

  if (loadedCount > 0) {
    console.log(`[LID CACHE] 💾 Memuat ${lidToPhoneMap.size} pemetaan WhatsApp LID ↔ Nomor HP dari cache & auth_info_baileys.`);
  }
}

loadLidCacheFromDisk();
let autoPoEnabled = false;
let autoSettleTransferSlips = true; // Opsi B (100% Otomatis Penuh) default true
let interactiveNumbers = new Set(); // Set of numbers allowed to receive L-W.A.V.I.S interactive replies
let officeNumbers = new Set(); // Set of numbers with OFFICE role (Tim Internal PFS)
let generalNumbers = new Set(); // Set of numbers with GENERAL role (Orang Luar / Umum)

function getContactRole(senderPhone, rawJidDigits) {
  if (!senderPhone && !rawJidDigits) return 'GENERAL';
  const p = cleanPhone(senderPhone);
  if (p) {
    // 1. PRIORITAS KANTOR: Tim Internal PT PFS dicek pertama kali
    if (Array.from(officeNumbers).some(it => p.endsWith(it) || it.endsWith(p) || p === it)) {
      return 'OFFICE';
    }
    // 2. Jika tidak ada di daftar kantor, periksa apakah ada di daftar Umum
    if (Array.from(generalNumbers).some(it => p.endsWith(it) || it.endsWith(p) || p === it)) {
      return 'GENERAL';
    }
  }

  // 3. Fallback via pemetaan WhatsApp Privacy LID (membersihkan @lid atau @s.whatsapp.net)
  const cleanLid = rawJidDigits ? rawJidDigits.toString().split('@')[0].split(':')[0].replace(/\D/g, '') : '';
  if (cleanLid && lidToPhoneMap.has(cleanLid)) {
    const mappedPhone = cleanPhone(lidToPhoneMap.get(cleanLid));
    if (mappedPhone) {
      if (Array.from(officeNumbers).some(it => mappedPhone.endsWith(it) || it.endsWith(mappedPhone) || mappedPhone === it)) {
        return 'OFFICE';
      }
      if (Array.from(generalNumbers).some(it => mappedPhone.endsWith(it) || it.endsWith(mappedPhone) || mappedPhone === it)) {
        return 'GENERAL';
      }
    }
  }
  // Fail-safe: jika tidak teridentifikasi sebagai OFFICE, WAJIB diperlakukan sebagai GENERAL (bukan Admin)
  return 'GENERAL';
}

function isInteractiveAllowed(senderPhone, rawJidDigits) {
  if (!senderPhone && !rawJidDigits) return false;
  const p = cleanPhone(senderPhone);
  if (p && Array.from(interactiveNumbers).some(it => p.endsWith(it) || it.endsWith(p) || p === it)) {
    return true;
  }
  const cleanLid = rawJidDigits ? rawJidDigits.toString().split('@')[0].split(':')[0].replace(/\D/g, '') : '';
  if (cleanLid && lidToPhoneMap.has(cleanLid)) {
    const mappedPhone = cleanPhone(lidToPhoneMap.get(cleanLid));
    if (mappedPhone && Array.from(interactiveNumbers).some(it => mappedPhone.endsWith(it) || it.endsWith(mappedPhone) || mappedPhone === it)) {
      return true;
    }
  }
  return false;
}
autoPoProcessor.setIsInteractiveChecker((phone, jid) => isInteractiveAllowed(phone, jid));
autoPoProcessor.setRoleChecker((phone, jid) => getContactRole(phone, jid));
const generalGreetingCooldown = new Map();

// Memori follow-up klarifikasi interaktif (TTL 5 menit) jika bot baru bertanya nama toko/produk/faktur
const pendingInteractivePromptMap = new Map();
const INTERACTIVE_PROMPT_TTL_MS = 5 * 60 * 1000;

function getPendingInteractiveKey(phone, jid) {
  const cp = cleanPhone(phone);
  if (cp && cp.length >= 7) return cp;
  return String(jid || '').trim();
}

function recordPendingInteractivePromptIfNeeded(phone, jid, intent, replyText, originalText) {
  const key = getPendingInteractiveKey(phone, jid);
  if (!key || !replyText) return;
  const needsFollowUp = /mohon sebutkan nama (?:toko|pelanggan|produk)|silakan sebutkan nomor faktur/i.test(String(replyText));
  if (needsFollowUp) {
    pendingInteractivePromptMap.set(key, {
      intent,
      originalText: String(originalText || '').trim(),
      askedAt: Date.now(),
    });
  } else {
    pendingInteractivePromptMap.delete(key);
  }
}

function resolveFollowUpInteractivePrompt(phone, jid, rawText) {
  const key = getPendingInteractiveKey(phone, jid);
  if (!key) return null;
  const pending = pendingInteractivePromptMap.get(key);
  if (!pending) return null;
  if (Date.now() - pending.askedAt > INTERACTIVE_PROMPT_TTL_MS) {
    pendingInteractivePromptMap.delete(key);
    return null;
  }
  const cleanFollowUp = String(rawText || '').trim();
  if (!cleanFollowUp || cleanFollowUp.length > 120) return null;
  pendingInteractivePromptMap.delete(key);

  const prefixByIntent = {
    QUERY_RECEIVABLES: 'piutang',
    SEND_PDF_RECEIVABLES: 'pdf piutang',
    QUERY_STOCK: 'stok',
    QUERY_INVOICE: 'faktur',
    SEND_PDF_INVOICE: 'pdf',
    LIST_OPEN_POS: 'list po',
  };
  const prefix = prefixByIntent[pending.intent];
  const mergedText = pending.intent === 'LIST_MONTHLY_INVOICES'
    ? `${pending.originalText} ${cleanFollowUp}`.trim()
    : `${prefix || pending.originalText} ${cleanFollowUp}`.trim();

  return { intent: pending.intent, mergedText };
}

// Konteks chat keluar Admin terakhir per kontak (maks 12 jam) untuk membantu pencocokan bukti transfer polos
const recentOutgoingContextMap = new Map();
const OUTGOING_CTX_TTL_MS = 12 * 60 * 60 * 1000;

function recordOutgoingContext(remoteJid, phone, text, tsMs = Date.now()) {
  const cleanTxt = String(text || '').trim();
  if (!cleanTxt || cleanTxt.length < 3) return;
  // Jangan rekam balasan otomatis bot L-W.A.V.I.S sendiri atau screenshot terminal
  if (cleanTxt.startsWith('🤖 *[') || _looksLikeScreenshot(cleanTxt.toLowerCase())) return;
  const keys = [];
  if (remoteJid) keys.push(String(remoteJid).trim());
  const cp = cleanPhone(phone);
  if (cp && cp.length >= 7) keys.push(cp);
  const now = Date.now();
  for (const k of keys) {
    const prev = (recentOutgoingContextMap.get(k) || []).filter(item => (now - item.ts) <= OUTGOING_CTX_TTL_MS);
    prev.push({ text: cleanTxt.slice(0, 400), ts: tsMs || now });
    if (prev.length > 4) prev.shift();
    recentOutgoingContextMap.set(k, prev);
  }
}

function getOutgoingContextHint(remoteJid, phone) {
  const now = Date.now();
  const seen = new Set();
  const texts = [];
  const keys = [];
  if (remoteJid) keys.push(String(remoteJid).trim());
  const cp = cleanPhone(phone);
  if (cp && cp.length >= 7) keys.push(cp);
  for (const k of keys) {
    const items = (recentOutgoingContextMap.get(k) || []).filter(item => (now - item.ts) <= OUTGOING_CTX_TTL_MS);
    for (const it of items) {
      if (!seen.has(it.text)) {
        seen.add(it.text);
        texts.push(it.text);
      }
    }
  }
  return texts.join(' ');
}

async function sendTransferPaymentConfirmationIfOffice({
  invoiceNo,
  invoiceNos = null,
  amount = 0,
  bank = 'TRANSFER',
  isPartial = false,
  remaining = 0,
  senderJid = '',
  senderPhone = '',
  senderName = 'Kak'
} = {}) {
  try {
    if (isStandby || gatewayStatus !== 'CONNECTED' || !currentSock) return false;
    if (!invoiceNo && (!Array.isArray(invoiceNos) || invoiceNos.length === 0)) return false;
    if (senderJid && String(senderJid).endsWith('@g.us')) return false;

    const cleanP = cleanPhone(senderPhone);
    const role = getContactRole(cleanP, senderJid);
    const allowed = isInteractiveAllowed(cleanP, senderJid);
    if (role !== 'OFFICE' || !allowed) {
      console.log(`[TRANSFER WA CONFIRM SKIP] Pengirim ${senderName} (+${cleanP || senderJid}) bukan OFFICE/Interactive (Role: ${role}, Allowed: ${allowed}).`);
      return false;
    }

    let targetJid = senderJid;
    if (!targetJid && cleanP) {
      targetJid = phoneToLidMap.has(cleanP)
        ? `${phoneToLidMap.get(cleanP)}@lid`
        : `${cleanP}@s.whatsapp.net`;
    }
    if (!targetJid) return false;

    const replyText = await wavisEngine.buildPaymentConfirmationMessage({
      invoiceNo,
      invoiceNos,
      amount,
      bank,
      isPartial,
      remaining,
      senderName: senderName || 'Kak'
    });
    if (!replyText) return false;

    const sent = await wavisEngine.sendReply(targetJid, replyText, null, cleanP);
    if (sent) {
      console.log(`[TRANSFER WA CONFIRM] ✅ Konfirmasi Faktur #${invoiceNo} + info sisa piutang terkirim ke ${senderName} (${targetJid})!`);
    }
    return sent;
  } catch (err) {
    console.warn('[TRANSFER WA CONFIRM ERROR]', err.message);
    return false;
  }
}

// Processed message IDs to prevent duplicates across restarts and history sync
const processedMessageIds = new Set();

// Seed recent message IDs from Firestore on startup
if (firebaseAdapter && typeof firebaseAdapter.loadRecentMessageIds === 'function') {
  firebaseAdapter.loadRecentMessageIds().then(ids => {
    ids.forEach(id => processedMessageIds.add(id));
    if (ids.size > 0) {
      console.log(`[CACHE INIT] Memuat ${ids.size} ID pesan terakhir untuk mencegah duplikasi.`);
    }
  }).catch(() => {});
}

// Sinkronisasi realtime ID pesan dari klaster (perangkat lain yang sedang/pernah aktif)
if (firebaseAdapter && typeof firebaseAdapter.listenToRecentMessageIds === 'function') {
  firebaseAdapter.listenToRecentMessageIds(ids => {
    ids.forEach(id => processedMessageIds.add(id));
  });
}

// Dynamic Message Buffering / Debounce per Sender (Tahap 1: Gabung Chat Otomatis)
// Combines separate bubble messages from the same sender within 30s (max 1m) into 1 full order
const pendingMessageBuffers = new Map();
const DEBOUNCE_WAIT_MS = 30000; // 30 detik jeda tunggu pesan lanjutan
const MAX_BUFFER_HOLD_MS = 60000; // 60 detik (1 menit) batas maksimal tunggu

// In-memory cache for recent raw messages to support Baileys getMessage / retry requests
const rawMessageCache = new Map();
const MAX_RAW_CACHE_SIZE = 1000;

function storeRawMessage(jid, id, message) {
  if (!id || !message) return;
  const key = `${jid}_${id}`;
  if (rawMessageCache.size >= MAX_RAW_CACHE_SIZE) {
    const firstKey = rawMessageCache.keys().next().value;
    rawMessageCache.delete(firstKey);
  }
  rawMessageCache.set(key, message);
}
wavisEngine.setRawMessageStore(storeRawMessage);

// Helper: Deteksi apakah teks adalah laporan selisih, rekap nota jualan, atau perhitungan biaya operasional (bukan PO baru)
function _looksLikeNonPoReportOrCalc(t) {
  if (!t) return false;
  if (/\b(selisih|yang dibayar|yg dibayar|harusnya|ongkos bongkar|biaya bongkar|nota nota|rekap nota|nota jualan|total jualan|jadi total semua)\b/i.test(t)) {
    console.log('[NON-PO FILTER] 🛡️ Terdeteksi kata kunci laporan selisih/nota/biaya. Diabaikan sebagai bukan PO.');
    return true;
  }
  if (/\d[\d.,]*\s*[-+%]\s*\d[\d.,]*\s*=/.test(t)) {
    console.log('[NON-PO FILTER] 🛡️ Terdeteksi rumus perhitungan diskon/penjumlahan (=). Diabaikan sebagai bukan PO.');
    return true;
  }
  // Abaikan chat operasional urutan muatan armada / rekap karton mobil box tanpa produk spesifik
  const hasLogisticsLoadingCue = /\b(mobil\s*box|adu\s*pantat|urutan\s*pengiriman|masuk\s*duluan|karton\s*kecil|karton\s*besar|total\s*karton|muat\s*duluan)\b/i.test(t);
  const hasFrozenProductCue = /\b(rolade|rollade|kornet|sosis|baso|bakso|beres|beras|brs|nugget|tempura|siomay|otak|kaki\s*naga|scallop|miniku|bratwurst|bratwust|cocktail|burger|patty|dimsum)\b/i.test(t);
  if (hasLogisticsLoadingCue && !hasFrozenProductCue) {
    console.log('[NON-PO FILTER] 🚚 Terdeteksi info muatan armada / total karton tanpa nama produk frozen food. Diabaikan sebagai bukan PO.');
    return true;
  }
  return false;
}

// Helper: Deteksi apakah teks OCR adalah screenshot terminal / log / kode program / UI Aplikasi Lucifax-PFS / Odoo ERP
// Mencegah foto screenshot terminal, Detail Invoice aplikasi, atau layar Odoo ERP diproses sebagai pesanan baru
function _looksLikeScreenshot(t) {
  const str = String(t || '').toLowerCase();
  if (!str) return false;

  // Judul layar eksklusif UI Lucifax-PFS, Master Barang, QRIS, atau Odoo ERP yang tidak pernah muncul pada chat order asli
  if (/(?:detail\s+invoice\s*#?\d+|preview\s+skim\s+barang\s+datang|kelola\s+nomor\s+whitelist|erpfivafood|stock\.quant|update\s+quantity|on\s+hand\s+quantity|available\s+quantity|total\s+master\s+barang|catatan\s+kaki\s+stok\s+fisik|riwayat\s+stok\s+fisik|kartu\s+piutang\s+toko|master\s*ba\.{2})/i.test(str) ||
      (/\bnmid\s*:/i.test(str) && /\bqris\b|\bbris\b|\bmerch/i.test(str))) {
    console.log('[SCREENSHOT FILTER] 📱 Teks terdeteksi sebagai screenshot UI aplikasi / Odoo ERP / QRIS. Diabaikan sebagai bukan pesanan.');
    return true;
  }

  const indicators = [
    '[autonomous po]', '[buffer wa', '[chat masuk]', '[firebase]',
    '[update check]', '[settings sync]', '[cache init]', '[baileys]',
    '[local ocr]', '[media]', '[lid resolved]', '[auto-learn lid]',
    '[gateway process', '[device identifier]', 'node server.js',
    'version.json', '~/wa-gateway', 'curl -o', 'curl -l',
    'npm install', 'pm2 restart', 'console.log', 'require(',
    'module.exports', 'async function', 'firebase admin sdk',
    'serviceaccountkey', 'berhasil dibuat dari termux',
    'l-w.a.v.i.s', 'lucifax-pfs gateway', 'gateway updater',
    'update tersedia', 'gateway berhasil diupdate',
    'faktur #', 'grand total: rp', 'history match:',
    'autonomous po success', 'menunggu 120 detik',
    'strict filter blocked', 'role check', 'kartu_piutang_',
    'onnx', 'notif fcm', 'bank-slip-parser', 'onnx-visual-matcher',
    // Indikator UI Aplikasi Lucifax-PFS (Web & Android/iOS)
    'detail invoice', 'status kirim', 'status bayar', 'daftar barang',
    'grandtotal karton', 'update status kirim', 'update kirim',
    'edit transaksi', 'kunci invoice', 'siapkan ke odoo',
    'cetak / print', 'download pdf', 'harga unit', 'total karton',
    'tgl invoice', 'tgl kirim', 'tgl paid', 'tgl erp',
    'master barang', 'masterba', 'total master barang', 'stok tersedia',
    'stok habis', 'mutasi stok', 'stok fisik', 'catatan kaki stok',
    'cari barang / kode', 'kode induk', 'isi karton', 'histori transaksi',
    'nmid:', 'qris',
    // Indikator UI Odoo ERP & Browser/Desktop Screenshot
    'erpfivafood', 'stock.quant', 'inventory overview', 'unit of measure',
    'on hand quantity', 'available quantity', 'physical locations',
    'partner locations', 'cv fivafood', 'fivafood and meat supply',
    'type here to search', 'ask gemini', 'view_type=list', '[produk lk]',
    'reporting configuration', 'group by', 'favorites',
  ];
  const matchCount = indicators.filter(ind => str.includes(ind)).length;
  if (matchCount >= 2) {
    console.log(`[SCREENSHOT FILTER] 🖼️ Teks terdeteksi sebagai screenshot terminal/aplikasi/Odoo (${matchCount} indikator). Diabaikan sebagai bukan pesanan.`);
    return true;
  }
  return false;
}

// Helper: Deteksi apakah teks OCR adalah daftar menu restoran / rumah makan / warung
// Mencegah foto daftar menu makanan matang (ayam bakar, nasi goreng, es teh, dll) diproses sebagai pesanan frozen food
function _looksLikeRestaurantMenu(t) {
  const indicators = [
    'daftar menu', 'menu makanan', 'menu minuman', 'porsi', 'cething',
    'lalapan', 'sambal', 'ayam bakar', 'ayam goreng', 'bakmi godog',
    'bakmi goreng', 'nasi goreng', 'wader', 'lele', 'gurami', 'bawal',
    'teh hangat', 'jeruk hangat', 'es lemon tea', 'soda gembira',
    'kopi susu', 'sekoteng', 'es batu', 'rowo jombor', 'rumah makan', 'resto',
    'ikan bakar', 'ikan goreng', 'udang goreng', 'tahu goreng', 'tempe goreng',
    'menerima pesanan untuk ultah', 'speed boat', 'perahu wisata'
  ];
  const matchCount = indicators.filter(ind => t.includes(ind)).length;
  if (matchCount >= 2) {
    console.log(`[MENU RESTO FILTER] 🍽️ Teks terdeteksi sebagai daftar menu restoran/rumah makan (${matchCount} indikator). Diabaikan sebagai bukan pesanan.`);
    return true;
  }
  return false;
}

const pendingClarificationsBySender = new Map();

function setPendingClarificationCache(senderPhone, senderJid, docObj) {
  if (!docObj || !docObj.id) return;
  const pKey = cleanPhone(senderPhone);
  if (pKey) pendingClarificationsBySender.set(pKey, docObj);
  if (senderJid) pendingClarificationsBySender.set(senderJid, docObj);
}

function clearPendingClarificationCache(senderPhone, senderJid) {
  const pKey = cleanPhone(senderPhone);
  if (pKey) pendingClarificationsBySender.delete(pKey);
  if (senderJid) pendingClarificationsBySender.delete(senderJid);
}

async function getPendingClarificationForSender(senderPhone, senderJid) {
  const pKey = cleanPhone(senderPhone);
  const now = Date.now();
  const cached = (pKey && pendingClarificationsBySender.get(pKey)) || (senderJid && pendingClarificationsBySender.get(senderJid));
  if (cached && cached.id) {
    const askedMs = cached.clarificationData?.askedAt ? new Date(cached.clarificationData.askedAt).getTime() : 0;
    if (!askedMs || (now - askedMs <= 30 * 60 * 1000)) {
      try {
        const fresh = await firebaseAdapter.getChatDocument(cached.id);
        if (fresh && fresh.status === 'awaiting_clarification') {
          return fresh;
        }
        clearPendingClarificationCache(senderPhone, senderJid);
      } catch (_) {}
    } else {
      clearPendingClarificationCache(senderPhone, senderJid);
    }
  }
  const fromDb = await firebaseAdapter.findAwaitingClarificationChat(senderPhone, senderJid);
  if (fromDb) {
    setPendingClarificationCache(senderPhone, senderJid, fromDb);
  }
  return fromDb;
}

async function flushMessageBuffer(bufferKey) {
  const buf = pendingMessageBuffers.get(bufferKey);
  if (!buf) return;
  pendingMessageBuffers.delete(bufferKey);

  if (buf.timer) {
    clearTimeout(buf.timer);
    buf.timer = null;
  }

  const combinedText = buf.texts.join('\n');
  console.log(`[BUFFER WA FLUSH] 🚀 Mengirim gabungan ${buf.texts.length} pesan dari ${buf.senderName} (+${buf.senderPhone}) ke Firestore.`);

  const isTransfer = buf.messageType === 'TRANSFER_SLIP';
  const chatPayload = {
    senderJid: buf.senderJid,
    senderPhone: buf.senderPhone,
    senderName: buf.senderName,
    messageText: combinedText,
    isOrderDetected: isTransfer ? false : buf.isOrderDetected,
    messageType: buf.messageType || (buf.isOrderDetected ? 'ORDER_PO' : 'CASUAL_CHAT'),
    hasImage: !!buf.hasImage,
    imageUrl: buf.imageUrl || null,
    transferInfo: buf.transferInfo || null,
    matchedInvoiceNo: buf.matchedInvoiceNo || (buf.transferInfo?.invoiceNo || null),
    quotedInvoiceNo: buf.quotedInvoiceNo || null,
    quotedOcrText: buf.quotedOcrText || '',
    quotedImageUrl: buf.quotedImageUrl || null,
    quotedMessageText: buf.quotedMessageText || '',
    quotedStanzaId: buf.quotedStanzaId || null,
    caption: buf.caption || '',
    rawOcrText: buf.rawOcrText || '',
    messageCount: buf.texts.length,
    messageId: buf.messageIds?.[0] || '',
    messageIds: buf.messageIds || [],
    receivedAt: buf.receivedAt || new Date()
  };

  // L-W.A.V.I.S INTERACTIVE & AMBIGUITY CHECK (sebelum save ke Firestore agar status 'awaiting_clarification' tidak diserobot Flutter!)
  const isGroupChat = (buf.senderJid && buf.senderJid.endsWith('@g.us')) || (chatPayload.senderJid && chatPayload.senderJid.endsWith('@g.us'));
  const isInteractive = !isGroupChat && isInteractiveAllowed(buf.senderPhone, buf.senderJid);

  const senderRoleAtFlush = getContactRole(buf.senderPhone, buf.senderJid);
  const isOfficeAtFlush = (senderRoleAtFlush === 'OFFICE');

  let interactiveIntent = 'UNKNOWN';
  let effectiveInteractiveText = combinedText;
  const hasPhotoInBuf = !!buf.hasImage;
  const interactiveQueryText = hasPhotoInBuf
    ? (buf.texts ? buf.texts.filter(t => !t.startsWith('[FOTO') && t.length < 180).join(' ') : '')
    : combinedText;
  if (isInteractive && !isTransfer && interactiveQueryText.trim().length > 0 && !_looksLikeScreenshot(interactiveQueryText.toLowerCase())) {
    const products = autoPoProcessor?.cachedProducts || [];
    interactiveIntent = wavisEngine.classifyIntent(interactiveQueryText, products);

    // Jika pesan bukan order & barusan W.A.V.I.S meminta klarifikasi nama toko/produk/faktur (<= 5 menit),
    // anggap balasan singkat ini sebagai jawaban lanjutan (misal: "LG FROZEN FOOD WONOSOBO" setelah "Piutang LG")
    if (
      interactiveIntent === 'UNKNOWN' &&
      isOfficeAtFlush &&
      !hasPhotoInBuf &&
      !buf.isOrderDetected
    ) {
      const followUp = resolveFollowUpInteractivePrompt(buf.senderPhone, buf.senderJid, interactiveQueryText);
      if (followUp) {
        interactiveIntent = followUp.intent;
        effectiveInteractiveText = followUp.mergedText;
        console.log(`[L-W.A.V.I.S FOLLOW-UP] 🔗 Menggabungkan balasan "${interactiveQueryText}" ke intent ${interactiveIntent} → "${effectiveInteractiveText}"`);
      }
    }

    console.log(`[L-W.A.V.I.S CLASSIFY] 🧠 Intent dari ${buf.senderName}: ${interactiveIntent}`);

    if (interactiveIntent !== 'UNKNOWN') {
      if (isOfficeAtFlush && ['GREETING_MENU', 'SMART_FALLBACK'].includes(interactiveIntent) && (buf.isOrderDetected || chatPayload.isOrderDetected)) {
        console.log(`[L-W.A.V.I.S GUARD] 🛡️ Pesan dari ${buf.senderName} mengandung pesanan (ORDER_PO), abaikan intent ${interactiveIntent} agar pesanan tidak dibajak!`);
        interactiveIntent = 'UNKNOWN';
      } else {
        chatPayload.messageType = 'INTERACTIVE_QUERY';
        chatPayload.isOrderDetected = false;
      }
    }
  }

  let clarificationResult = null;
  if (autoPoEnabled && isOfficeAtFlush && isInteractive && !isTransfer && chatPayload.messageType === 'ORDER_PO' && !chatPayload.isQuotedReply && autoPoProcessor) {
    try {
      const check = await autoPoProcessor.detectAmbiguousOrderItems(combinedText, buf.senderPhone, buf.senderName);
      if (check && Array.isArray(check.ambiguousItems) && check.ambiguousItems.length > 0) {
        clarificationResult = check;
        chatPayload.status = 'awaiting_clarification';
        chatPayload.clarificationData = {
          customerName: check.customerName,
          ambiguousItems: check.ambiguousItems,
          originalMessageText: combinedText,
          askedAt: new Date().toISOString()
        };
      }
    } catch (ambErr) {
      console.warn('[KLARIFIKASI DETECT WARN]', ambErr.message);
    }
  }

  // Non-pesanan (CASUAL_CHAT / INTERACTIVE_QUERY yang bukan TRANSFER_SLIP/ORDER_PO) langsung diarsipkan sebagai 'dismissed'
  // agar tidak tertinggal sebagai ranjau 'pending' di incoming_po_chats.
  if (!isTransfer && chatPayload.status !== 'awaiting_clarification' &&
      ['CASUAL_CHAT', 'INTERACTIVE_QUERY'].includes(chatPayload.messageType)) {
    chatPayload.status = 'dismissed';
    chatPayload.processedAt = new Date();
  }

  recentChats.unshift({
    ...chatPayload,
    receivedAt: new Date()
  });
  if (recentChats.length > 20) recentChats.pop();

  const savedId = await firebaseAdapter.saveIncomingChat(chatPayload);
  if (savedId) chatPayload.chatDocId = savedId;

  // NOTIFIKASI TAHAP 1: PESAN / FOTO MASUK (REAL-TIME FCM KE HP)
  notificationDispatcher.sendIncomingMessageAlert({
    senderName: buf.senderName,
    senderPhone: buf.senderPhone,
    messageText: combinedText,
    hasImage: !!buf.hasImage,
    isTransfer: isTransfer
  });

  if (clarificationResult && savedId) {
    console.log(`[KLARIFIKASI PO] ❓ Ditemukan ${clarificationResult.ambiguousItems.length} item ambigu untuk ${clarificationResult.customerName}. Menahan PO & mengirim pertanyaan ke ${buf.senderName}...`);
    setPendingClarificationCache(buf.senderPhone, buf.senderJid, { id: savedId, ...chatPayload });
    setTimeout(async () => {
      try {
        const qMsg = autoPoProcessor.formatClarificationQuestion(
          clarificationResult.customerName,
          clarificationResult.ambiguousItems,
          buf.senderName || 'Pak Joko'
        );
        await wavisEngine.sendReply(buf.senderJid, qMsg, null, buf.senderPhone);
      } catch (qErr) {
        console.warn('[KLARIFIKASI SEND ERROR]', qErr.message);
      }
    }, 600);
  }

  // Untuk kontak UMUM (non-KANTOR): JANGAN pernah menjalankan Auto-PO otonom!
  if (!isOfficeAtFlush && chatPayload.messageType === 'ORDER_PO') {
    console.log(`[ROLE GUARD] 🛡️ Pesan ORDER_PO dari ${buf.senderName} (+${buf.senderPhone || buf.senderJid}) ditahan karena peran [GENERAL/UMUM] (Auto-PO khusus KANTOR).`);
  }

  // Autonomous Auto-PO execution (khusus Termux saat laptop kasir mati / background & HANYA kontak KANTOR/OFFICE)
  // DELAY 2 MENIT: Beri kesempatan Flutter (web/mobile) untuk proses duluan.
  if (autoPoEnabled && isOfficeAtFlush && chatPayload.messageType === 'ORDER_PO' && !chatPayload.isQuotedReply && !clarificationResult) {
    const DELAY_MS = 2 * 60 * 1000; // 2 menit
    console.log(`[AUTONOMOUS PO] ⏱️ Menunggu ${DELAY_MS / 1000} detik sebelum proses PO otonom (memberi prioritas Flutter)...`);
    setTimeout(async () => {
      try {
        // Cek apakah Flutter sudah proses chat ini
        const chatDoc = await firebaseAdapter.getChatDocument(savedId);
        if (chatDoc && chatDoc.status === 'processed') {
          console.log(`[AUTONOMOUS PO] ⏭️ Chat ${savedId} sudah diproses oleh Flutter (Invoice #${chatDoc.createdInvoiceNo || '?'}).`);
          // Cek apakah konfirmasi L-W.A.V.I.S perlu dikirim (HANYA jika KANTOR & I: ON & belum terkirim)
          if (!chatDoc.isReplySent && isInteractiveAllowed(chatPayload.senderPhone, chatPayload.senderJid) && getContactRole(chatPayload.senderPhone, chatPayload.senderJid) === 'OFFICE') {
            try {
              const uniqueInvoices = Array.from(new Set(String(chatDoc.createdInvoiceNo || '').match(/\d+/g) || []));
              if (uniqueInvoices.length > 0) {
                const db = firebaseAdapter.db || firebaseAdapter.clientDb;
                if (db) {
                  let anySent = false;
                  for (const invNo of uniqueInvoices) {
                    let invData = null;
                    if (firebaseAdapter.mode === 'admin') {
                      const snap = await db.collection('transactions').doc(invNo).get();
                      if (snap.exists) invData = snap.data();
                    } else if (firebaseAdapter.clientSdk) {
                      const { doc, getDoc } = firebaseAdapter.clientSdk;
                      const snap = await getDoc(doc(db, 'transactions', invNo));
                      if (snap.exists()) invData = snap.data();
                    }
                    if (invData) {
                      const replyText = wavisEngine.formatPoConfirmation(invData, chatPayload.senderName || 'Kak');
                      await wavisEngine.sendReply(chatPayload.senderJid, replyText, null, chatPayload.senderPhone);
                      anySent = true;
                    }
                  }
                  if (anySent) {
                    await firebaseAdapter.updateChatDocument(savedId, { isReplySent: true });
                  }
                }
              }
            } catch (e) {
              console.warn('[WAVIS FLUTTER INVOICE CONFIRM ERROR]', e.message);
            }
          }
          return;
        }
        // Masih pending → Termux handle
        console.log(`[AUTONOMOUS PO] 🤖 Chat ${savedId} masih pending setelah ${DELAY_MS / 1000}s. Termux ambil alih proses PO...`);
        await autoPoProcessor.processAutonomousPo(savedId, chatPayload);
      } catch (err) {
        console.warn('[AUTONOMOUS PO BG ERROR]', err.message);
      }
    }, DELAY_MS);
  }

  // EKSEKUSI JAWABAN INTERAKTIF L-W.A.V.I.S
  if (isInteractive && !isTransfer) {
    const contactRole = senderRoleAtFlush;
    const isOffice = isOfficeAtFlush;

    // Jika kontak UMUM (GENERAL) dengan I: ON mengirim pesan bukan-query spesifik (misal chat order / foto / obrolan baru),
    // JANGAN proses PO maupun bocorkan menu — cukup balas sapaan umum sekali (anti-spam cooldown 2 menit).
    if (!isOffice && interactiveIntent === 'UNKNOWN') {
      const msgAgeMs = Date.now() - (buf.receivedAt ? buf.receivedAt.getTime() : Date.now());
      const lastGreetAt = generalGreetingCooldown.get(buf.senderJid) || 0;
      if (msgAgeMs <= 45000 && (Date.now() - lastGreetAt > 120000)) {
        generalGreetingCooldown.set(buf.senderJid, Date.now());
        console.log(`[ROLE CHECK] 👤 ${buf.senderName} (+${buf.senderPhone || buf.senderJid}) [GENERAL] → Kirim sapaan umum saja (Non-PO / Non-Internal).`);
        setTimeout(async () => {
          try {
            const res = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
              `Halo ${buf.senderName}! 👋\n\n` +
              `Admin / Developer saat ini sedang tidak standby di tempat.\n` +
              `Namun jangan khawatir! Selagi menunggu beliau online, pesan Anda sudah kami terima dan beliau akan membalas segera setelah aktif kembali ya! 😊`;
            await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
          } catch (err) {
            console.warn('[L-W.A.V.I.S GENERAL GREETING ERROR]', err.message);
          }
        }, 1500);
      }
      return;
    }

    if (interactiveIntent === 'UNKNOWN') {
      return;
    }

    // Anti-replay: Jangan membalas sapaan / fallback otomatis untuk pesan lama (> 45 detik lalu)
    if (['GREETING_MENU', 'SMART_FALLBACK'].includes(interactiveIntent)) {
      const msgAgeMs = Date.now() - (buf.receivedAt ? buf.receivedAt.getTime() : Date.now());
      if (msgAgeMs > 45000) {
        console.log(`[L-W.A.V.I.S DE-DUP] ⏭️ Sapaan/menu dari ${buf.senderName} diterima ${Math.round(msgAgeMs / 1000)}s lalu, lewati agar tidak dobel respon.`);
        return;
      }
    }

    console.log(`[ROLE CHECK] 👤 ${buf.senderName} (+${buf.senderPhone || buf.senderJid}) terdeteksi sebagai: [${contactRole}] [Intent: ${interactiveIntent}]`);

    // 1. FILTER PRIVASI & KEAMANAN: JIKA KONTAK BERPERAN UMUM / ORANG LUAR (NON-KANTOR)
    if (!isOffice) {
      // a) Jika mencoba tanya data perusahaan (Piutang, Stok Gudang, Faktur, List PO, Dokumen PDF, Revisi & Hapus PO) -> TOLAK SECARA SOPAN!
      if (['QUERY_RECEIVABLES', 'QUERY_STOCK', 'QUERY_INVOICE', 'LIST_MONTHLY_INVOICES', 'LIST_OPEN_POS', 'SEND_PDF_INVOICE', 'SEND_PDF_RECEIVABLES', 'SEND_PDF_STOCK', 'REVISE_PO'].includes(interactiveIntent)) {
        setTimeout(async () => {
          try {
            const res = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
              `Halo ${buf.senderName}! 👋\n\n` +
              `Mohon maaf, informasi operasional, perubahan pesanan, serta dokumen keuangan hanya dapat diakses oleh tim internal PT PFS atau langsung melalui Admin / Developer saat aktif kembali ya. Terima kasih! 🙏\n` +
              `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
              `ℹ️ Jika ada keperluan mendesak, silakan tinggalkan pesan di sini, Admin akan membalas segera setelah online. 😊`;
            await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
          } catch (err) {
            console.warn('[L-W.A.V.I.S RESTRICTED ERROR]', err.message);
          }
        }, 1000);
        return;
      }

      // b) Jika sapaan atau chat umum -> BALAS DENGAN SALAM RAMAH UMUM (TANPA BOCORKAN 5 MENU)
      // WAVIS SELALU merespon sapaan, tidak peduli admin online atau tidak
      if (['GREETING_MENU', 'SMART_FALLBACK'].includes(interactiveIntent)) {
        setTimeout(async () => {
          try {
            const res = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
              `Halo ${buf.senderName}! 👋\n\n` +
              `Admin / Developer saat ini sedang tidak standby di tempat.\n` +
              `Namun jangan khawatir! Selagi menunggu beliau online, pesan Anda sudah kami terima dan beliau akan membalas segera setelah aktif kembali ya! 😊`;
            await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
          } catch (err) {
            console.warn('[L-W.A.V.I.S GENERAL GREETING ERROR]', err.message);
          }
        }, 1500);
        return;
      }
      // Fail-safe: blokir seluruh intent lain untuk non-OFFICE
      return;
    }

    if (interactiveIntent === 'QUERY_RECEIVABLES') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handleReceivablesQueryWithImage(effectiveInteractiveText, buf.senderName);
          if (res && res.image && res.image.buffer) {
            pendingInteractivePromptMap.delete(getPendingInteractiveKey(buf.senderPhone, buf.senderJid));
            const sentImg = await wavisEngine.sendImageReply(
              buf.senderJid,
              res.image,
              res.reply,
              null,
              buf.senderPhone
            );
            if (!sentImg && res.reply) {
              await wavisEngine.sendReply(buf.senderJid, res.reply, null, buf.senderPhone);
            }
          } else if (res && res.reply) {
            recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res.reply, effectiveInteractiveText);
            await wavisEngine.sendReply(buf.senderJid, res.reply, null, buf.senderPhone);
          } else if (typeof res === 'string') {
            recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res, effectiveInteractiveText);
            await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
          }
        } catch (err) {
          console.warn('[L-W.A.V.I.S QUERY ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'QUERY_STOCK') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handleStockQueryWithImage(effectiveInteractiveText, buf.senderName);
          if (res && res.image && res.image.buffer) {
            pendingInteractivePromptMap.delete(getPendingInteractiveKey(buf.senderPhone, buf.senderJid));
            const sentImg = await wavisEngine.sendImageReply(
              buf.senderJid,
              res.image,
              res.reply,
              null,
              buf.senderPhone
            );
            if (!sentImg && res.reply) {
              await wavisEngine.sendReply(buf.senderJid, res.reply, null, buf.senderPhone);
            }
          } else if (res && res.reply) {
            recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res.reply, effectiveInteractiveText);
            await wavisEngine.sendReply(buf.senderJid, res.reply, null, buf.senderPhone);
          } else if (typeof res === 'string') {
            recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res, effectiveInteractiveText);
            await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
          }
        } catch (err) {
          console.warn('[L-W.A.V.I.S QUERY ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'QUERY_INVOICE') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handleInvoiceQuery(effectiveInteractiveText, buf.senderName);
          recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res, effectiveInteractiveText);
          await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
        } catch (err) {
          console.warn('[L-W.A.V.I.S INVOICE QUERY ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'LIST_MONTHLY_INVOICES') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handleMonthlyInvoicesQuery(effectiveInteractiveText, buf.senderName);
          recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res, effectiveInteractiveText);
          await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
        } catch (err) {
          console.warn('[L-W.A.V.I.S MONTHLY INVOICE ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'LIST_OPEN_POS') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handleOpenPoListQuery(effectiveInteractiveText, buf.senderName);
          recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res, effectiveInteractiveText);
          await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
        } catch (err) {
          console.warn('[L-W.A.V.I.S OPEN PO LIST ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'SEND_PDF_INVOICE') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handleSendPdfInvoice(effectiveInteractiveText, buf.senderName, chatPayload);
          if (res && res.document) {
            pendingInteractivePromptMap.delete(getPendingInteractiveKey(buf.senderPhone, buf.senderJid));
            await wavisEngine.sendDocumentReply(buf.senderJid, res.document, res.reply, null, buf.senderPhone);
          } else if (res && res.reply) {
            recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res.reply, effectiveInteractiveText);
            await wavisEngine.sendReply(buf.senderJid, res.reply, null, buf.senderPhone);
          }
        } catch (err) {
          console.warn('[L-W.A.V.I.S SEND PDF INVOICE ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'SEND_PDF_RECEIVABLES') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handleSendPdfReceivables(effectiveInteractiveText, buf.senderName);
          if (res && res.document) {
            pendingInteractivePromptMap.delete(getPendingInteractiveKey(buf.senderPhone, buf.senderJid));
            await wavisEngine.sendDocumentReply(buf.senderJid, res.document, res.reply, null, buf.senderPhone);
          } else if (res && res.reply) {
            recordPendingInteractivePromptIfNeeded(buf.senderPhone, buf.senderJid, interactiveIntent, res.reply, effectiveInteractiveText);
            await wavisEngine.sendReply(buf.senderJid, res.reply, null, buf.senderPhone);
          }
        } catch (err) {
          console.warn('[L-W.A.V.I.S SEND PDF RECEIVABLES ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'SEND_PDF_STOCK') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handleSendPdfStock(combinedText, buf.senderName);
          if (res && res.document) {
            await wavisEngine.sendDocumentReply(buf.senderJid, res.document, res.reply, null, buf.senderPhone);
          } else if (res && res.reply) {
            await wavisEngine.sendReply(buf.senderJid, res.reply, null, buf.senderPhone);
          }
        } catch (err) {
          console.warn('[L-W.A.V.I.S SEND PDF STOCK ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'REVISE_PO') {
      setTimeout(async () => {
        try {
          const res = await wavisEngine.handlePoRevision(chatPayload, buf.senderName);
          await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
        } catch (err) {
          console.warn('[L-W.A.V.I.S REVISION ERROR]', err.message);
        }
      }, 1000);
    } else if (interactiveIntent === 'GREETING_MENU') {
      // WAVIS SELALU merespon sapaan KANTOR, tidak peduli admin online atau tidak
      setTimeout(async () => {
        try {
          const res = wavisEngine.handleGreetingMenu(buf.senderName);
          await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
        } catch (err) {
          console.warn('[L-W.A.V.I.S GREETING ERROR]', err.message);
        }
      }, 1500);
    } else if (interactiveIntent === 'SMART_FALLBACK') {
      // WAVIS SELALU merespon fallback KANTOR, tidak peduli admin online atau tidak
      setTimeout(async () => {
        try {
          const res = wavisEngine.handleSmartFallback(combinedText, buf.senderName);
          await wavisEngine.sendReply(buf.senderJid, res, null, buf.senderPhone);
        } catch (err) {
          console.warn('[L-W.A.V.I.S FALLBACK ERROR]', err.message);
        }
      }, 1500);
    }
  }
}

async function flushAllBuffers() {
  for (const key of Array.from(pendingMessageBuffers.keys())) {
    await flushMessageBuffer(key);
  }
}

function cleanPhone(p) {
  if (!p) return '';
  let s = p.toString().replace(/\D/g, '');
  if (s.startsWith('08')) s = '628' + s.slice(2);
  return s;
}

// Function to resolve WhatsApp LIDs for all whitelisted phone numbers
async function resolveWhitelistLids() {
  if (!currentSock || gatewayStatus !== 'CONNECTED') return;
  try {
    loadLidCacheFromDisk();
    let anyNew = false;
    const phones = Array.from(whitelistNumbers);
    const unresolvedPhones = phones.filter(p => !phoneToLidMap.has(p));

    // 1. Gunakan Baileys v7 lidMapping.getLIDsForPNs (cek cache internal & USync)
    if (unresolvedPhones.length > 0 && currentSock.signalRepository?.lidMapping?.getLIDsForPNs) {
      try {
        const pnJids = unresolvedPhones.map(p => `${p}@s.whatsapp.net`);
        const pairs = await currentSock.signalRepository.lidMapping.getLIDsForPNs(pnJids);
        if (Array.isArray(pairs)) {
          for (const pair of pairs) {
            const p = cleanPhone((pair?.pn || '').split('@')[0].split(':')[0]);
            const lidClean = (pair?.lid || '').split('@')[0].split(':')[0].replace(/\D/g, '');
            if (p && lidClean) {
              if (recordLidMapping(lidClean, p)) {
                anyNew = true;
                console.log(`[LID RESOLVED] Phone +${p} terdaftar dengan WhatsApp LID ${lidClean}`);
              }
            }
          }
        }
      } catch (_) {}
    }

    // 2. Fallback via currentSock.onWhatsApp untuk nomor yang masih belum terpetakan
    for (const phone of phones) {
      if (phoneToLidMap.has(phone)) continue;
      try {
        const jid = `${phone}@s.whatsapp.net`;
        const res = await currentSock.onWhatsApp(jid);
        if (Array.isArray(res) && res.length > 0) {
          const match = res[0];
          if (match.lid) {
            const lidClean = match.lid.split('@')[0].split(':')[0].replace(/\D/g, '');
            if (lidClean && recordLidMapping(lidClean, phone)) {
              anyNew = true;
              console.log(`[LID RESOLVED] Phone +${phone} terdaftar dengan WhatsApp LID ${lidClean}`);
            }
          }
        }
      } catch (_) {
        // Individual phone lookup failure ignored
      }
    }

    if (anyNew) {
      saveLidCacheToDisk();
    }
  } catch (err) {
    console.error('[LID RESOLVE ERROR]', err?.message || err);
  }
}

// Listen to Firestore dynamic settings
firebaseAdapter.listenToSettings((settings) => {
  if (!settings) return;
  if (settings.strictWhitelistOnly !== undefined) {
    strictWhitelistOnly = settings.strictWhitelistOnly;
  }
  if (settings.autoPoEnabled !== undefined) {
    autoPoEnabled = settings.autoPoEnabled;
  }
  if (settings.autoSettleTransferSlips !== undefined) {
    autoSettleTransferSlips = settings.autoSettleTransferSlips;
  }

  if (Array.isArray(settings.whitelistContacts)) {
    whitelistContactsList = [];
    const newNumbers = new Set(
      (process.env.TARGET_PHONE_NUMBERS || '')
        .split(',')
        .map(s => cleanPhone(s))
        .filter(Boolean)
    );
    const newDisabledNumbers = new Set();
    const newDisabledLids = new Set();
    const newInteractiveNumbers = new Set();
    const newOfficeNumbers = new Set();
    const newGeneralNumbers = new Set();

    settings.whitelistContacts.forEach(it => {
      const isEnabled = it.enabled !== false && it.enabled !== 'false';
      const isInteractive = it.interactive !== false && it.interactive !== 'false';
      const rawRole = String(it.role || 'OFFICE').toUpperCase();
      const isOffice = rawRole !== 'GENERAL' && rawRole !== 'UMUM';
      const c = cleanPhone(it.phone || it.number);
      const name = (it.name || '').trim();
      if (!c) return;

      if (!isEnabled) {
        newDisabledNumbers.add(c);
        if (phoneToLidMap.has(c)) {
          const mappedLid = phoneToLidMap.get(c);
          whitelistLids.delete(mappedLid);
          newDisabledLids.add(mappedLid);
        }
        return;
      }

      newNumbers.add(c);
      if (isInteractive) {
        newInteractiveNumbers.add(c);
      }
      if (isOffice) {
        newOfficeNumbers.add(c);
      } else {
        newGeneralNumbers.add(c);
      }
      whitelistContactsList.push({ name, phone: c, interactive: isInteractive, role: isOffice ? 'OFFICE' : 'GENERAL' });
      if (phoneToLidMap.has(c)) {
        const mappedLid = phoneToLidMap.get(c);
        whitelistLids.add(mappedLid);
      }
    });

    whitelistNumbers = newNumbers;
    disabledNumbers = newDisabledNumbers;
    disabledLids = newDisabledLids;
    interactiveNumbers = newInteractiveNumbers;
    officeNumbers = newOfficeNumbers;
    generalNumbers = newGeneralNumbers;

    console.log(`[SETTINGS SYNC] 🔄 Whitelist kontak sinkron seketika: ${newOfficeNumbers.size} KANTOR, ${newGeneralNumbers.size} UMUM, ${newInteractiveNumbers.size} INTERAKTIF (Total: ${newNumbers.size} nomor).`);
    whitelistContactsList.forEach(c => {
      console.log(`  └─ 👤 ${c.name || 'Kontak'} (+${c.phone}) -> [${c.role}] [Interactive: ${c.interactive ? 'ON' : 'OFF'}]`);
    });
  } else if (Array.isArray(settings.whitelistNumbers)) {
    whitelistContactsList = [];
    const newNumbers = new Set(
      (process.env.TARGET_PHONE_NUMBERS || '')
        .split(',')
        .map(s => cleanPhone(s))
        .filter(Boolean)
    );
    disabledNumbers.clear();
    disabledLids.clear();

    settings.whitelistNumbers.forEach(n => {
      const c = cleanPhone(n);
      if (c) {
        newNumbers.add(c);
        whitelistContactsList.push({ name: 'Kontak WA', phone: c });
      }
    });

    whitelistNumbers = newNumbers;
  }

  console.log(`[SETTINGS SYNC] Strict Whitelist: ${strictWhitelistOnly}, Auto-PO: ${autoPoEnabled}, Total Terdaftar: ${whitelistNumbers.size} nomor.`);

  // Resolve WhatsApp LIDs with active socket if connected
  resolveWhitelistLids();
});

// REAL-TIME LISTENER: Konfirmasi PO Otomatis L-W.A.V.I.S saat Faktur Selesai Dibuat (oleh Flutter kasir / Termux)
const processingReplyChatIds = new Set();
autoPoProcessor.setReplyClaimer((chatId) => {
  if (chatId) {
    processingReplyChatIds.add(chatId);
    setTimeout(() => processingReplyChatIds.delete(chatId), 60000);
  }
});

async function handleProcessedChatConfirmation(chatData) {
  if (!chatData || chatData.status !== 'processed') return;
  if (chatData.isReplySent) return;

  const invNo = String(chatData.createdInvoiceNo || chatData.createdTransactionId || '').replace(/\D/g, '');
  if (!invNo) return;

  const senderJid = chatData.senderJid;
  const senderPhone = chatData.senderPhone;
  if (!senderJid) return;

  if (!isInteractiveAllowed(senderPhone, senderJid)) {
    return;
  }

  const contactRole = getContactRole(senderPhone, senderJid);
  if (contactRole !== 'OFFICE') {
    console.log(`[L-W.A.V.I.S AUTO-CONFIRM SKIP] 🛡️ Pengirim ${chatData.senderName || senderPhone} berstatus [${contactRole}] (Umum). Rincian faktur tidak dikirim.`);
    return;
  }

  if (processingReplyChatIds.has(chatData.id)) return;
  processingReplyChatIds.add(chatData.id);

  try {
    const db = firebaseAdapter.db || firebaseAdapter.clientDb;
    if (!db) return;

    let invData = null;
    if (firebaseAdapter.mode === 'admin') {
      const snap = await db.collection('transactions').doc(invNo).get();
      if (snap.exists) invData = snap.data();
    } else if (firebaseAdapter.clientSdk) {
      const { doc, getDoc } = firebaseAdapter.clientSdk;
      const snap = await getDoc(doc(db, 'transactions', invNo));
      if (snap.exists()) invData = snap.data();
    }

    if (invData) {
      console.log(`[L-W.A.V.I.S AUTO-CONFIRM] 🚀 Mengirim konfirmasi Faktur #${invNo} ke ${chatData.senderName || 'Pelanggan'} (${senderJid})...`);
      const replyText = wavisEngine.formatPoConfirmation(invData, chatData.senderName || 'Kak');
      const sent = await wavisEngine.sendReply(senderJid, replyText, null, senderPhone);
      if (sent) {
        await firebaseAdapter.updateChatDocument(chatData.id, { isReplySent: true });
        console.log(`[L-W.A.V.I.S AUTO-CONFIRM] ✅ Konfirmasi Faktur #${invNo} berhasil dikirim!`);
      }
    }
  } catch (err) {
    console.error('[L-W.A.V.I.S AUTO-CONFIRM ERROR]', err.message);
  } finally {
    setTimeout(() => processingReplyChatIds.delete(chatData.id), 60000);
  }
}

// Pasang Firestore snapshot listener pada incoming_po_chats
function initProcessedPoListener() {
  try {
    const db = firebaseAdapter.db || firebaseAdapter.clientDb;
    if (!db) return;

    const initialIgnoredDocIds = new Set();
    const MAX_CONFIRM_AGE_MS = 60 * 60 * 1000; // 60 menit

    const shouldSendConfirm = (docId, data) => {
      if (!data || data.isReplySent) return false;
      if (!data.createdInvoiceNo && !data.createdTransactionId) return false;
      if (initialIgnoredDocIds.has(docId)) return false;

      const rawTs = data.processedAt || data.receivedAt;
      let tsMs = 0;
      if (rawTs && typeof rawTs.toDate === 'function') {
        tsMs = rawTs.toDate().getTime();
      } else if (rawTs && rawTs._seconds) {
        tsMs = rawTs._seconds * 1000;
      } else if (rawTs) {
        tsMs = new Date(rawTs).getTime();
      }
      if (tsMs > 0 && (Date.now() - tsMs > MAX_CONFIRM_AGE_MS)) {
        return false; // Abaikan faktur lama (> 60 menit) agar tidak spam saat reconnect
      }
      return true;
    };

    const attach = () => {
      let isInitialSnapshot = true;
      if (firebaseAdapter.mode === 'admin') {
        const unsub = db.collection('incoming_po_chats')
          .where('status', '==', 'processed')
          .onSnapshot(snapshot => {
            if (isInitialSnapshot) {
              snapshot.docs.forEach(d => initialIgnoredDocIds.add(d.id));
              isInitialSnapshot = false;
              console.log(`[PO CONFIRM LISTENER] 🚀 Inisialisasi listener aktif (${initialIgnoredDocIds.size} chat historis dilewati agar tidak spam faktur lama).`);
              return;
            }

            snapshot.docChanges().forEach(change => {
              if (change.type === 'added' || change.type === 'modified') {
                const data = change.doc.data();
                if (shouldSendConfirm(change.doc.id, data)) {
                  handleProcessedChatConfirmation({ id: change.doc.id, ...data });
                }
              }
            });
          }, err => {
            console.warn('[PO CONFIRM LISTENER WARN]', err.message, '- menyambung ulang dalam 10 detik...');
            try { unsub(); } catch (_) {}
            setTimeout(attach, 10000);
          });
      } else if (firebaseAdapter.clientSdk) {
        const { collection, query, where, onSnapshot } = firebaseAdapter.clientSdk;
        const q = query(
          collection(db, 'incoming_po_chats'),
          where('status', '==', 'processed')
        );
        const unsub = onSnapshot(q, snapshot => {
          if (isInitialSnapshot) {
            snapshot.docs.forEach(d => initialIgnoredDocIds.add(d.id));
            isInitialSnapshot = false;
            console.log(`[PO CONFIRM LISTENER] 🚀 Inisialisasi client listener aktif (${initialIgnoredDocIds.size} chat historis dilewati).`);
            return;
          }

          snapshot.docChanges().forEach(change => {
            if (change.type === 'added' || change.type === 'modified') {
              const data = change.doc.data();
              if (shouldSendConfirm(change.doc.id, data)) {
                handleProcessedChatConfirmation({ id: change.doc.id, ...data });
              }
            }
          });
        }, err => {
          console.warn('[PO CONFIRM LISTENER WARN]', err.message, '- menyambung ulang dalam 10 detik...');
          try { unsub(); } catch (_) {}
          setTimeout(attach, 10000);
        });
      }
    };

    attach();
    console.log('[L-W.A.V.I.S] 🎧 Real-time Listener Konfirmasi PO Aktif!');
  } catch (e) {
    console.warn('[L-W.A.V.I.S LISTENER INIT ERROR]', e.message);
  }
}
setTimeout(initProcessedPoListener, 3000);

function cleanupSocket() {
  if (heartbeatTimer) {
    clearInterval(heartbeatTimer);
    heartbeatTimer = null;
  }
  flushAllBuffers().catch(() => {});
  if (reconnectTimer) {
    clearTimeout(reconnectTimer);
    reconnectTimer = null;
  }
  if (currentSock) {
    try {
      currentSock.ev.removeAllListeners();
      if (currentSock.ws && typeof currentSock.ws.close === 'function') {
        try { currentSock.ws.close(); } catch (_) {}
      }
      currentSock.end?.();
    } catch (_) {}
    currentSock = null;
  }
}

async function resolveLatestWAVersion() {
  let baileysVer = [2, 3000, 1056643362];
  let isLatest = true;
  try {
    const res = await fetchLatestBaileysVersion();
    if (Array.isArray(res?.version) && res.version.length === 3) {
      if (res.version[2] > baileysVer[2]) {
        baileysVer = res.version;
        isLatest = res.isLatest;
      }
    }
  } catch (_) {}

  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 5000);
    const resp = await fetch('https://raw.githubusercontent.com/wppconnect-team/wa-version/main/versions.json', {
      signal: controller.signal
    });
    clearTimeout(timer);
    if (resp.ok) {
      const data = await resp.json();
      const versions = Array.isArray(data?.versions) ? data.versions : [];
      if (versions.length > 0) {
        const lastVerStr = String(versions[versions.length - 1]?.version || '');
        const match = lastVerStr.match(/^(\d+)\.(\d+)\.(\d+)/);
        if (match) {
          const wppVer = [parseInt(match[1], 10), parseInt(match[2], 10), parseInt(match[3], 10)];
          if (wppVer[2] > baileysVer[2]) {
            baileysVer = wppVer;
            isLatest = true;
          }
        }
      }
    }
  } catch (_) {}

  return { version: baileysVer, isLatest };
}

async function startBaileys() {
  if (isStandby) {
    console.log(`[BAILEYS] Perangkat "${DEVICE_NAME}" dalam mode STANDBY. Menunggu giliran atau aksi manual...`);
    return;
  }
  if (isConnecting) {
    console.log('[BAILEYS] Proses koneksi sedang berjalan, abaikan panggilan ganda...');
    return;
  }
  isConnecting = true;

  try {
    cleanupSocket();

    gatewayStatus = 'CONNECTING';
    currentQrDataUrl = null;
    await firebaseAdapter.updateGatewayStatus({
      status: 'CONNECTING',
      qrCode: null,
      phone: null,
      pushName: null,
      deviceName: DEVICE_NAME,
      devicePlatform: process.platform,
      instanceId: INSTANCE_ID
    });

    const { state, saveCreds } = await useMultiFileAuthState(AUTH_DIR);
    const { version, isLatest } = await resolveLatestWAVersion();
    console.log(`[BAILEYS] Versi WhatsApp Web v${version.join('.')}, isLatest: ${isLatest}`);

    const sock = makeWASocket({
      version,
      auth: {
        creds: state.creds,
        keys: typeof makeCacheableSignalKeyStore === 'function'
          ? makeCacheableSignalKeyStore(state.keys, pino({ level: 'silent' }))
          : state.keys,
      },
      logger: pino({ level: 'silent' }),
      browser: ['Lucifax-PFS AI Scanner', 'Chrome', '1.0.0'],
      syncFullHistory: false,
      connectTimeoutMs: 60000,
      defaultQueryTimeoutMs: 0,
      keepAliveIntervalMs: 25000,
      getMessage: async (key) => {
        if (!key) return undefined;
        const lookupKey = `${key.remoteJid}_${key.id}`;
        if (rawMessageCache.has(lookupKey)) return rawMessageCache.get(lookupKey);

        // Bersihkan device index jika ada (misal :1@s.whatsapp.net -> @s.whatsapp.net)
        const cleanJid = key.remoteJid ? key.remoteJid.replace(/:\d+@/, '@') : '';
        if (cleanJid && rawMessageCache.has(`${cleanJid}_${key.id}`)) {
          return rawMessageCache.get(`${cleanJid}_${key.id}`);
        }

        // Fallback pencarian berdasarkan ID pesan untuk menyelesaikan retry handshake E2EE
        if (key.id) {
          for (const [k, msg] of rawMessageCache.entries()) {
            if (k.endsWith(`_${key.id}`)) {
              return msg;
            }
          }
        }
        return undefined;
      }
    });

    currentSock = sock;

    // Credentials update handler
    sock.ev.on('creds.update', saveCreds);

    // Connection update handler
    sock.ev.on('connection.update', async (update) => {
      const { connection, lastDisconnect, qr } = update;

      if (qr) {
        gatewayStatus = 'QR_READY';
        try {
          currentQrDataUrl = await qrcode.toDataURL(qr, { width: 320, margin: 2 });
          console.log('[BAILEYS] QR Code baru siap di-scan (bisa via web dashboard atau terminal di bawah):');
          qrcode.toString(qr, { type: 'terminal', small: true }, (err, terminalQr) => {
            if (!err && terminalQr) console.log(terminalQr);
          });
          await firebaseAdapter.updateGatewayStatus({
            status: 'QR_READY',
            qrCode: currentQrDataUrl,
            phone: null,
            pushName: null
          });
        } catch (e) {
          console.error('[BAILEYS] Gagal membuat QR data URL:', e);
        }
      }

      if (connection === 'close') {
        const statusCode = (lastDisconnect?.error)?.output?.statusCode;
        console.warn(`[BAILEYS] Koneksi terputus. Status code: ${statusCode}`);

        currentQrDataUrl = null;
        connectedUser = null;
        isConnecting = false;

        if (statusCode === DisconnectReason.loggedOut || statusCode === 405) {
          // Logged out (401) or stale/rejected session (405)
          gatewayStatus = 'DISCONNECTED';
          const reasonLabel = statusCode === 405 ? '405 - Sesi ditolak/kadaluarsa' : '401 - Logout';
          console.log(`[BAILEYS] Sesi terputus (${reasonLabel}). Menghapus data sesi lama jika ada...`);
          try {
            if (fs.existsSync(AUTH_DIR)) {
              fs.rmSync(AUTH_DIR, { recursive: true, force: true });
            }
          } catch (_) {}
          await firebaseAdapter.updateGatewayStatus({
            status: 'DISCONNECTED',
            qrCode: null,
            phone: null,
            pushName: null,
            lastDisconnectReason: statusCode === 405 ? 'SESSION_REJECTED_405' : 'LOGGED_OUT'
          });
          console.log('[BAILEYS] 🔄 Menyiapkan QR Code baru dalam 3 detik...');
          cleanupSocket();
          reconnectTimer = setTimeout(() => {
            isConnecting = false;
            startBaileys();
          }, 3000);
        } else if (statusCode === DisconnectReason.connectionReplaced) {
          // Connection replaced by another session
          gatewayStatus = 'DISCONNECTED';
          console.warn('[BAILEYS] Sesi ditimpa perangkat lain (440). Menunggu aksi manual.');
          await firebaseAdapter.updateGatewayStatus({
            status: 'DISCONNECTED',
            qrCode: null,
            lastDisconnectReason: 'CONNECTION_REPLACED'
          });
        } else if (statusCode === DisconnectReason.restartRequired) {
          // 515 = standard restart required after fresh pairing
          console.log('[BAILEYS] WhatsApp meminta restart sesi (515) setelah pairing. Menghubungkan ulang...');
          cleanupSocket();
          reconnectTimer = setTimeout(() => {
            isConnecting = false;
            startBaileys();
          }, 2000);
        } else {
          // Temporary network error: jangan await Firestore agar reconnect tidak tertahan timeout 600s saat sinyal mati
          gatewayStatus = 'DISCONNECTED';
          firebaseAdapter.updateGatewayStatus({
            status: 'DISCONNECTED',
            qrCode: null,
            lastDisconnectReason: lastDisconnect?.error?.message || 'TEMPORARY_DISCONNECT'
          }).catch(() => {});
          cleanupSocket();
          console.log('[BAILEYS] Mencoba menghubungkan kembali dalam 6 detik...');
          reconnectTimer = setTimeout(() => {
            isConnecting = false;
            startBaileys();
          }, 6000);
        }
      } else if (connection === 'open') {
        gatewayStatus = 'CONNECTED';
        lastGatewayConnectedAt = Date.now();
        currentQrDataUrl = null;
        isConnecting = false;
        if (reconnectTimer) {
          clearTimeout(reconnectTimer);
          reconnectTimer = null;
        }

        const userJid = sock.user?.id || '';
        const phone = userJid.split(':')[0].split('@')[0];
        const pushName = sock.user?.name || 'Admin Lucifax';
        connectedUser = { phone, pushName };

        if (isStandby) {
          console.log(`[BAILEYS] 💤 Koneksi terbuka saat status STANDBY. Menutup koneksi agar tidak mengambil alih Master.`);
          cleanupSocket();
          return;
        }

        // Segera muat & resolve LID whitelist sebelum pesan masuk membanjiri saat reconnect
        resolveWhitelistLids().catch(() => {});

        // Claim master and notify Firestore of active device
        await firebaseAdapter.claimMaster(INSTANCE_ID, DEVICE_NAME, process.platform);

        console.log(`[BAILEYS] 🎉 BERHASIL TERHUBUNG & STABIL! Akun: ${pushName} (${phone}) [Perangkat: ${DEVICE_NAME}]`);
        const devDetails = getDeviceDetails();
        await firebaseAdapter.updateGatewayStatus({
          status: 'CONNECTED',
          qrCode: null,
          phone,
          pushName,
          deviceName: devDetails.fullModelName || DEVICE_NAME,
          devicePlatform: process.platform,
          deviceDetails: devDetails,
          instanceId: INSTANCE_ID,
          lastConnectedAt: new Date(),
          lastHeartbeat: new Date()
        });

        // Kirim 1x status aktif saat koneksi terhubung; interval detak berkala ditangani oleh timer 50s
        await firebaseAdapter.sendHeartbeat(INSTANCE_ID, devDetails.fullModelName || DEVICE_NAME, process.platform, getDeviceDetails(), 'CONNECTED');

        // Resolve Whitelist WhatsApp LIDs
        resolveWhitelistLids();
      }
    });

    // Helper to unwrap nested messages (ephemeral, viewOnce, etc.)
    function unwrapMessage(msg) {
      if (!msg) return {};
      let m = msg;
      if (m.ephemeralMessage?.message) m = m.ephemeralMessage.message;
      if (m.viewOnceMessage?.message) m = m.viewOnceMessage.message;
      if (m.viewOnceMessageV2?.message) m = m.viewOnceMessageV2.message;
      if (m.documentWithCaptionMessage?.message) m = m.documentWithCaptionMessage.message;
      return m;
    }

    function extractText(rawMsg) {
      if (!rawMsg) return '';
      const m = unwrapMessage(rawMsg);
      return (
        m.conversation ||
        m.extendedTextMessage?.text ||
        m.imageMessage?.caption ||
        m.videoMessage?.caption ||
        m.documentMessage?.caption ||
        rawMsg.conversation ||
        rawMsg.extendedTextMessage?.text ||
        ''
      ).trim();
    }

    // Process a single incoming or history sync message
    async function processSingleMessage(m, isHistorySync = false) {
      if (!m || !m.message) return;
      const preRemoteJid = m.key?.remoteJid || '';
      if (preRemoteJid.endsWith('@g.us') || preRemoteJid === 'status@broadcast' || preRemoteJid.endsWith('@newsletter') || preRemoteJid.endsWith('@broadcast')) {
        return; // Abaikan total pesan Grup, Status WA, dan Channel
      }
      if (m.key?.fromMe) {
        wavisEngine.recordAdminActivity();
        try {
          const outTxt = extractText(m.message);
          if (outTxt) {
            let outPhone = '';
            if (m.key.remoteJidAlt && !m.key.remoteJidAlt.endsWith('@lid')) {
              outPhone = cleanPhone(m.key.remoteJidAlt.split('@')[0].split(':')[0]);
            } else if (!preRemoteJid.endsWith('@lid')) {
              outPhone = cleanPhone(preRemoteJid.split('@')[0].split(':')[0]);
            } else {
              const lidDigits = preRemoteJid.split('@')[0].split(':')[0].replace(/\D/g, '');
              if (lidToPhoneMap.has(lidDigits)) outPhone = lidToPhoneMap.get(lidDigits);
            }
            const rawOutTs = m.messageTimestamp;
            const outTsSec = typeof rawOutTs === 'number' ? rawOutTs : (rawOutTs?.low || (typeof rawOutTs?.toNumber === 'function' ? rawOutTs.toNumber() : 0));
            recordOutgoingContext(preRemoteJid, outPhone, outTxt, outTsSec > 0 ? outTsSec * 1000 : Date.now());
          }
        } catch (_) {}
        return;
      }

      const msgId = m.key?.id;
      if (msgId) {
        if (processedMessageIds.has(msgId)) {
          return; // Sudah pernah diproses, lewati
        }
        // Tandai seketika sebelum await agar event upsert ganda tidak lolos bersamaan
        processedMessageIds.add(msgId);
        if (processedMessageIds.size > 5000) {
          const firstEntry = processedMessageIds.values().next().value;
          processedMessageIds.delete(firstEntry);
        }
      }

      // Parse timestamp pesan
      const rawTs = m.messageTimestamp;
      const tsSec = typeof rawTs === 'number'
        ? rawTs
        : (rawTs?.low || (typeof rawTs?.toNumber === 'function' ? rawTs.toNumber() : 0));
      const msgTimeMs = tsSec > 0 ? tsSec * 1000 : Date.now();

      // Jika sinkronisasi riwayat, batasi pesan maksimal 12 jam terakhir
      const MAX_HISTORY_AGE_MS = 12 * 60 * 60 * 1000;
      if (isHistorySync && (Date.now() - msgTimeMs > MAX_HISTORY_AGE_MS)) {
        return; // Terlalu lama, lewati
      }

      // CEK KLUSTER ANTI-DUPLIKASI SAAT ALIH PERANGKAT:
      // Jika pesan dikirim sebelum gateway ini terhubung (> 5 detik sebelum connected)
      // atau berasal dari history sync, cek apakah sudah pernah disimpan/diproses perangkat lain!
      if (msgId && (isHistorySync || (lastGatewayConnectedAt > 0 && msgTimeMs < (lastGatewayConnectedAt - 5000)))) {
        try {
          if (firebaseAdapter && typeof firebaseAdapter.findChatByMessageId === 'function') {
            const alreadyProcessed = await firebaseAdapter.findChatByMessageId(msgId);
            if (alreadyProcessed) {
              processedMessageIds.add(msgId);
              return; // Sudah pernah diproses perangkat lain di klaster, lewati tanpa duplikasi!
            }
          }
        } catch (_) {}
      }

      const remoteJid = m.key.remoteJid || '';
      const isLid = remoteJid.endsWith('@lid');
      const rawJidDigits = remoteJid.split('@')[0].split(':')[0].replace(/\D/g, '');

      // Extract sender phone (termasuk remoteJidAlt / participantAlt bawaan Baileys v7)
      let senderPhone = '';
      if (m.key.remoteJidAlt && !m.key.remoteJidAlt.endsWith('@lid')) {
        senderPhone = cleanPhone(m.key.remoteJidAlt.split('@')[0].split(':')[0]);
      } else if (m.key.participantAlt && !m.key.participantAlt.endsWith('@lid')) {
        senderPhone = cleanPhone(m.key.participantAlt.split('@')[0].split(':')[0]);
      } else if (m.key.senderPn) {
        senderPhone = cleanPhone(m.key.senderPn);
      } else if (m.key.participantPn) {
        senderPhone = cleanPhone(m.key.participantPn);
      }

      if (!senderPhone && !isLid) {
        senderPhone = cleanPhone(rawJidDigits);
      }

      if (!senderPhone && isLid && lidToPhoneMap.has(rawJidDigits)) {
        senderPhone = lidToPhoneMap.get(rawJidDigits);
      }

      // Cek langsung store lidMapping Baileys v7 jika belum ada di lidToPhoneMap
      if (!senderPhone && isLid && currentSock?.signalRepository?.lidMapping?.getPNForLID) {
        try {
          const pnJid = await currentSock.signalRepository.lidMapping.getPNForLID(remoteJid);
          if (pnJid) {
            const resolvedP = cleanPhone(pnJid.split('@')[0].split(':')[0]);
            if (resolvedP && resolvedP.length >= 7) {
              senderPhone = resolvedP;
            }
          }
        } catch (_) {}
      }

      // Simpan otomatis ke cache persisten jika LID berhasil dipetakan ke nomor HP
      if (isLid && rawJidDigits && senderPhone && senderPhone !== rawJidDigits) {
        if (recordLidMapping(rawJidDigits, senderPhone)) {
          saveLidCacheToDisk();
          console.log(`[LID CACHE] 🔗 Pemetaan otomatis tersimpan: ${rawJidDigits} -> +${senderPhone}`);
        }
      }

      let senderName = m.pushName || 'Kontak WhatsApp';

      // Name matching fallback against whitelistContactsList
      const cleanPushName = (m.pushName || '').trim().toLowerCase();
      let matchedContact = null;
      if (cleanPushName) {
        matchedContact = whitelistContactsList.find(c => {
          const cn = c.name.toLowerCase().trim();
          return cn.length >= 3 && cleanPushName.length >= 3 && (cleanPushName === cn || cn.split(/\s+/).includes(cleanPushName) || cleanPushName.split(/\s+/).includes(cn));
        });
      }

      if (matchedContact) {
        if (!senderPhone || isLid) {
          senderPhone = matchedContact.phone;
        }
        if (isLid && rawJidDigits) {
          if (recordLidMapping(rawJidDigits, matchedContact.phone)) {
            saveLidCacheToDisk();
          }
          console.log(`[AUTO-LEARN LID] Memetakan WhatsApp LID ${rawJidDigits} ke ${matchedContact.name} (+${matchedContact.phone})`);
        }
        if (!m.pushName || m.pushName === 'Kontak WhatsApp') {
          senderName = matchedContact.name;
        }
      }

      if (!senderPhone) {
        senderPhone = rawJidDigits;
      }

      if (!matchedContact && senderPhone) {
        matchedContact = whitelistContactsList.find(c =>
          c.phone && (senderPhone === c.phone || senderPhone.endsWith(c.phone) || c.phone.endsWith(senderPhone))
        ) || null;
      }

      if (matchedContact && matchedContact.name) {
        senderName = matchedContact.name;
      }

      // 1. CEK KHUSUS STATUS OFF: Jika nomor atau WhatsApp LID ini dimatikan (OFF), LANGSUNG BLOKIR!
      const isSenderDisabled =
        (senderPhone && Array.from(disabledNumbers).some(dn => senderPhone.endsWith(dn) || dn.endsWith(senderPhone) || senderPhone === dn)) ||
        (rawJidDigits && disabledLids.has(rawJidDigits)) ||
        (isLid && lidToPhoneMap.has(rawJidDigits) && Array.from(disabledNumbers).some(dn => lidToPhoneMap.get(rawJidDigits).endsWith(dn) || dn.endsWith(lidToPhoneMap.get(rawJidDigits))));

      if (isSenderDisabled) {
        if (!isHistorySync) {
          console.log(`[STRICT FILTER BLOCKED] ⛔ Pesan dari ${senderName} (+${senderPhone || rawJidDigits}) diblokir seketika karena status kontak sedang DIMATIKAN (OFF).`);
        }
        return;
      }

      // STRICT WHITELIST CHECK
      if (strictWhitelistOnly && whitelistNumbers.size > 0) {
        let isAllowed = false;

        if (senderPhone) {
          isAllowed = Array.from(whitelistNumbers).some(wn => {
            const cleanWn = cleanPhone(wn);
            return cleanWn.length >= 7 && (senderPhone.endsWith(cleanWn) || cleanWn.endsWith(senderPhone) || senderPhone === cleanWn);
          });
        }

        if (!isAllowed && rawJidDigits && whitelistLids.has(rawJidDigits)) {
          if (lidToPhoneMap.has(rawJidDigits)) {
            const mappedPhone = cleanPhone(lidToPhoneMap.get(rawJidDigits));
            if (Array.from(whitelistNumbers).some(wn => cleanPhone(wn) === mappedPhone || mappedPhone.endsWith(cleanPhone(wn)))) {
              isAllowed = true;
              senderPhone = mappedPhone;
            } else {
              isAllowed = false;
            }
          }
        }

        if (!isAllowed && isLid && matchedContact) {
          const mcPhone = cleanPhone(matchedContact.phone);
          if (Array.from(whitelistNumbers).some(wn => cleanPhone(wn) === mcPhone || mcPhone.endsWith(cleanPhone(wn)))) {
            isAllowed = true;
          }
        }

        if (!isAllowed) {
          if (!isHistorySync) {
            console.log(`[STRICT FILTER BLOCKED] Pesan dari ${senderName} (+${senderPhone || rawJidDigits}) diblokir karena nomor tidak terdaftar.`);
          }
          return;
        }
      }

      // Catat msgId ke cache memory agar tidak ganda
      if (msgId) {
        processedMessageIds.add(msgId);
        if (processedMessageIds.size > 5000) {
          const firstEntry = processedMessageIds.values().next().value;
          processedMessageIds.delete(firstEntry);
        }
      }

      // =========================================================================
      // DETEKSI TIPE PESAN: Forwarded vs Quoted Reply vs Biasa
      // =========================================================================
      const allCtxInfo = unwrapMessage(m.message)?.extendedTextMessage?.contextInfo
        || m.message?.extendedTextMessage?.contextInfo
        || unwrapMessage(m.message)?.imageMessage?.contextInfo
        || m.message?.imageMessage?.contextInfo;

      const isForwardedMessage = !!(allCtxInfo?.isForwarded || allCtxInfo?.forwardingScore > 0);
      const isQuotedReply = !!(allCtxInfo?.quotedMessage);

      if (isForwardedMessage) {
        console.log(`[MSG TYPE] ↪️ Pesan FORWARDED (diteruskan) terdeteksi.`);
      }
      if (isQuotedReply) {
        console.log(`[MSG TYPE] 💬 Pesan REPLY/QUOTE terdeteksi.`);
      }

      // =========================================================================
      // TAHAP 2: QUOTED MESSAGE VISION - Tangkap foto yang di-reply/tag
      // =========================================================================
      let quotedInvoiceNo = null;
      let quotedOcrText = '';
      let quotedImageUrl = null;
      let quotedMessageText = '';
      let quotedStanzaId = null;
      let quotedBankResult = { isBankSlip: false };

      try {
        const ctxInfo = allCtxInfo;

        if (ctxInfo && ctxInfo.quotedMessage) {
          const quotedMsg = unwrapMessage(ctxInfo.quotedMessage);
          const hasQuotedImage = !!(quotedMsg.imageMessage);

          if (hasQuotedImage) {
            console.log(`[QUOTED VISION] 🔎 Terdeteksi reply/tag foto! Mencoba download gambar yang di-reply...`);

            try {
              // Reconstruct a minimal message object for downloadMediaMessage
              const quotedMediaMsg = {
                key: {
                  remoteJid: m.key.remoteJid,
                  id: ctxInfo.stanzaId || m.key.id,
                  fromMe: false,
                },
                message: ctxInfo.quotedMessage,
              };

              const quotedBuffer = await downloadMediaMessage(
                quotedMediaMsg,
                'buffer',
                {},
                {
                  logger: pino({ level: 'silent' }),
                  reuploadRequest: currentSock?.updateMediaMessage,
                }
              );

              if (quotedBuffer && quotedBuffer.length > 0) {
                console.log(`[QUOTED VISION] 📸 Berhasil download foto yang di-tag (${Math.round(quotedBuffer.length / 1024)} KB). Menjalankan OCR...`);
                const qOcr = await ocrEngine.recognizeImage(quotedBuffer);
                quotedOcrText = (qOcr?.text || '').trim();

                if (quotedOcrText.length > 0) {
                  console.log(`[QUOTED VISION OCR] 📝 Hasil scan foto yang di-tag: "${quotedOcrText.substring(0, 100).replace(/\n/g, ' ')}..."`);

                  // Cek apakah foto yang di-tag adalah BUKTI TRANSFER BANK
                  quotedBankResult = bankSlipParser.parseBankReceipt(quotedOcrText);
                  if (quotedBankResult.isBankSlip) {
                    console.log(`[QUOTED VISION BANK SLIP] 💳 Bukti Transfer ${quotedBankResult.bank} terdeteksi dari foto yang di-tag! Nominal: Rp ${quotedBankResult.amount.toLocaleString('id-ID')} | Berita: "${quotedBankResult.berita}"`);
                    if (quotedBankResult.invoiceNo) {
                      quotedInvoiceNo = quotedBankResult.invoiceNo;
                    }
                  }

                  // Ekstrak nomor invoice dari OCR teks jika belum ada
                  if (!quotedInvoiceNo) {
                    const invoiceMatch = quotedOcrText.match(/(?:Invoice|Faktur|INVOICE|FAKTUR)\s*#?\s*(\d{2,6})/i);
                    if (invoiceMatch) {
                      quotedInvoiceNo = invoiceMatch[1];
                      console.log(`[QUOTED VISION] 🎯 Nomor invoice terdeteksi dari foto yang di-tag: #${quotedInvoiceNo}`);
                    } else {
                      // Fallback: cari pattern "#123" standalone
                      const hashMatch = quotedOcrText.match(/#(\d{2,6})\b/);
                      if (hashMatch) {
                        quotedInvoiceNo = hashMatch[1];
                        console.log(`[QUOTED VISION] 🎯 Nomor invoice (fallback hash) dari foto yang di-tag: #${quotedInvoiceNo}`);
                      }
                    }
                  }
                }

                // Upload foto quoted ke Firebase Storage untuk ditampilkan di UI
                try {
                  const qFilename = `quoted_${Date.now()}_${msgId || 'img'}.jpg`;
                  quotedImageUrl = await firebaseAdapter.uploadReceiptImage(quotedBuffer, qFilename);
                  console.log(`[QUOTED VISION UPLOAD] ✅ Foto yang di-tag diunggah: ${quotedImageUrl}`);
                } catch (qUpErr) {
                  console.warn(`[QUOTED VISION UPLOAD ERROR] Gagal upload foto quoted: ${qUpErr.message}`);
                }
              }
            } catch (quotedDlErr) {
              console.warn(`[QUOTED VISION DOWNLOAD ERROR] Gagal download foto yang di-reply: ${quotedDlErr.message}`);
            }
          } else {
            // Quoted message is text — extract full text and check invoice / previous chat linkage
            const quotedText = ctxInfo.quotedMessage?.conversation
              || ctxInfo.quotedMessage?.extendedTextMessage?.text
              || unwrapMessage(ctxInfo.quotedMessage)?.conversation
              || unwrapMessage(ctxInfo.quotedMessage)?.extendedTextMessage?.text
              || '';
            if (quotedText) {
              quotedMessageText = quotedText.trim();
              quotedStanzaId = ctxInfo.stanzaId || null;
              quotedOcrText = quotedText.trim();
              console.log(`[QUOTED TEXT] 💬 Teks yang di-reply: "${quotedMessageText.substring(0, 100).replace(/\n/g, ' ')}"`);

              // Cek apakah teks yang di-tag adalah BUKTI TRANSFER
              quotedBankResult = bankSlipParser.parseBankReceipt(quotedText);
              if (quotedBankResult.isBankSlip) {
                console.log(`[QUOTED TEXT BANK SLIP] 💳 Bukti Transfer ${quotedBankResult.bank} terdeteksi dari teks yang di-tag! Nominal: Rp ${quotedBankResult.amount.toLocaleString('id-ID')}`);
                if (quotedBankResult.invoiceNo) {
                  quotedInvoiceNo = quotedBankResult.invoiceNo;
                }
              }

              const textInvMatch = quotedText.match(/(?:Invoice|Faktur|INVOICE|FAKTUR)\s*#?\s*(\d{2,6})/i)
                || quotedText.match(/#(\d{2,6})\b/);
              if (textInvMatch) {
                quotedInvoiceNo = textInvMatch[1];
                console.log(`[QUOTED TEXT] 🎯 Nomor invoice dari teks yang di-reply: #${quotedInvoiceNo}`);
              } else if (quotedStanzaId) {
                // Check if stanzaId matches an earlier order chat in Firestore
                try {
                  const prevChat = await firebaseAdapter.findChatByMessageId(quotedStanzaId);
                  if (prevChat && prevChat.createdInvoiceNo) {
                    quotedInvoiceNo = prevChat.createdInvoiceNo.replace(/[^0-9]/g, '');
                    console.log(`[QUOTED STANZA MATCH] 🎯 Menemukan Invoice #${quotedInvoiceNo} dari pesan order sebelumnya!`);
                  }
                } catch (_) {}
              }
            }
          }
        }
      } catch (quotedErr) {
        console.warn('[QUOTED VISION ERROR]:', quotedErr.message);
      }

      // Deteksi & download foto media jika ada
      const unwrap = unwrapMessage(m.message);
      const isImageMessage = !!(unwrap.imageMessage || m.message?.imageMessage);
      let imageBuffer = null;
      let ocrText = '';
      let bankResult = { isBankSlip: false };
      let imageUrl = null;

      if (isImageMessage) {
        try {
          console.log(`[MEDIA] 📸 Mendeteksi foto masuk dari ${m.pushName || 'pengirim'}. Mengunduh media...`);
          imageBuffer = await downloadMediaMessage(
            m,
            'buffer',
            {},
            {
              logger: pino({ level: 'silent' }),
              reuploadRequest: currentSock?.updateMediaMessage
            }
          );

          if (imageBuffer && imageBuffer.length > 0) {
            console.log(`[MEDIA] 🔍 Menjalankan OCR lokal pada foto (${Math.round(imageBuffer.length / 1024)} KB)...`);
            const ocrRes = await ocrEngine.recognizeImage(imageBuffer);
            ocrText = (ocrRes?.text || '').trim();

            if (ocrText.length > 0) {
              console.log(`[LOCAL OCR] 📝 Hasil scan: "${ocrText.substring(0, 80).replace(/\n/g, ' ')}..."`);
              bankResult = bankSlipParser.parseBankReceipt(ocrText);
              if (!bankResult.isBankSlip && _looksLikeScreenshot(ocrText.toLowerCase())) {
                console.log('[SCREENSHOT FILTER] 📵 Foto terdeteksi sebagai screenshot terminal/log. Diabaikan total.');
                return;
              }
              if (bankResult.isBankSlip) {
                console.log(`[BANK SLIP DETECTED] 💳 Terdeteksi Bukti Transfer ${bankResult.bank}! Nominal: Rp ${bankResult.amount.toLocaleString('id-ID')} | Berita: "${bankResult.berita}" | Faktur: #${bankResult.invoiceNo || '-'}`);

                // Validasi nomor faktur yang terdeteksi
                if (bankResult.invoiceNo) {
                  const exists = await firebaseAdapter.checkInvoiceExists(bankResult.invoiceNo);
                  if (!exists) {
                    console.log(`[INVOICE VALIDATE] ⚠️ Faktur #${bankResult.invoiceNo} tidak ditemukan di database.`);
                    let resolved = false;
                    for (let len = 4; len >= 2; len--) {
                      if (bankResult.invoiceNo.length > len) {
                        const sub = bankResult.invoiceNo.substring(0, len);
                        const subExists = await firebaseAdapter.checkInvoiceExists(sub);
                        if (subExists) {
                          console.log(`[INVOICE RESOLVE] 🎯 Faktur #${bankResult.invoiceNo} berhasil diarahkan ke faktur sah #${sub}!`);
                          bankResult.invoiceNo = sub;
                          resolved = true;
                          break;
                        }
                      }
                    }
                    if (!resolved) {
                      bankResult.invoiceNo = null; // Biarkan auto-match piutang mencari berdasarkan nama & nominal
                    }
                  }
                }

                let visualFeatures = null;
                try {
                  visualFeatures = await onnxVisualMatcher.extractVisualFeatures(imageBuffer);
                  if (visualFeatures) {
                    visualFeatures.bankHint = bankResult.bank || '';
                  }
                } catch (onnxErr) {
                  console.warn('[ONNX VISUAL NOTICE]:', onnxErr.message);
                }

                // JIKA BELUM ADA NOMOR FAKTUR DI BERITA: COCOKKAN KE KARTU PIUTANG SECARA OTOMATIS
                if (!bankResult.invoiceNo && bankResult.amount > 0) {
                  try {
                    const combinedHint = [bankResult.customerHint, bankResult.senderNameFromSlip, bankResult.senderAccount, bankResult.berita, senderName].filter(Boolean).join(' ');
                    const outgoingContextHint = getOutgoingContextHint(remoteJid, senderPhone);
                    if (outgoingContextHint) {
                      console.log(`[OUTGOING CTX] 💬 Membawa konteks chat Admin terakhir: "${outgoingContextHint.substring(0, 80)}..."`);
                    }
                    const matchRec = await firebaseAdapter.findMatchingReceivable(
                      combinedHint,
                      bankResult.amount,
                      ocrText,
                      visualFeatures,
                      bankResult.refNo,
                      { outgoingContextHint, rawDate: bankResult.rawDate || '' }
                    );
                    if (matchRec?.isDuplicateProof) {
                      bankResult.isDuplicateProof = true;
                      bankResult.duplicateInvoiceNo = matchRec.duplicateInvoiceNo;
                      console.log(`[ANTI-DOUBLE-PAY] ⛔ Bukti transfer terdeteksi duplikat dari Faktur #${matchRec.duplicateInvoiceNo}. Auto-settle dibatalkan!`);
                    } else if (matchRec?.isMultiMatch && matchRec.isAutoMatchEligible && Array.isArray(matchRec.invoices) && matchRec.invoices.length > 1) {
                      bankResult.isMultiMatch = true;
                      bankResult.invoiceNos = matchRec.invoiceNos || matchRec.invoices.map(x => x.noInvoice);
                      bankResult.matchedInvoices = matchRec.invoices;
                      bankResult.invoiceNo = bankResult.invoiceNos.join(', #');
                      bankResult.isAutoMatched = true;
                      bankResult.matchedToko = matchRec.toko;
                      bankResult.matchedCustomerId = matchRec.customerId || '';
                      bankResult.confidenceScore = matchRec.confidenceScore || 0;
                      bankResult.matchReasons = matchRec.matchReasons || [];
                      bankResult.suggestedMultiMatches = matchRec.suggestedMultiMatches || [];
                      console.log(`[AUTO-MATCH MULTI-PIUTANG] 🎯 Berhasil dicocokkan ke ${bankResult.invoiceNos.length} Faktur (${bankResult.invoiceNos.map(n => `#${n}`).join(' + ')}) [${matchRec.toko}] - Nominal: Rp ${bankResult.amount.toLocaleString('id-ID')} (Skor: ${bankResult.confidenceScore})`);
                    } else if (matchRec?.ambiguous) {
                      bankResult.suggestedCandidates = matchRec.candidates || [];
                      bankResult.suggestedMultiMatches = matchRec.suggestedMultiMatches || [];
                      bankResult.isMultiMatchCandidate = Boolean(matchRec.isMultiMatch || (bankResult.suggestedMultiMatches && bankResult.suggestedMultiMatches.length > 0));
                      console.log(`[AUTO-MATCH AMBIGUOUS] ⚠️ Kandidat perlu konfirmasi manual (Multi-rekomendasi: ${bankResult.suggestedMultiMatches?.length || 0}, Single: ${bankResult.suggestedCandidates?.length || 0}).`);
                    } else if (matchRec) {
                      bankResult.invoiceNo = matchRec.noInvoice;
                      bankResult.isAutoMatched = true;
                      bankResult.matchedToko = matchRec.toko;
                      bankResult.matchedCustomerId = matchRec.customerId || '';
                      bankResult.alreadyPaid = matchRec.isLunas;
                      bankResult.confidenceScore = matchRec.confidenceScore || 0;
                      bankResult.matchReasons = matchRec.matchReasons || [];
                      bankResult.suggestedCandidates = matchRec.topCandidates || [];
                      console.log(`[AUTO-MATCH PIUTANG] 🎯 Berhasil dicocokkan ke Faktur #${matchRec.noInvoice} (${matchRec.toko}) - Nominal: Rp ${bankResult.amount.toLocaleString('id-ID')} (Skor: ${bankResult.confidenceScore})`);
                    }
                  } catch (recErr) {
                    console.warn('[MATCH PIUTANG NOTICE]:', recErr.message);
                  }
                }
                bankResult._visualFeatures = visualFeatures;

                // Upload foto struk ke Firebase Storage
                try {
                  const filename = `receipt_${Date.now()}_${msgId || 'img'}.jpg`;
                  imageUrl = await firebaseAdapter.uploadReceiptImage(imageBuffer, filename);
                  console.log(`[STORAGE UPLOAD] ✅ Foto struk diunggah: ${imageUrl}`);
                } catch (upErr) {
                  console.warn('[STORAGE UPLOAD NOTICE]:', upErr.message);
                }
              }
            }
          }
        } catch (mediaErr) {
          console.warn('[MEDIA DOWNLOAD/OCR ERROR]:', mediaErr.message);
        }
      }

      const rawCaption = extractText(m.message);
      let cleanText = rawCaption;

      if (bankResult.isBankSlip) {
        const invTag = bankResult.invoiceNo ? ` (Faktur #${bankResult.invoiceNo})` : '';
        const capTag = rawCaption ? ` - "${rawCaption}"` : '';
        cleanText = `[BUKTI TRANSFER ${bankResult.bank}] Rp ${bankResult.amount.toLocaleString('id-ID')}${invTag}${capTag}`;
      }

      if (!cleanText || cleanText.length === 0) {
        if (isImageMessage && !bankResult.isBankSlip) {
          if (ocrText && ocrText.length > 0) {
            cleanText = ocrText;
          } else {
            cleanText = '[FOTO NON-STRUK]';
          }
        } else {
          return;
        }
      } else if (isImageMessage && !bankResult.isBankSlip && ocrText && ocrText.length > 0) {
        cleanText = `${rawCaption}\n${ocrText}`;
      }

      const tag = isHistorySync ? '[CHAT TERTUNDA / HISTORY]' : '[CHAT MASUK]';
      console.log(`${tag} Dari ${senderName} (+${senderPhone}): "${cleanText.substring(0, 50)}..."`);

      // =========================================================================
      // KHUSUS BUKTI TRANSFER BANK: BYPASS BUFFER & KIRIM LANGSUNG (1 STRUK = 1 KARTU)
      // Bukti transfer TIDAK BOLEH digabung atau saling menimpa dalam buffer pesanan!
      // =========================================================================
      if (bankResult.isBankSlip) {
        let isAutoSettled = false;
        let isPartial = false;
        let remainingAmount = 0;
        // OPSI B / SMART HYBRID: Jika autoSettle aktif dan nomor faktur teridentifikasi (tunggal atau gabungan multi-faktur, bukan duplikat) -> LUNASI SEKETIKA!
        if (autoSettleTransferSlips && bankResult.invoiceNo && !bankResult.isDuplicateProof) {
          try {
            if (bankResult.isMultiMatch && Array.isArray(bankResult.matchedInvoices) && bankResult.matchedInvoices.length > 1) {
              let settledCount = 0;
              let remainingPool = Number(bankResult.amount) || 0;
              for (let idx = 0; idx < bankResult.matchedInvoices.length; idx++) {
                const mInv = bankResult.matchedInvoices[idx];
                const isLast = idx === bankResult.matchedInvoices.length - 1;
                const portion = isLast
                  ? (Math.abs(remainingPool - mInv.nominal) <= 150 ? mInv.nominal : Math.max(0, remainingPool))
                  : Math.min(remainingPool, mInv.nominal);
                const settleRes = await firebaseAdapter.settleInvoicePayment(mInv.noInvoice, {
                  amount: portion,
                  bank: bankResult.bank,
                  imageUrl: imageUrl,
                  berita: bankResult.berita,
                  refNo: bankResult.refNo,
                  rawDate: bankResult.rawDate,
                  rawOcrText: ocrText,
                  receivedAt: new Date(msgTimeMs),
                  senderName: bankResult.matchedToko || senderName,
                  proofDHash: bankResult._visualFeatures?.dHash || ''
                });
                if (settleRes && (settleRes.success === true || settleRes === true)) {
                  settledCount++;
                  remainingPool = Math.max(0, remainingPool - portion);
                  isPartial = (settleRes.isLunas === false);
                  remainingAmount = settleRes.remaining || 0;
                }
              }
              isAutoSettled = settledCount > 0;
              if (isAutoSettled && bankResult._visualFeatures?.embedding) {
                firebaseAdapter.learnCustomerTransferProof({
                  customerId: bankResult.matchedCustomerId || '',
                  customerName: bankResult.matchedToko || senderName,
                  embedding: bankResult._visualFeatures.embedding,
                  bankHint: bankResult.bank || '',
                  keywords: [bankResult.berita].filter(Boolean),
                  imageUrl: imageUrl || '',
                  invoiceNo: bankResult.invoiceNos?.[0] || '',
                }).catch(() => {});
              }
            } else {
              const settleRes = await firebaseAdapter.settleInvoicePayment(bankResult.invoiceNo, {
                amount: bankResult.amount,
                bank: bankResult.bank,
                imageUrl: imageUrl,
                berita: bankResult.berita,
                refNo: bankResult.refNo,
                rawDate: bankResult.rawDate,
                rawOcrText: ocrText,
                receivedAt: new Date(msgTimeMs),
                senderName: bankResult.matchedToko || senderName,
                proofDHash: bankResult._visualFeatures?.dHash || ''
              });
              if (settleRes) {
                isAutoSettled = (settleRes.success === true || settleRes === true);
                isPartial = (settleRes.isLunas === false);
                remainingAmount = settleRes.remaining || 0;
                if (isAutoSettled && bankResult._visualFeatures?.embedding) {
                  firebaseAdapter.learnCustomerTransferProof({
                    customerId: bankResult.matchedCustomerId || '',
                    customerName: bankResult.matchedToko || senderName,
                    embedding: bankResult._visualFeatures.embedding,
                    bankHint: bankResult.bank || '',
                    keywords: [bankResult.berita].filter(Boolean),
                    imageUrl: imageUrl || '',
                    invoiceNo: bankResult.invoiceNo || '',
                  }).catch(() => {});
                }
              }
            }
          } catch (setErr) {
            console.warn('[AUTO-SETTLE CALL ERROR]', setErr.message);
          }
        }

        const settleStatus = isAutoSettled ? 'processed' : 'pending';
        const typeLog = isPartial ? `CICILAN (Sisa: Rp ${remainingAmount.toLocaleString('id-ID')})` : 'LUNAS';
        console.log(`[TRANSFER SLIP DISPATCH] 🚀 Bukti transfer ${bankResult.bank} Rp ${bankResult.amount.toLocaleString('id-ID')} dikirim ke Firestore (Status: ${settleStatus}, AutoSettled: ${isAutoSettled}, Tipe: ${typeLog})!`);

        const slipPayload = {
          senderJid: remoteJid,
          senderPhone,
          senderName,
          messageText: cleanText,
          isOrderDetected: false,
          messageType: 'TRANSFER_SLIP',
          hasImage: true,
          imageUrl: imageUrl || null,
          transferInfo: {
            ...bankResult,
            isPartial,
            remainingAmount
          },
          matchedInvoiceNo: bankResult.invoiceNo || null,
          status: settleStatus,
          isPaymentApplied: isAutoSettled,
          isPartialPayment: isPartial,
          remainingAmount: remainingAmount,
          caption: rawCaption || '',
          rawOcrText: ocrText || '',
          messageCount: 1,
          messageId: msgId || '',
          messageIds: msgId ? [msgId] : [],
          receivedAt: new Date(msgTimeMs),
          processedAt: isAutoSettled ? new Date() : null
        };

        recentChats.unshift({
          ...slipPayload,
          receivedAt: new Date()
        });
        if (recentChats.length > 20) recentChats.pop();

        await firebaseAdapter.saveIncomingChat(slipPayload);

        // NOTIFIKASI TAHAP 1: BUKTI TRANSFER MASUK (REAL-TIME FCM KE HP)
        notificationDispatcher.sendIncomingMessageAlert({
          senderName: senderName,
          senderPhone: senderPhone,
          messageText: cleanText,
          hasImage: true,
          isTransfer: true
        });

        // NOTIFIKASI TAHAP 2: JIKA SUDAH AUTO-SETTLED (LUNAS)
        if (isAutoSettled && bankResult.invoiceNo) {
          notificationDispatcher.sendReceivablePaidAlert({
            bankName: bankResult.bank,
            amount: bankResult.amount,
            invoiceNo: bankResult.invoiceNo,
            customerName: bankResult.matchedToko || senderName
          });
          await sendTransferPaymentConfirmationIfOffice({
            invoiceNo: bankResult.invoiceNo,
            invoiceNos: bankResult.invoiceNos || null,
            amount: bankResult.amount,
            bank: bankResult.bank,
            isPartial,
            remaining: remainingAmount,
            senderJid: remoteJid,
            senderPhone,
            senderName
          });
        }

        return; // Selesai! Langsung keluar agar tidak masuk buffer chat teks pesanan
      }

      // =========================================================================
      // KHUSUS DOKUMEN BARANG DATANG / SURAT JALAN PABRIK KE FIVA:
      // Penerima adalah PT Putra Fiva Sejahtera (Gudang Solo).
      // Ini adalah STOK MASUK / PENERIMAAN BARANG, BUKAN PO PENJUALAN KE PELANGGAN!
      // JANGAN PERNAH dibuatkan Faktur Penjualan otomatis oleh Auto-PO!
      // =========================================================================
      const upperOcr = (ocrText || '').toUpperCase();
      const isBarangDatang =
        (upperOcr.includes('SHIPPING ADDRESS') || upperOcr.includes('CUSTOMER ADDRESS') || upperOcr.includes('DELIVERY ORDER') || upperOcr.includes('SURAT JALAN') || upperOcr.includes('ORDER#')) &&
        (upperOcr.includes('PUTRA FIVA') || upperOcr.includes('FIVA SEJAHTERA') || upperOcr.includes('JOKO SETIAWAN'));

      if (isBarangDatang) {
        console.log(`[BARANG DATANG] 📦 Terdeteksi Dokumen Penerimaan Barang Datang / Surat Jalan Pabrik ke Fiva! (Tidak diunggah ke Storage agar hemat memori)`);

        const bdPayload = {
          senderJid: remoteJid,
          senderPhone,
          senderName,
          messageText: `[FOTO DOKUMEN PABRIK / SURAT JALAN]${rawCaption ? ' ' + rawCaption : ''}`.trim(),
          isOrderDetected: false,
          messageType: 'CASUAL_CHAT',
          hasImage: true,
          imageUrl: imageUrl || null,
          transferInfo: null,
          matchedInvoiceNo: null,
          status: 'dismissed', // Otomatis masuk tab Diabaikan / Bukan Order (Opsi B)
          dismissReason: 'BUKAN_ORDER',
          caption: rawCaption || '',
          rawOcrText: ocrText || '',
          messageCount: 1,
          messageId: msgId || '',
          messageIds: msgId ? [msgId] : [],
          receivedAt: new Date(msgTimeMs)
        };

        recentChats.unshift({
          ...bdPayload,
          receivedAt: new Date()
        });
        if (recentChats.length > 20) recentChats.pop();

        await firebaseAdapter.saveIncomingChat(bdPayload);
        return; // Selesai!
      }

      // =========================================================================
      // KHUSUS DOKUMEN FAKTUR PENJUALAN FIVA FISIK / LAPORAN MASUK ERP:
      // Pengirim mengirim foto lembaran nota/faktur yang SUDAH dicetak oleh Fiva
      // (ber-kop FIVA SOLO FOOD, PUTRA FIVA, memuat DITERIMA OLEH, HORMAT KAMI,
      // PENGIRIM, NO INVOICE) ATAU pesan bertema "Msk erp hr ini" / "Masuk ERP".
      // Ini adalah LAPORAN STATUS ERP / FAKTUR LAMA, BUKAN PO PENJUALAN BARU!
      // JANGAN PERNAH dibuatkan Faktur Penjualan baru oleh Auto-PO!
      // =========================================================================
      const cleanLowerDoc = (cleanText || '').toLowerCase();
      const captionLowerDoc = (rawCaption || '').toLowerCase();
      const isFivaSalesInvoiceDoc =
        (upperOcr.includes('FIVA SOLO FOOD') || upperOcr.includes('PUTRA FIVA') || (upperOcr.includes('INVOICE') && upperOcr.includes('MBG'))) &&
        (upperOcr.includes('DITERIMA OLEH') || upperOcr.includes('DITERIMA OLAH') || upperOcr.includes('HORMAT KAMI') || upperOcr.includes('PENGIRIM') || upperOcr.includes('SUBTOTAL') || upperOcr.includes('PURWODADI') || upperOcr.includes('JATIBENING') || upperOcr.includes('021-849') || upperOcr.includes('021849'));

      const isErpInstructionDoc = isImageMessage && (
        isFivaSalesInvoiceDoc ||
        /\b(msk\s*erp|masuk\s*erp|sync\s*erp|input\s*erp|list\s*erp)\b/i.test(cleanLowerDoc) ||
        /\b(msk\s*erp|masuk\s*erp)\b/i.test(captionLowerDoc)
      );

      if (isFivaSalesInvoiceDoc || isErpInstructionDoc) {
        console.log(`[LAPORAN ERP] 📄 Terdeteksi Dokumen Faktur Fisik Fiva / Instruksi Masuk ERP dari ${senderName}! (Tidak diunggah ke Storage agar hemat memori)`);

        const erpPayload = {
          senderJid: remoteJid,
          senderPhone,
          senderName,
          messageText: `[DOKUMEN FAKTUR FISIK / LAPORAN MASUK ERP]${rawCaption ? ' ' + rawCaption : ''}`.trim(),
          isOrderDetected: false,
          messageType: 'ERP_REPORT',
          hasImage: true,
          imageUrl: imageUrl || null,
          transferInfo: null,
          matchedInvoiceNo: null,
          status: 'dismissed', // Otomatis masuk tab Diabaikan / Bukan Order
          dismissReason: 'LAPORAN_MASUK_ERP',
          caption: rawCaption || '',
          rawOcrText: ocrText || '',
          messageCount: 1,
          messageId: msgId || '',
          messageIds: msgId ? [msgId] : [],
          receivedAt: new Date(msgTimeMs)
        };

        recentChats.unshift({
          ...erpPayload,
          receivedAt: new Date()
        });
        if (recentChats.length > 20) recentChats.pop();

        await firebaseAdapter.saveIncomingChat(erpPayload);
        return; // Selesai! Tidak lanjut ke antrean PO
      }

      // =========================================================================
      // KLARIFIKASI VARIAN PO: Tangkap balasan singkat kontak OFFICE untuk PO yg menunggu klarifikasi
      // =========================================================================
      if (!isImageMessage && !isHistorySync && !remoteJid.endsWith('@g.us') && cleanText.trim().length > 0 && !_looksLikeScreenshot(cleanText.toLowerCase())) {
        const senderRoleForClarify = getContactRole(senderPhone, remoteJid);
        if (senderRoleForClarify === 'OFFICE' && isInteractiveAllowed(senderPhone, remoteJid)) {
          const isNewMultiLinePo = cleanText.split('\n').filter(Boolean).length >= 2 && /\b(po|krm|kirim)\b/i.test(cleanText) && /\d+\s*(k|ktn|karton|pcs|pack|ball|roll)\b/i.test(cleanText);
          if (!isNewMultiLinePo) {
            const pendingClarify = await getPendingClarificationForSender(senderPhone, remoteJid);
            if (pendingClarify && pendingClarify.status === 'awaiting_clarification' && autoPoProcessor) {
              const ambItems = pendingClarify.clarificationData?.ambiguousItems || [];
              const origText = pendingClarify.clarificationData?.originalMessageText || pendingClarify.messageText || '';
              const applied = autoPoProcessor.applyClarificationReply(origText, cleanText, ambItems);
              if (applied && applied.resolvedCount > 0) {
                console.log(`[KLARIFIKASI PO DITERIMA] ✅ Balasan "${cleanText}" dari ${senderName} menyelesaikan ${applied.resolvedCount}/${applied.totalAmbiguous} item untuk ${pendingClarify.id}.`);
                clearPendingClarificationCache(senderPhone, remoteJid);

                const resolvedFields = {
                  messageText: applied.clarifiedText,
                  isOrderDetected: true,
                  clarificationResolvedAt: new Date(),
                  clarificationReplyText: cleanText,
                  clarificationOriginalText: origText,
                };

                if (autoPoEnabled) {
                  // Kunci atomik langsung dari 'awaiting_clarification' -> 'processing_termux' + autoClaimUntil
                  // TANPA melalui status 'pending', agar Web/Asus/Redmi yang terbuka tidak ikut balapan bikin PO ganda!
                  const claimed = await firebaseAdapter.claimChatForAutoPo(
                    pendingClarify.id,
                    60000,
                    { expectedFromStatus: 'awaiting_clarification', extraFields: resolvedFields }
                  );
                  if (!claimed) {
                    console.log(`[KLARIFIKASI CLAIM SKIP] ⏭️ Chat ${pendingClarify.id} sudah diklaim atau diproses perangkat lain. Skip PO ganda.`);
                    return;
                  }
                  await autoPoProcessor.processAutonomousPo(
                    pendingClarify.id,
                    {
                      ...pendingClarify,
                      messageText: applied.clarifiedText,
                      isQuotedReply: false,
                      senderJid: remoteJid,
                      senderPhone,
                      senderName
                    },
                    { alreadyClaimed: true }
                  );
                } else {
                  await firebaseAdapter.updateChatDocument(pendingClarify.id, {
                    ...resolvedFields,
                    status: 'pending',
                  });
                }
                return;
              }
            }
          }
        }
      }

      // =========================================================================
      // KHUSUS QUOTED REPLY: BYPASS BUFFER & KIRIM TERPISAH
      // Quoted reply = revisi/balasan ke invoice foto (harus jadi dokumen sendiri)
      // Catatan: Pesan FORWARDED biasa (teks/list order) TETAP masuk Debounce Buffer
      // 30 detik agar chat PO yang di-forward terpisah (misal list + nama toko) tergabung!
      // =========================================================================
      if (isQuotedReply) {
        // =========================================================================
        // KHUSUS BALASAN / QUOTED KE BUKTI TRANSFER (TRANSFER SLIP REPLY):
        // Pengguna membalas struk transfer dengan teks (misal nama toko "mister sosis"
        // atau nomor invoice "#649"). Ini BUKAN PO baru!
        // WAVIS mencocokkan nominal struk + petunjuk toko ke piutang/faktur,
        // lalu melunasi faktur secara otomatis jika cocok.
        // =========================================================================
        let isReplyToTransfer = isQuotedReply && (quotedBankResult.isBankSlip || (quotedOcrText && quotedOcrText.includes('BUKTI TRANSFER')));

        if (!isReplyToTransfer && isQuotedReply && quotedStanzaId) {
          try {
            const prevChat = await firebaseAdapter.findChatByMessageId(quotedStanzaId);
            if (prevChat && (prevChat.messageType === 'TRANSFER_SLIP' || prevChat.transferInfo?.isBankSlip)) {
              isReplyToTransfer = true;
              if (!quotedBankResult.isBankSlip && prevChat.transferInfo) {
                quotedBankResult = { ...prevChat.transferInfo };
              }
            }
          } catch (_) {}
        }

        if (isReplyToTransfer) {
          console.log(`[TRANSFER SLIP REPLY] 🔗 Balasan ke Bukti Transfer ${quotedBankResult.bank || ''} Rp ${quotedBankResult.amount?.toLocaleString('id-ID') || 0} dari ${senderName}: "${cleanText}"`);

          let targetInvoiceNo = quotedInvoiceNo || quotedBankResult.invoiceNo || null;
          let matchedReceivable = null;

          // 1. Cek nomor invoice di teks balasan
          const directInvMatch = cleanText.match(/(?:Invoice|Faktur|INVOICE|FAKTUR)\s*#?\s*(\d{2,6})/i) || cleanText.match(/#(\d{2,6})\b/);
          if (directInvMatch) {
            targetInvoiceNo = directInvMatch[1];
          }

          // 2. Jika belum ada nomor invoice, cocokkan teks balasan (nama toko) + nominal struk ke piutang / faktur
          const slipAmount = quotedBankResult.amount || 0;
          if (!targetInvoiceNo && slipAmount > 0) {
            try {
              const combinedHint = [cleanText, quotedBankResult.customerHint, quotedBankResult.senderNameFromSlip, quotedBankResult.senderAccount, quotedBankResult.berita].filter(Boolean).join(' ');
              matchedReceivable = await firebaseAdapter.findMatchingReceivable(combinedHint, slipAmount, quotedOcrText);
              if (matchedReceivable) {
                targetInvoiceNo = matchedReceivable.noInvoice;
                quotedBankResult.invoiceNo = matchedReceivable.noInvoice;
                quotedBankResult.matchedToko = matchedReceivable.toko;
                quotedBankResult.isAutoMatched = true;
                console.log(`[TRANSFER SLIP REPLY MATCH] 🎯 Balasan "${cleanText}" berhasil mencocokkan Faktur #${targetInvoiceNo} (${matchedReceivable.toko})!`);
              }
            } catch (mErr) {
              console.warn('[TRANSFER SLIP REPLY MATCH ERROR]', mErr.message);
            }
          }

          // 3. Jika nomor faktur teridentifikasi -> LUNASI / CICIL OTOMATIS
          let isAutoSettled = false;
          let isPartial = false;
          let remainingAmount = 0;

          if (autoSettleTransferSlips && targetInvoiceNo) {
            try {
              const settleRes = await firebaseAdapter.settleInvoicePayment(targetInvoiceNo, {
                amount: slipAmount,
                bank: quotedBankResult.bank || 'TRANSFER',
                imageUrl: quotedImageUrl || '',
                berita: quotedBankResult.berita || cleanText,
                refNo: quotedBankResult.refNo || '',
                rawDate: quotedBankResult.rawDate || '',
                rawOcrText: quotedOcrText,
                receivedAt: new Date(msgTimeMs),
                senderName: matchedReceivable?.toko || cleanText || senderName
              });
              if (settleRes) {
                isAutoSettled = (settleRes.success === true || settleRes === true);
                isPartial = (settleRes.isLunas === false);
                remainingAmount = settleRes.remaining || 0;
              }
            } catch (setErr) {
              console.warn('[TRANSFER SLIP REPLY SETTLE ERROR]', setErr.message);
            }

            // Simpan memori aturan ke ai_knowledge_rules (Engine Self-Learning)
            if (matchedReceivable?.toko && cleanText) {
              await firebaseAdapter.saveAiKnowledgeRule({
                type: 'customer_alias',
                keyword: cleanText,
                mappedValue: matchedReceivable.toko,
                source: 'WA_GATEWAY_TRANSFER_REPLY'
              });
            }

            // Perbarui dokumen chat struk transfer aslinya agar statusnya 'processed'
            try {
              let origChat = quotedStanzaId ? await firebaseAdapter.findChatByMessageId(quotedStanzaId) : null;
              if (!origChat) {
                origChat = await firebaseAdapter.findRecentPendingTransferSlip(senderPhone, remoteJid, slipAmount);
              }
              if (origChat) {
                await firebaseAdapter.updateChatDocument(origChat.id, {
                  status: 'processed',
                  isPaymentApplied: true,
                  matchedInvoiceNo: targetInvoiceNo,
                  processedAt: new Date(),
                  'transferInfo.invoiceNo': targetInvoiceNo,
                  'transferInfo.matchedToko': matchedReceivable?.toko || cleanText,
                  'transferInfo.isAutoMatched': true,
                  'transferInfo.customerHint': cleanText
                });
                console.log(`[TRANSFER SLIP ORIGINAL UPDATED] ✅ Dokumen struk ${origChat.id} diperbarui ke PROCESSED (#${targetInvoiceNo})!`);
              }
            } catch (upOrigErr) {
              console.warn('[UPDATE ORIGINAL SLIP ERROR]', upOrigErr.message);
            }

            if (isAutoSettled && targetInvoiceNo) {
              await sendTransferPaymentConfirmationIfOffice({
                invoiceNo: targetInvoiceNo,
                amount: slipAmount,
                bank: quotedBankResult.bank || 'TRANSFER',
                isPartial,
                remaining: remainingAmount,
                senderJid: remoteJid,
                senderPhone,
                senderName
              });
            }
          }

          const replyStatus = (isAutoSettled || targetInvoiceNo) ? 'processed' : 'pending';
          const replyPayload = {
            senderJid: remoteJid,
            senderPhone,
            senderName,
            messageText: cleanText,
            isOrderDetected: false,
            messageType: 'TRANSFER_SLIP_REPLY',
            hasImage: false,
            imageUrl: null,
            transferInfo: {
              ...quotedBankResult,
              invoiceNo: targetInvoiceNo,
              matchedToko: matchedReceivable?.toko || cleanText,
              isAutoMatched: !!matchedReceivable,
              customerHint: cleanText,
              isPartial,
              remainingAmount
            },
            matchedInvoiceNo: targetInvoiceNo || null,
            quotedInvoiceNo: targetInvoiceNo || null,
            quotedOcrText: quotedOcrText || '',
            quotedImageUrl: quotedImageUrl || null,
            quotedMessageText: quotedMessageText || '',
            quotedStanzaId: quotedStanzaId || null,
            isForwarded: false,
            isQuotedReply: true,
            caption: cleanText,
            rawOcrText: '',
            status: replyStatus,
            isPaymentApplied: isAutoSettled,
            isPartialPayment: isPartial,
            remainingAmount: remainingAmount,
            dismissReason: replyStatus === 'processed' ? 'TRANSFER_REPLY_RESOLVED' : null,
            messageCount: 1,
            messageId: msgId || '',
            messageIds: msgId ? [msgId] : [],
            receivedAt: new Date(msgTimeMs),
            processedAt: replyStatus === 'processed' ? new Date() : null
          };

          recentChats.unshift({
            ...replyPayload,
            receivedAt: new Date()
          });
          if (recentChats.length > 20) recentChats.pop();

          await firebaseAdapter.saveIncomingChat(replyPayload);
          return; // Selesai!
        }

        // Flush buffer lama dari sender ini dulu (kalau ada pesan biasa sebelumnya)
        const existingBufKey = senderPhone || rawJidDigits || remoteJid;
        if (pendingMessageBuffers.has(existingBufKey)) {
          console.log(`[BUFFER FLUSH BEFORE BYPASS] 🔄 Flush buffer lama dari ${senderName} sebelum simpan pesan forwarded/quoted terpisah.`);
          await flushMessageBuffer(existingBufKey);
        }

        // Helper: Deteksi apakah teks adalah screenshot terminal / log / kode program
        // → Fungsi _looksLikeScreenshot() sudah didefinisikan di level global

        const detectOrder = (text, isImg, bRes) => {
          if (bRes && bRes.isOrderDocument) return true;
          const t = (text || '').toLowerCase();

          // FILTER: Abaikan screenshot terminal / log / kode program
          if (_looksLikeScreenshot(t)) return false;
          // FILTER: Abaikan laporan selisih, rekap nota jualan, atau perhitungan biaya
          if (_looksLikeNonPoReportOrCalc(t)) return false;
          // FILTER: Abaikan foto daftar menu restoran / warung makan
          if (isImg && _looksLikeRestaurantMenu(t)) return false;

          // FILTER: Abaikan dokumen faktur fisik Fiva / cetakan dot-matrix nota penjualan (Bukan PO Baru!)
          if (isImg && (t.includes('fiva solo food') || t.includes('putra fiva') || t.includes('diterima oleh') || t.includes('diterima olah') || t.includes('hormat kami'))) {
            return false;
          }

          const hasOrderWord = /\b(po|order|pesanan|pesan|nota|invoice|krm|kirim|antar|muat)\b/i.test(t);
          const hasUnitWord = /\b(k|ktn|karton|dus|box|roll|rol|pack|pak|pcs|bal|ball|bks|bungkus|ikat)\b/i.test(t);
          const hasProductWord = /\b(rolade|rollade|kornet|fiva|sosis|baso|bakso|beres|brs|nugget|tempura|siomay|otak|kaki naga|scallop|miniku)\b/i.test(t);
          const hasQtyPattern = /(?:^|\s|\.\.\.)\d+(?:[.,]\d+)?\s*(k|ktn|karton|dus|box|pack|pak|pcs|bal|ball|roll|rol|bks|bungkus)\b/i.test(t);

          // FILTER: Abaikan pesan instruksi ERP tanpa format order eksplisit
          if (/\b(msk\s*erp|masuk\s*erp|sync\s*erp|input\s*erp|list\s*erp)\b/i.test(t)) {
            if (!/\b(order|pesan|krm|kirim)\b/i.test(t) || !hasQtyPattern) {
              return false;
            }
          }

          if (isImg) {
            // Gambar/Foto WAJIB mengandung kata produk frozen food yang sah!
            // Kata "pesanan" + huruf "k" (dari daftar menu restoran/nota umum) TIDAK BOLEH jadi PO.
            if (hasProductWord && (hasQtyPattern || hasOrderWord || hasUnitWord)) return true;
            return false;
          }

          if (hasOrderWord && (hasProductWord || hasQtyPattern)) return true;
          if (hasUnitWord && (hasQtyPattern || hasProductWord || t.includes('kirim') || t.includes('krm'))) return true;
          if (hasProductWord && (hasQtyPattern || t.includes('kirim') || t.includes('krm') || hasOrderWord || hasUnitWord)) return true;
          if (hasProductWord && /\d+/.test(t)) return true;
          return false;
        };

        const isOrderDetected = detectOrder(cleanText, !!isImageMessage, bankResult);

        const bypassType = isQuotedReply ? 'QUOTED_REPLY' : 'FORWARDED';
        const msgType = isQuotedReply ? 'QUOTED_REPLY' : (isOrderDetected ? 'ORDER_PO' : 'CASUAL_CHAT');

        console.log(`[${bypassType} BYPASS] 🚀 Pesan ${bypassType} dari ${senderName} (+${senderPhone}) dikirim langsung ke Firestore (bypass buffer). Teks: "${cleanText.substring(0, 60)}..."`);

        const bypassPayload = {
          senderJid: remoteJid,
          senderPhone,
          senderName,
          messageText: cleanText,
          isOrderDetected: isQuotedReply ? false : isOrderDetected,
          messageType: msgType,
          status: (msgType === 'CASUAL_CHAT' || msgType === 'QUOTED_REPLY') ? 'dismissed' : 'pending',
          processedAt: (msgType === 'CASUAL_CHAT' || msgType === 'QUOTED_REPLY') ? new Date() : null,
          hasImage: !!isImageMessage,
          imageUrl: imageUrl || null,
          transferInfo: null,
          matchedInvoiceNo: null,
          quotedInvoiceNo: quotedInvoiceNo || null,
          quotedOcrText: quotedOcrText || '',
          quotedImageUrl: quotedImageUrl || null,
          quotedMessageText: quotedMessageText || '',
          quotedStanzaId: quotedStanzaId || null,
          isForwarded: isForwardedMessage,
          isQuotedReply: isQuotedReply,
          caption: rawCaption || '',
          rawOcrText: ocrText || '',
          messageCount: 1,
          messageId: msgId || '',
          messageIds: msgId ? [msgId] : [],
          receivedAt: new Date(msgTimeMs)
        };

        recentChats.unshift({
          ...bypassPayload,
          receivedAt: new Date()
        });
        if (recentChats.length > 20) recentChats.pop();

        const savedBypassId = await firebaseAdapter.saveIncomingChat(bypassPayload);
        bypassPayload.chatDocId = savedBypassId;

        // CEK APAKAH INI QUOTED REPLY UNTUK REVISI / HAPUS ITEM PO?
        if (isQuotedReply && isInteractiveAllowed(senderPhone, remoteJid)) {
          const isRevision = wavisEngine.isQuotedPoRevisionCandidate(cleanText, quotedMessageText, quotedInvoiceNo);
          if (isRevision) {
            const contactRole = getContactRole(senderPhone, remoteJid);
            const isOffice = (contactRole === 'OFFICE');
            if (!isOffice) {
              console.log(`[L-W.A.V.I.S REVISI] ⛔ Quoted reply revisi PO dari ${senderName} DITOLAK (Role: ${contactRole})`);
              setTimeout(async () => {
                try {
                  const res = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
                    `Halo ${senderName}! 👋\n\n` +
                    `Mohon maaf, perubahan pesanan (revisi atau pembatalan item) pada sistem hanya dapat diproses oleh tim internal PT PFS atau langsung melalui Admin / Developer saat aktif kembali ya. Terima kasih! 🙏\n` +
                    `━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
                    `ℹ️ Jika ada keperluan mendesak, silakan tinggalkan pesan di sini, Admin akan membalas segera setelah online. 😊`;
                  await wavisEngine.sendReply(remoteJid, res, null, senderPhone);
                } catch (err) {
                  console.warn('[L-W.A.V.I.S RESTRICTED ERROR]', err.message);
                }
              }, 1000);
              return;
            }

            console.log(`[L-W.A.V.I.S REVISI] 🔄 Menerima quoted reply revisi PO dari ${senderName}: "${cleanText}"`);
            setTimeout(async () => {
              try {
                const replyText = await wavisEngine.handlePoRevision(bypassPayload, senderName);
                if (replyText) {
                  await wavisEngine.sendReply(remoteJid, replyText, null, senderPhone);
                }
              } catch (err) {
                console.error('[L-W.A.V.I.S REVISI ERROR]', err.message);
              }
            }, 1000);
            return; // Selesai diproses oleh engine revisi
          }
        }

        // Autonomous Auto-PO execution untuk pesan forwarded pesanan (khusus Termux saat laptop kasir mati & HANYA kontak KANTOR/OFFICE)
        const forwardedRole = getContactRole(senderPhone, remoteJid);
        if (autoPoEnabled && forwardedRole === 'OFFICE' && bypassPayload.messageType === 'ORDER_PO' && !bypassPayload.isQuotedReply) {
          const DELAY_MS = 2 * 60 * 1000;
          console.log(`[AUTONOMOUS PO] ⏱️ Forwarded order: Menunggu ${DELAY_MS / 1000}s sebelum proses PO otonom...`);
          setTimeout(async () => {
            try {
              const chatDoc = await firebaseAdapter.getChatDocument(savedBypassId);
              if (chatDoc && chatDoc.status === 'processed') {
                console.log(`[AUTONOMOUS PO] ⏭️ Forwarded chat ${savedBypassId} sudah diproses Flutter. SKIP.`);
                return;
              }
              console.log(`[AUTONOMOUS PO] 🤖 Forwarded chat ${savedBypassId} masih pending. Termux proses PO...`);
              await autoPoProcessor.processAutonomousPo(savedBypassId, bypassPayload);
            } catch (err) {
              console.warn('[AUTONOMOUS PO BG ERROR]', err.message);
            }
          }, DELAY_MS);
        } else if (forwardedRole !== 'OFFICE') {
          console.log(`[ROLE GUARD] 🛡️ Pesan forwarded dari ${senderName} (+${senderPhone}) berstatus [${forwardedRole}]. Auto-PO diblokir.`);
          if (!isQuotedReply && isInteractiveAllowed(senderPhone, remoteJid) && !bankResult?.isBankSlip && !_looksLikeScreenshot(cleanText.toLowerCase())) {
            const lastGreetAt = generalGreetingCooldown.get(remoteJid) || 0;
            if (Date.now() - lastGreetAt > 120000) {
              generalGreetingCooldown.set(remoteJid, Date.now());
              setTimeout(async () => {
                try {
                  const res = `🤖 *[L-W.A.V.I.S]*\n_(Lucifax-Whatsapp Assistant Vision Interactive System)_\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n` +
                    `Halo ${senderName}! 👋\n\n` +
                    `Admin / Developer saat ini sedang tidak standby di tempat.\n` +
                    `Namun jangan khawatir! Selagi menunggu beliau online, pesan Anda sudah kami terima dan beliau akan membalas segera setelah aktif kembali ya! 😊`;
                  await wavisEngine.sendReply(remoteJid, res, null, senderPhone);
                } catch (_) {}
              }, 1500);
            }
          }
        }
        return; // Selesai! Langsung keluar agar tidak masuk buffer
      }

      // =========================================================================
      // ALUR PESANAN TEKS BIASA: Tetap menggunakan Debounce Buffer (Jeda 8 detik)
      // =========================================================================
      // CATATAN: Block "CEK SUSULAN TEKS BIASA KE BUKTI TRANSFER PENDING" sudah
      // dihapus permanen karena menyebabkan bug kritis:
      // 1. Teks "p" (atau teks pendek apapun) bisa hijack bukti transfer lama
      // 2. Membuat rule sampah di ai_knowledge_rules yang meracuni customer resolver
      // Transfer slip WAJIB dilunasi hanya via QUOTED REPLY yang eksplisit.
      // =========================================================================
      const detectOrderRegular = (text, isImg, bRes) => {
        if (bRes && bRes.isOrderDocument) return true;
        const t = (text || '').toLowerCase();

        // FILTER: Abaikan screenshot terminal / log / kode program
        if (_looksLikeScreenshot(t)) return false;
        // FILTER: Abaikan laporan selisih, rekap nota jualan, atau perhitungan biaya
        if (_looksLikeNonPoReportOrCalc(t)) return false;
        // FILTER: Abaikan foto daftar menu restoran / warung makan
        if (isImg && _looksLikeRestaurantMenu(t)) return false;

        // FILTER: Abaikan dokumen faktur fisik Fiva / cetakan dot-matrix nota penjualan (Bukan PO Baru!)
        if (isImg && (t.includes('fiva solo food') || t.includes('putra fiva') || t.includes('diterima oleh') || t.includes('diterima olah') || t.includes('hormat kami'))) {
          return false;
        }

        // FILTER: Abaikan pesan instruksi ERP tanpa format order eksplisit
        if (/\b(msk\s*erp|masuk\s*erp|sync\s*erp|input\s*erp|list\s*erp)\b/i.test(t)) {
          if (!/\b(order|pesan|krm|kirim)\b/i.test(t) || !hasQtyPattern) {
            return false;
          }
        }

        // INTERACTIVE GUARD: Teks pertanyaan, query faktur/stok/piutang, atau sapaan BUKAN order PO baru
        if (!isImg) {
          const isQuery = /\b(cek|lihat|tampilkan|kirimkan|info|data|apakah|bisa|revisi|ubah|ganti|piutang|utang|tagihan|stok|ready)\b/i.test(t);
          if (isQuery && !/\b(karton|ktn|dus|box)\s*[:=]/i.test(t)) {
            return false;
          }
        }

        const hasOrderWord = /\b(po|order|pesanan|pesan|nota|invoice)\b/i.test(t);
        const hasUnitWord = /\b(k|ktn|karton|dus|box|roll|rol|pack|pak|pcs|bal|ball|bks|bungkus|ikat)\b/i.test(t);
        const hasProductWord = /\b(rolade|kornet|fiva|sosis|baso|bakso|beres|brs|nugget|tempura|siomay|otak|kaki naga|scallop|miniku)\b/i.test(t);
        const hasQtyPattern = /(?:^|\s|\.\.\.)\d+(?:[.,]\d+)?\s*(k|ktn|karton|dus|box|pack|pak|pcs|bal|ball|roll|rol|bks|bungkus|ikat)\b/i.test(t);
        const hasVerb = /\b(krm|kirim|antar|muat)\b/i.test(t);

        if (isImg) {
          // Gambar/Foto WAJIB mengandung kata produk frozen food yang sah!
          // Kata "pesanan" + huruf "k" (dari daftar menu restoran/nota umum) TIDAK BOLEH jadi PO.
          if (hasProductWord && (hasQtyPattern || hasOrderWord || hasUnitWord)) return true;
          return false;
        }

        // Teks order PO WAJIB memuat nama produk atau unit kuantiti nyata
        if (hasProductWord && (hasQtyPattern || hasVerb || hasOrderWord || hasUnitWord)) return true;
        if (hasUnitWord && hasQtyPattern) return true;
        if (hasOrderWord && (hasProductWord || hasQtyPattern)) return true;
        return false;
      };

      const isOrderDetected = detectOrderRegular(cleanText, !!isImageMessage, bankResult);
      const messageType = isOrderDetected ? 'ORDER_PO' : 'CASUAL_CHAT';

      const isStandaloneCompletePo = (text) => {
        const lines = String(text || '').split(/\r?\n/).map(l => l.trim()).filter(Boolean);
        if (lines.length < 2) return false;
        const qtyUnitRegex = /(?:^|\s|\.\.\.)\d+(?:[.,]\d+)?\s*(k|ktn|krton|krt|karton|dus|box|pack|pak|pcs|pc|bal|ball|roll|rol|q)\b/i;
        const scheduleRegex = /^(krm|kirim|tgl|tanggal|hari|jam|note|catatan|nb)\b/i;
        const firstLine = lines[0];
        if (qtyUnitRegex.test(firstLine) || scheduleRegex.test(firstLine)) return false;
        return lines.slice(1).some(l => qtyUnitRegex.test(l));
      };

      const bufferKey = senderPhone || rawJidDigits || remoteJid;
      const now = Date.now();
      const waitMs = isHistorySync ? 2000 : DEBOUNCE_WAIT_MS;

      if (pendingMessageBuffers.has(bufferKey)) {
        const existingBuf = pendingMessageBuffers.get(bufferKey);
        if (existingBuf.isOrderDetected && isOrderDetected && isStandaloneCompletePo(cleanText)) {
          console.log(`[BUFFER WA SPLIT] ✂️ Pesan baru dari ${senderName} terdeteksi sebagai PO lengkap terpisah. Mem-flush PO sebelumnya dulu...`);
          await flushMessageBuffer(bufferKey);
        }
      }

      if (pendingMessageBuffers.has(bufferKey)) {
        const buf = pendingMessageBuffers.get(bufferKey);
        buf.texts.push(cleanText);
        if (msgId) buf.messageIds.push(msgId);
        buf.isOrderDetected = buf.isOrderDetected || isOrderDetected;
        if (buf.isOrderDetected && buf.messageType === 'CASUAL_CHAT') {
          buf.messageType = 'ORDER_PO';
        }
        if (isImageMessage) {
          buf.hasImage = true;
          if (!buf.imageUrl && imageUrl) buf.imageUrl = imageUrl;
          if (ocrText) buf.rawOcrText = buf.rawOcrText ? `${buf.rawOcrText}\n${ocrText}` : ocrText;
        }
        buf.lastReceivedAt = now;
        // Preserve quotedInvoiceNo from first message that has it
        if (!buf.quotedInvoiceNo && quotedInvoiceNo) {
          buf.quotedInvoiceNo = quotedInvoiceNo;
          buf.quotedOcrText = quotedOcrText;
        }
        if (!buf.quotedMessageText && quotedMessageText) {
          buf.quotedMessageText = quotedMessageText;
          buf.quotedStanzaId = quotedStanzaId;
        }
        if (senderName && senderName !== 'Kontak WhatsApp') {
          buf.senderName = senderName;
        }

        console.log(`[BUFFER WA] 📥 Chat lanjutan dari ${senderName} (+${senderPhone}) diterima. Pesan ke-${buf.texts.length} digabungkan.`);

        if (buf.timer) clearTimeout(buf.timer);

        const totalHold = now - buf.firstReceivedAt;
        const finalWait = totalHold >= MAX_BUFFER_HOLD_MS ? 100 : waitMs;

        buf.timer = setTimeout(async () => {
          await flushMessageBuffer(bufferKey);
        }, finalWait);
      } else {
        console.log(`[BUFFER WA] ⏳ Chat baru dari ${senderName} (+${senderPhone}) [${messageType}]. Menunggu buffer...`);
        const buf = {
          senderJid: remoteJid,
          senderPhone,
          senderName,
          texts: [cleanText],
          messageIds: msgId ? [msgId] : [],
          isOrderDetected,
          messageType,
          hasImage: isImageMessage,
          imageUrl,
          transferInfo: null,
          matchedInvoiceNo: null,
          quotedInvoiceNo: quotedInvoiceNo || null,
          quotedOcrText: quotedOcrText || '',
          quotedImageUrl: quotedImageUrl || null,
          quotedMessageText: quotedMessageText || '',
          quotedStanzaId: quotedStanzaId || null,
          caption: rawCaption,
          rawOcrText: ocrText,
          firstReceivedAt: now,
          lastReceivedAt: now,
          receivedAt: new Date(msgTimeMs),
          timer: null,
        };

        buf.timer = setTimeout(async () => {
          await flushMessageBuffer(bufferKey);
        }, waitMs);

        pendingMessageBuffers.set(bufferKey, buf);
      }
    }

    // 1. Tangkap pesan tertunda saat server offline / restart via history sync
    sock.ev.on('messaging-history.set', async ({ messages }) => {
      if (!Array.isArray(messages) || messages.length === 0) return;
      console.log(`[HISTORY SYNC] 📦 WhatsApp mengirim ${messages.length} riwayat pesan. Memeriksa pesan tertunda saat server offline...`);
      const sorted = [...messages].sort((a, b) => {
        const tA = Number(a.messageTimestamp) || 0;
        const tB = Number(b.messageTimestamp) || 0;
        return tA - tB;
      });
      for (const m of sorted) {
        if (m.key && m.message) {
          storeRawMessage(m.key.remoteJid, m.key.id, m.message);
        }
        try {
          await processSingleMessage(m, true);
        } catch (e) {
          console.warn('[HISTORY SYNC ITEM ERROR]', e.message);
        }
      }
    });

    // 2. Tangkap pesan masuk real-time
    sock.ev.on('messages.upsert', async ({ messages, type }) => {
      if (!Array.isArray(messages)) return;
      const isAppend = (type === 'append');
      for (const m of messages) {
        const jid = m?.key?.remoteJid || '';
        const isNonPrivate = jid.endsWith('@g.us') || jid === 'status@broadcast' || jid.endsWith('@newsletter') || jid.endsWith('@broadcast');
        if (!m?.message && m?.key && !m.key.fromMe && !isNonPrivate) {
          console.log(`[UPSERT STUB] ⚠️ Pesan masuk dari ${jid || '?'} tanpa payload (stubType=${m.messageStubType ?? '-'}).`);
        }
        if (m.key && m.message) {
          storeRawMessage(m.key.remoteJid, m.key.id, m.message);
        }
        try {
          await processSingleMessage(m, isAppend);
        } catch (e) {
          console.error('[UPSERT ERROR]', e.message);
        }
      }
    });
  } catch (err) {
    console.error('[BAILEYS ERROR]', err?.message || err);
    gatewayStatus = 'ERROR';
    isConnecting = false;
    await firebaseAdapter.updateGatewayStatus({
      status: 'ERROR',
      lastDisconnectReason: err.message
    });
    cleanupSocket();
    reconnectTimer = setTimeout(() => {
      startBaileys();
    }, 8000);
  }
}

// Switch & Take-over mechanism: activate Gateway on this device cleanly
async function activateGatewayThisDevice(reason = 'MANUAL') {
  if (!isStandby && gatewayStatus === 'CONNECTED') {
    console.log(`\n[INFO] Perangkat "${DEVICE_NAME}" saat ini SUDAH AKTIF dan terhubung ke WhatsApp.`);
    return;
  }

  console.log(`\n======================================================`);
  console.log(`[TAKE-OVER] 🚀 Mengambil alih Gateway untuk "${DEVICE_NAME}" (${reason})...`);
  console.log(`[TAKE-OVER] 📡 Mengirim sinyal kepemilikan Gateway ke server...`);
  console.log(`======================================================\n`);

  isStandby = false;
  lastClaimTime = Date.now();

  try {
    await firebaseAdapter.claimMaster(INSTANCE_ID, DEVICE_NAME, process.platform);
  } catch (e) {
    console.error('[TAKE-OVER ERROR]', e.message);
  }

  cleanupSocket();
  isConnecting = false;

  // Refresh cache pesan terbaru dari Firestore saat takeover untuk cegah dobel proses
  if (firebaseAdapter && typeof firebaseAdapter.loadRecentMessageIds === 'function') {
    firebaseAdapter.loadRecentMessageIds().then(ids => {
      ids.forEach(id => processedMessageIds.add(id));
      if (ids.size > 0) {
        console.log(`[TAKE-OVER] 🔄 Sinkronisasi ${ids.size} ID pesan klaster dari Firestore.`);
      }
    }).catch(() => {});
  }

  console.log('[TAKE-OVER] ⏳ Jeda aman handover (3.5 detik) agar WhatsApp membersihkan soket perangkat lama dan mencegah BAD MAC...');
  setTimeout(startBaileys, 3500);
}

// Setup interactive stdin listener for instant takeover via Enter key in Termux
try {
  if (process.stdin.setEncoding) {
    process.stdin.setEncoding('utf8');
  }
  if (typeof process.stdin.resume === 'function') {
    process.stdin.resume();
  }
  process.stdin.on('data', async (chunk) => {
    if (isStandby) {
      await activateGatewayThisDevice('TOMBOL ENTER DI TERMINAL');
    } else {
      console.log(`\n[INFO] Perangkat "${DEVICE_NAME}" saat ini sedang AKTIF.`);
      console.log(`👉 Untuk beralih ke HP lain: Buka Termux di HP tersebut lalu tekan [ENTER].\n`);
    }
  });
} catch (e) {
  console.warn('[STDIN WARNING] Tidak dapat mendengarkan input keyboard:', e.message);
}

// Preemption Listener: If another device starts node server.js and claims master, yield immediately
let lastObservedServerClaimMs = 0;
let isInitialMasterSnapshot = true;
let hasBeenConfirmedMaster = false;

async function handleMasterSnapshot(masterData) {
  if (!masterData || !masterData.activeInstanceId) return;

  const claimedTimeMs = masterData.claimedAt?.toDate?.()?.getTime() || 
    (typeof masterData.claimedAt === 'string' ? new Date(masterData.claimedAt).getTime() : 0);

  if (masterData.activeInstanceId === INSTANCE_ID) {
    isInitialMasterSnapshot = false;
    hasBeenConfirmedMaster = true;
    if (claimedTimeMs > lastObservedServerClaimMs) {
      lastObservedServerClaimMs = claimedTimeMs;
    }
    return;
  }

  // Masa tenggang singkat (2.5 detik) saat perangkat ini baru saja mengirim sinyal TAKE-OVER (in-flight)
  if (Date.now() - lastClaimTime < 2500) {
    return;
  }

  // Jika perangkat ini belum pernah terkonfirmasi sebagai Master (snapshot awal sebelum startup claimMaster selesai)
  if (!hasBeenConfirmedMaster) {
    if (isInitialMasterSnapshot) {
      isInitialMasterSnapshot = false;
      if (claimedTimeMs > lastObservedServerClaimMs) {
        lastObservedServerClaimMs = claimedTimeMs;
      }
      return;
    }
    if (claimedTimeMs > 0 && claimedTimeMs <= lastObservedServerClaimMs) {
      return;
    }
  }

  if (claimedTimeMs > lastObservedServerClaimMs) {
    lastObservedServerClaimMs = claimedTimeMs;
  }
  hasBeenConfirmedMaster = false;

  if (!isStandby) {
    console.log(`\n======================================================`);
    console.log(`[AUTO-YIELD] ⚠️ Terdeteksi "${masterData.activeDeviceName || 'Perangkat Lain'}" baru saja mengambil alih Gateway!`);
    console.log(`[AUTO-YIELD] 💤 Menutup koneksi WhatsApp dan masuk ke mode STANDBY agar tidak terjadi bentrok.`);
    console.log(`👉 Ingin beralih ke HP ini lagi? Cukup tekan [ENTER] di layar ini kapan saja!`);
    console.log(`======================================================\x07\n`);
    isStandby = true;
    cleanupSocket();
    gatewayStatus = 'STANDBY';
    isConnecting = false;
    await firebaseAdapter.updateGatewayStatus({
      status: 'STANDBY',
      standbyDevice: DEVICE_NAME
    });
  }
}

firebaseAdapter.listenToMaster(INSTANCE_ID, handleMasterSnapshot);

// Listen to commands from Flutter via Firestore
let restartDebounceTimer = null;
firebaseAdapter.listenToCommands(async (cmd, data) => {
  console.log(`[COMMAND DITERIMA DARI FLUTTER]: ${cmd}`, data || '');
  if (cmd === 'SWITCH_TO') {
    const targetId = data?.targetInstanceId;
    const targetName = data?.targetDeviceName;
    const details = getDeviceDetails();
    const isTarget = (targetId && targetId === INSTANCE_ID) ||
                     (targetName && (targetName === DEVICE_NAME || targetName === details.fullModelName));

    if (isTarget) {
      console.log(`[COMMAND SWITCH_TO] 🎯 Perangkat ini dipilih secara spesifik dari Website untuk diaktifkan!`);
      await activateGatewayThisDevice('WEBSITE TARGETED SWITCH');
    } else {
      console.log(`[COMMAND SWITCH_TO] Instruksi ditujukan untuk perangkat lain (${targetName || targetId}), perangkat ini tetap STANDBY.`);
    }
  } else if (cmd === 'SWITCH_DEVICE' || cmd === 'SWITCH_GATEWAY') {
    if (isStandby) {
      console.log(`[COMMAND] Menerima instruksi alih perangkat dari Website/App untuk mengaktifkan "${DEVICE_NAME}"!`);
      await activateGatewayThisDevice('WEBSITE COMMAND');
    } else {
      console.log(`[COMMAND] Perangkat "${DEVICE_NAME}" sudah aktif, mengabaikan sinyal switch.`);
    }
  } else if (cmd === 'RESTART') {
    if (isStandby) {
      console.log('[COMMAND RESTART] Perangkat ini dalam mode STANDBY, abaikan restart agar tidak bentrok.');
      return;
    }
    if (restartDebounceTimer) {
      console.log('[COMMAND RESTART] Mengabaikan perintah restart ganda yang beruntun...');
      return;
    }
    restartDebounceTimer = setTimeout(() => {
      restartDebounceTimer = null;
    }, 5000);

    isStandby = false;
    lastClaimTime = Date.now();
    await firebaseAdapter.claimMaster(INSTANCE_ID, DEVICE_NAME, process.platform);
    cleanupSocket();
    isConnecting = false;
    setTimeout(startBaileys, 1500);
  } else if (cmd === 'LOGOUT') {
    cleanupSocket();
    try {
      fs.rmSync(AUTH_DIR, { recursive: true, force: true });
    } catch (_) {}
    gatewayStatus = 'DISCONNECTED';
    await firebaseAdapter.updateGatewayStatus({
      status: 'DISCONNECTED',
      qrCode: null,
      phone: null,
      pushName: null,
      lastDisconnectReason: 'MANUAL_LOGOUT'
    });
    isConnecting = false;
    setTimeout(startBaileys, 2000);
  } else if (cmd === 'CHECK_UPDATE' || cmd === 'FORCE_UPDATE') {
    if (isStandby) {
      console.log(`[COMMAND ${cmd}] Perangkat ini STANDBY, dilewati.`);
      return;
    }
    console.log(`[COMMAND ${cmd}] 🔄 Memeriksa & menarik update gateway dari GitHub atas perintah Website/App...`);
    await firebaseAdapter.updateGatewaySession({
      lastRemoteCommandResult: 'Sedang memeriksa versi terbaru di GitHub...',
      lastRemoteCommandAt: new Date(),
    }).catch(() => {});
    await checkForUpdates(true);
  } else if (cmd === 'REBOOT_GATEWAY') {
    if (isStandby) {
      console.log('[COMMAND REBOOT_GATEWAY] Perangkat ini STANDBY, dilewati.');
      return;
    }
    console.log('[COMMAND REBOOT_GATEWAY] 🔁 Merestart proses Node.js gateway via loop start.sh (exit code 42)...');
    await firebaseAdapter.updateGatewaySession({
      lastRemoteCommandResult: 'Merestart proses Gateway Termux...',
      lastRemoteCommandAt: new Date(),
    }).catch(() => {});
    try {
      await Promise.race([
        flushAllBuffers().catch(() => {}),
        new Promise(r => setTimeout(r, 1200)),
      ]);
    } catch (_) {}
    cleanupSocket();
    setTimeout(() => process.exit(42), 800);
  } else if (cmd === 'REFRESH_CACHE') {
    if (isStandby) {
      console.log('[COMMAND REFRESH_CACHE] Perangkat ini STANDBY, dilewati.');
      return;
    }
    console.log('[COMMAND REFRESH_CACHE] 🔄 Menyegarkan cache Master Data (Produk, Pelanggan, AI Knowledge)...');
    if (autoPoProcessor) {
      await autoPoProcessor.refreshCacheIfNeeded(true);
      const prodCount = (autoPoProcessor.cachedProducts || []).length;
      const custCount = (autoPoProcessor.cachedCustomers || []).length;
      const ruleCount = (autoPoProcessor.cachedRules || []).length;
      await firebaseAdapter.updateGatewaySession({
        lastRemoteCommandResult: `Sync berhasil: ${prodCount} produk, ${custCount} pelanggan, ${ruleCount} aturan`,
        lastRemoteCommandAt: new Date(),
      }).catch(() => {});
    }
  } else if (cmd === 'TRAIN_TRANSFER_PROFILES') {
    if (isStandby) {
      console.log('[COMMAND TRAIN_TRANSFER_PROFILES] Perangkat ini STANDBY, dilewati.');
      return;
    }
    console.log('[ONNX TRAIN] 🧠 Memulai pelatihan profil bukti transfer dari riwayat Kartu Piutang...');
    try {
      const summary = await firebaseAdapter.trainProfilesFromLedger(async (prog) => {
        await firebaseAdapter.updateGatewayStatus({ onnxTrainProgress: prog }).catch(() => {});
      });
      console.log(`[ONNX TRAIN DONE] ✅ Selesai: ${summary.learned}/${summary.total} foto dipelajari untuk ${summary.customers} customer.`);
    } catch (trainErr) {
      console.error('[ONNX TRAIN ERROR]', trainErr.message);
      await firebaseAdapter.updateGatewayStatus({
        onnxTrainProgress: { status: 'error', error: trainErr.message }
      }).catch(() => {});
    }
  } else if (cmd === 'SEND_ERP_WA_LIST') {
    if (isStandby || gatewayStatus !== 'CONNECTED' || !currentSock) {
      console.warn('[COMMAND SEND_ERP_WA_LIST] ⚠️ Gateway sedang STANDBY / tidak terhubung. Perintah dilewati.');
      return;
    }

    let cleanP = String(data?.phone || '').replace(/\D/g, '');
    if (cleanP.startsWith('08')) cleanP = '628' + cleanP.slice(2);
    else if (cleanP.startsWith('8')) cleanP = '62' + cleanP;
    if (!cleanP) {
      console.warn('[COMMAND SEND_ERP_WA_LIST] ⚠️ Nomor WhatsApp tujuan kosong.');
      return;
    }

    const targetJid = phoneToLidMap.has(cleanP)
      ? `${phoneToLidMap.get(cleanP)}@lid`
      : `${cleanP}@s.whatsapp.net`;
    const textToSend = String(data?.text || '').trim();
    const includePdf = Boolean(data?.includePdf);
    const invoiceNos = Array.isArray(data?.invoiceNos) ? data.invoiceNos : [];

    console.log(`[COMMAND SEND_ERP_WA_LIST] 🚀 Mengirim List ERP ke +${cleanP} (${targetJid}) | PDF: ${includePdf ? invoiceNos.length : 0} file...`);

    if (textToSend) {
      await wavisEngine.sendReply(targetJid, textToSend, null, cleanP);
    }

    let sentPdfCount = 0;
    let failedPdfCount = 0;

    if (includePdf && invoiceNos.length > 0) {
      const db = firebaseAdapter.db || firebaseAdapter.clientDb;
      for (const rawInvNo of invoiceNos) {
        const invNo = String(rawInvNo).replace(/^#/, '').trim();
        if (!invNo) continue;

        try {
          // Jeda aman antar file agar tidak terkena spam limit WhatsApp
          await new Promise(r => setTimeout(r, 1500));

          let invData = null;
          if (db) {
            if (firebaseAdapter.mode === 'admin') {
              const snap = await db.collection('transactions').doc(invNo).get();
              if (snap.exists) {
                invData = snap.data();
              } else {
                const qSnap = await db.collection('transactions').where('invoiceNo', '==', invNo).limit(1).get();
                if (!qSnap.empty) invData = qSnap.docs[0].data();
              }
            } else if (firebaseAdapter.clientSdk) {
              const { doc, getDoc, collection, query, where, getDocs, limit } = firebaseAdapter.clientSdk;
              const snap = await getDoc(doc(db, 'transactions', invNo));
              if (snap.exists()) {
                invData = snap.data();
              } else {
                const qSnap = await getDocs(query(collection(db, 'transactions'), where('invoiceNo', '==', invNo), limit(1)));
                if (!qSnap.empty) invData = qSnap.docs[0].data();
              }
            }
          }

          if (!invData) {
            console.warn(`[COMMAND SEND_ERP_WA_LIST] ⚠️ Transaksi #${invNo} tidak ditemukan di Firestore.`);
            failedPdfCount++;
            continue;
          }

          if (!invData.invoiceNo) invData.invoiceNo = invNo;
          if (invData.note && invData.note.toLowerCase().includes('revisi wa l-w.a.v.i.s')) {
            invData.note = '';
          }

          const pdfBuffer = WavisPdfGenerator.generateInvoicePdf(invData);
          const custDisplay = invData.aliasName ? `${invData.aliasName} (${invData.customerName})` : (invData.customerName || 'Pelanggan');
          const safeCust = custDisplay.replace(/[^a-zA-Z0-9_-]/g, '_').replace(/_+/g, '_').slice(0, 30);
          const fileName = `Invoice_#${invNo}_${safeCust}.pdf`;
          const caption = `📄 *Faktur #${invNo}* • ${custDisplay}\nTotal: Rp ${Math.round(invData.grandTotal || 0).toLocaleString('id-ID')}`;

          const ok = await wavisEngine.sendDocumentReply(
            targetJid,
            { buffer: pdfBuffer, mimetype: 'application/pdf', fileName, caption },
            caption,
            null,
            cleanP
          );
          if (ok) sentPdfCount++;
          else failedPdfCount++;
        } catch (pdfErr) {
          console.error(`[COMMAND SEND_ERP_WA_LIST ERROR] Gagal kirim PDF #${invNo}:`, pdfErr.message);
          failedPdfCount++;
        }
      }
    }

    console.log(`[COMMAND SEND_ERP_WA_LIST] ✅ Selesai kirim ke +${cleanP} (PDF terkirim: ${sentPdfCount}, gagal: ${failedPdfCount}).`);
  } else if (cmd === 'SEND_DOCUMENT_FILES') {
    if (isStandby || gatewayStatus !== 'CONNECTED' || !currentSock) {
      console.warn('[COMMAND SEND_DOCUMENT_FILES] ⚠️ Gateway sedang STANDBY / tidak terhubung. Perintah dilewati.');
      return;
    }

    let cleanP = String(data?.phone || '').replace(/\D/g, '');
    if (cleanP.startsWith('08')) cleanP = '628' + cleanP.slice(2);
    else if (cleanP.startsWith('8')) cleanP = '62' + cleanP;
    if (!cleanP) {
      console.warn('[COMMAND SEND_DOCUMENT_FILES] ⚠️ Nomor WhatsApp tujuan kosong.');
      return;
    }

    const targetJid = phoneToLidMap.has(cleanP)
      ? `${phoneToLidMap.get(cleanP)}@lid`
      : `${cleanP}@s.whatsapp.net`;
    const textToSend = String(data?.text || '').trim();
    const attachments = Array.isArray(data?.attachments) ? data.attachments : [];

    // Cara A: Jika hanya ada 1 lampiran + teks pengantar, jadikan teks sebagai caption lampiran tersebut (1 chat utuh).
    // Jika 0 lampiran atau >= 2 lampiran, kirim teks pengantar terpisah di atas lalu susul semua file di bawahnya.
    const mergeSingleCaption = attachments.length === 1 && Boolean(textToSend);

    console.log(`[COMMAND SEND_DOCUMENT_FILES] 🚀 Mengirim pesan + ${attachments.length} dokumen ke +${cleanP} (${targetJid}) [Mode: ${mergeSingleCaption ? '1-Chat Caption' : 'Header + Lampiran'}]...`);

    if (textToSend && !mergeSingleCaption) {
      await wavisEngine.sendReply(targetJid, textToSend, null, cleanP);
    }

    let sentCount = 0;
    let failedCount = 0;
    for (const att of attachments) {
      try {
        if (!att || !att.base64) {
          failedCount++;
          continue;
        }
        if (!mergeSingleCaption) {
          await new Promise(r => setTimeout(r, 1500));
        }
        const buf = Buffer.from(String(att.base64), 'base64');
        if (buf.length === 0) {
          failedCount++;
          continue;
        }
        const fileName = String(att.fileName || 'Laporan.pdf').trim();
        const mimetype = String(att.mimetype || 'application/pdf').trim();
        const caption = mergeSingleCaption ? textToSend : String(att.caption || '').trim();
        const sendAs = String(att.sendAs || 'document').toLowerCase();

        const ok = sendAs === 'image'
          ? await wavisEngine.sendImageReply(
              targetJid,
              { buffer: buf, mimetype, fileName, caption },
              caption,
              null,
              cleanP
            )
          : await wavisEngine.sendDocumentReply(
              targetJid,
              { buffer: buf, mimetype, fileName, caption },
              caption,
              null,
              cleanP
            );
        if (ok) sentCount++;
        else failedCount++;
      } catch (docErr) {
        console.error('[COMMAND SEND_DOCUMENT_FILES ERROR]', docErr.message);
        failedCount++;
      }
    }

    if (mergeSingleCaption && sentCount === 0 && textToSend) {
      await wavisEngine.sendReply(targetJid, textToSend, null, cleanP);
    }

    console.log(`[COMMAND SEND_DOCUMENT_FILES] ✅ Selesai kirim ke +${cleanP} (terkirim: ${sentCount}, gagal: ${failedCount}).`);
  } else if (cmd === 'SEND_PAYMENT_CONFIRMATION') {
    await sendTransferPaymentConfirmationIfOffice({
      invoiceNo: data?.invoiceNo,
      invoiceNos: Array.isArray(data?.invoiceNos) ? data.invoiceNos : null,
      amount: Number(data?.amount) || 0,
      bank: data?.bank || 'TRANSFER',
      isPartial: Boolean(data?.isPartial),
      remaining: Number(data?.remaining) || 0,
      senderJid: data?.senderJid || '',
      senderPhone: data?.senderPhone || '',
      senderName: data?.senderName || 'Kak'
    });
    if (data?.imageUrl && (data?.customerId || data?.customerName)) {
      firebaseAdapter.learnFromStorageUrl({
        customerId: data?.customerId || '',
        customerName: data?.customerName || '',
        imageUrl: data?.imageUrl || '',
        invoiceNo: data?.invoiceNo || '',
        bankHint: data?.bank || '',
      }).catch(() => {});
    }
  }
});

// ==========================================
// REST API & WEB DASHBOARD ENDPOINTS
// ==========================================

function maskPhone(phone) {
  if (!phone) return null;
  const s = String(phone);
  if (s.length <= 6) return '*'.repeat(s.length);
  return `${s.slice(0, 4)}${'*'.repeat(s.length - 7)}${s.slice(-3)}`;
}

function maskPushName(name) {
  if (!name) return null;
  const s = String(name).trim();
  if (s.length <= 2) return '*'.repeat(s.length);
  return `${s.slice(0, 2)}${'*'.repeat(Math.min(6, s.length - 2))}`;
}

app.get('/api/status', (req, res) => {
  res.json({
    status: gatewayStatus,
    phone: maskPhone(connectedUser?.phone),
    pushName: maskPushName(connectedUser?.pushName),
    hasQr: !!currentQrDataUrl,
    recentChatsCount: recentChats.length,
    timestamp: new Date()
  });
});

app.get('/api/qr', requireLocalApiToken, (req, res) => {
  res.json({
    status: gatewayStatus,
    qrCode: currentQrDataUrl
  });
});

app.post('/api/restart', requireLocalApiToken, (req, res) => {
  cleanupSocket();
  isConnecting = false;

  // Refresh cache pesan terbaru dari Firestore saat takeover untuk cegah dobel proses
  if (firebaseAdapter && typeof firebaseAdapter.loadRecentMessageIds === 'function') {
    firebaseAdapter.loadRecentMessageIds().then(ids => {
      ids.forEach(id => processedMessageIds.add(id));
      if (ids.size > 0) {
        console.log(`[TAKE-OVER] 🔄 Sinkronisasi ${ids.size} ID pesan klaster dari Firestore.`);
      }
    }).catch(() => {});
  }

  console.log('[TAKE-OVER] ⏳ Jeda aman handover (3.5 detik) agar WhatsApp membersihkan soket perangkat lama dan mencegah BAD MAC...');
  setTimeout(startBaileys, 3500);
  res.json({ success: true, message: 'Gateway direstart.' });
});

app.post('/api/logout', requireLocalApiToken, async (req, res) => {
  cleanupSocket();
  try { fs.rmSync(AUTH_DIR, { recursive: true, force: true }); } catch (_) {}
  isConnecting = false;
  setTimeout(startBaileys, 2000);
  res.json({ success: true, message: 'Sesi di-logout dan dihapus.' });
});

// Endpoint untuk simulasi pesan masuk saat dev / testing
app.post('/api/simulate-chat', requireLocalApiToken, async (req, res) => {
  const { senderName, senderPhone, text } = req.body;
  if (!text) return res.status(400).json({ error: 'Field "text" wajib diisi' });

  const payload = {
    senderJid: `${senderPhone || '6281234567890'}@s.whatsapp.net`,
    senderPhone: senderPhone || '6281234567890',
    senderName: senderName || 'Pak BC (Simulasi Dev)',
    messageText: text,
    isOrderDetected: true
  };

  const docId = await firebaseAdapter.saveIncomingChat(payload);
  recentChats.unshift({ ...payload, receivedAt: new Date() });
  res.json({ success: true, docId, message: 'Simulasi pesan berhasil disimpan ke Firestore!' });
});

// Endpoint Scanning Bukti Transfer via AI OCR (Dipanggil oleh Web / Mobile Admin)
app.post('/api/scan-receipt', requireLocalApiToken, async (req, res) => {
  try {
    const { imageBase64, imageBuffer } = req.body;
    let buf = null;
    if (imageBase64) {
      const cleanBase64 = imageBase64.replace(/^data:image\/\w+;base64,/, '');
      buf = Buffer.from(cleanBase64, 'base64');
    } else if (imageBuffer) {
      buf = Buffer.from(imageBuffer);
    }
    if (!buf || buf.length === 0) {
      return res.status(400).json({ success: false, error: 'Tidak ada data gambar untuk di-scan' });
    }

    console.log(`[API SCAN RECEIPT] 🔍 Menerima permintaan scan struk (${Math.round(buf.length / 1024)} KB)...`);
    const ocrRes = await ocrEngine.recognizeImage(buf);
    const ocrText = (ocrRes?.text || '').trim();
    const bankResult = bankSlipParser.parseBankReceipt(ocrText);

    console.log(`[API SCAN RECEIPT] ✅ Berhasil scan: Bank ${bankResult.bank || 'Unknown'} | Rp ${(bankResult.amount || 0).toLocaleString('id-ID')} | Ref: ${bankResult.refNumber || '-'}`);

    return res.json({
      success: true,
      rawOcrText: ocrText,
      ...bankResult
    });
  } catch (err) {
    console.error('[API SCAN RECEIPT ERROR]:', err.message);
    return res.status(500).json({ success: false, error: err.message });
  }
});

// Listener antrean OCR dari Firestore (untuk web client yang mengakses dari jaringan luar)
try {
  if (firebaseAdapter && typeof firebaseAdapter.listenToOcrRequests === 'function') {
    firebaseAdapter.listenToOcrRequests(async (data, reqId) => {
      const { imageBase64 } = data || {};
      if (!imageBase64) throw new Error('Tidak ada imageBase64');
      const cleanBase64 = imageBase64.replace(/^data:image\/\w+;base64,/, '');
      const buf = Buffer.from(cleanBase64, 'base64');
      const startedAt = Date.now();
      console.log(`[OCR QUEUE] 📥 Memproses request OCR Web #${(reqId || '').slice(0, 6)} (${Math.round(buf.length / 1024)} KB)...`);
      const ocrRes = await ocrEngine.recognizeImage(buf);
      const ocrText = (ocrRes?.text || '').trim();
      const bankResult = bankSlipParser.parseBankReceipt(ocrText);
      const elapsedSec = ((Date.now() - startedAt) / 1000).toFixed(1);
      console.log(`[OCR QUEUE] ✅ Selesai #${(reqId || '').slice(0, 6)} dalam ${elapsedSec}s (${ocrText.length} karakter).`);
      return {
        rawOcrText: ocrText,
        ...bankResult
      };
    });
    console.log('[OCR QUEUE] 👂 Mendengarkan antrean ocr_requests dari Firestore untuk Web Admin.');

    // Pre-warm Tesseract OCR worker diam-diam agar scan foto pertama dari Web tidak terkena cold-start timeout
    setTimeout(() => {
      if (ocrEngine && typeof ocrEngine.getWorker === 'function') {
        ocrEngine.getWorker().catch(() => {});
      }
    }, 8000);
  }
} catch (e) {
  console.warn('[OCR QUEUE NOTICE]:', e.message);
}

// HTML Dashboard
app.get('/', (req, res) => {
  const html = `
<!DOCTYPE html>
<html lang="id">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Lucifax-PFS WhatsApp Gateway</title>
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; background: #0f172a; color: #f8fafc; margin: 0; padding: 30px; }
    .card { background: #1e293b; border-radius: 12px; padding: 24px; max-width: 650px; margin: 0 auto; box-shadow: 0 10px 25px rgba(0,0,0,0.5); border: 1px solid #334155; }
    h1 { font-size: 20px; margin-top: 0; display: flex; align-items: center; gap: 10px; color: #38bdf8; }
    .badge { display: inline-block; padding: 6px 12px; border-radius: 20px; font-weight: bold; font-size: 13px; }
    .badge-connected { background: #065f46; color: #34d399; }
    .badge-qr { background: #78350f; color: #fbbf24; }
    .badge-disconnected { background: #7f1d1d; color: #f87171; }
    .qr-container { text-align: center; margin: 25px 0; background: #ffffff; padding: 15px; border-radius: 12px; display: inline-block; }
    .btn { background: #0284c7; color: white; border: none; padding: 10px 18px; border-radius: 8px; font-weight: bold; cursor: pointer; text-decoration: none; display: inline-block; margin-right: 8px; }
    .btn-danger { background: #dc2626; }
    .instructions { font-size: 13px; color: #94a3b8; line-height: 1.6; margin: 15px 0; }
  </style>
  <script>
    setTimeout(() => { if (document.getElementById('status-tag').dataset.status !== 'CONNECTED') location.reload(); }, 6000);
  </script>
</head>
<body>
  <div class="card">
    <h1>📱 Lucifax-PFS WhatsApp Gateway</h1>
    <p>Status Gateway: 
      <span id="status-tag" data-status="${gatewayStatus}" class="badge ${gatewayStatus === 'CONNECTED' ? 'badge-connected' : (gatewayStatus === 'QR_READY' ? 'badge-qr' : 'badge-disconnected')}">
        ${gatewayStatus}
      </span>
    </p>

    ${gatewayStatus === 'CONNECTED' ? `
      <div style="background: #064e3b; border: 1px solid #059669; padding: 16px; border-radius: 10px; margin: 20px 0;">
        <h3 style="margin: 0 0 6px 0; color: #6ee7b7;">✅ Perangkat Terhubung!</h3>
        <p style="margin: 0; color: #a7f3d0; font-size: 14px;">Nomor WA: <strong>+${maskPhone(connectedUser?.phone) || ''}</strong> (${maskPushName(connectedUser?.pushName) || ''})</p>
        <p style="margin: 6px 0 0 0; color: #6ee7b7; font-size: 12px;">Gateway aktif mendengarkan chat dari Pak BC dan otomatis menginput ke sistem sebagai antrean PO.</p>
      </div>
    ` : ''}

    ${gatewayStatus === 'QR_READY' && currentQrDataUrl ? `
      <div style="text-align: center;">
        <div class="qr-container">
          <img src="${currentQrDataUrl}" alt="Scan QR Code" style="width: 280px; height: 280px;" />
        </div>
        <div class="instructions">
          1. Buka WhatsApp di Ponsel Anda<br>
          2. Masuk ke <strong>Menu (titik 3) > Perangkat Tertaut</strong><br>
          3. Ketuk <strong>Tautkan Perangkat</strong> dan arahkan kamera ke QR di atas.
        </div>
      </div>
    ` : ''}

    <div style="margin-top: 25px;">
      <button class="btn" onclick="fetch('/api/restart', {method:'POST'}).then(() => location.reload())">🔄 Restart Gateway</button>
      <button class="btn btn-danger" onclick="if(confirm('Logout perangkat ini?')) fetch('/api/logout', {method:'POST'}).then(() => location.reload())">🚪 Putuskan Sesi / Logout</button>
    </div>
  </div>
</body>
</html>
  `;
  res.send(html);
});

// Start Express server & Baileys (terikat hanya ke 127.0.0.1 / localhost)
app.listen(PORT, HOST, () => {
  console.log(`[WA GATEWAY SERVER] 🚀 v${GATEWAY_VERSION} | Berjalan di http://${HOST}:${PORT}`);
  console.log(`[SECURITY] 🔒 API lokal terkunci di ${HOST}:${PORT} (Token sesi acak + CORS ketat aktif)`);
  printAllVersions();
  startBaileys();
  // Auto-update checker: cek setiap 15 menit apakah ada versi baru di GitHub
  setTimeout(checkForUpdates, 10000);
  setInterval(checkForUpdates, 15 * 60 * 1000);
});

// ============================================================
// VERSION DISPLAY & AUTO-UPDATE CHECKER
// ============================================================

function printAllVersions() {
  try {
    const versionFile = path.join(__dirname, 'version.json');
    if (fs.existsSync(versionFile)) {
      const vInfo = JSON.parse(fs.readFileSync(versionFile, 'utf8'));
      console.log(`\n╔══════════════════════════════════════════════════╗`);
      console.log(`║  L-W.A.V.I.S • Lucifax-PFS Gateway v${vInfo.gateway || GATEWAY_VERSION}     ║`);
      console.log(`╠══════════════════════════════════════════════════╣`);
      if (vInfo.files) {
        for (const [file, ver] of Object.entries(vInfo.files)) {
          const padFile = file.padEnd(32);
          console.log(`║  ${padFile} v${ver}       ║`);
        }
      }
      console.log(`╠══════════════════════════════════════════════════╣`);
      console.log(`║  Updated: ${(vInfo.updatedAt || '-').padEnd(38)}║`);
      console.log(`╚══════════════════════════════════════════════════╝\n`);
    } else {
      console.log(`[VERSION] ⚠️ version.json tidak ditemukan. Jalankan update untuk mendapatkannya.`);
    }
  } catch (e) {
    console.warn('[VERSION] Gagal membaca version.json:', e.message);
  }
}

let isSelfUpdating = false;

async function performSelfUpdate(remote) {
  if (isSelfUpdating) return;
  if (pendingMessageBuffers.size > 0) {
    console.log(`[AUTO-UPDATE] ⏳ Menunda update 15 detik karena ada ${pendingMessageBuffers.size} antrean pesan aktif...`);
    setTimeout(() => performSelfUpdate(remote), 15000);
    return;
  }

  isSelfUpdating = true;
  const repoBase = 'https://raw.githubusercontent.com/Lucifer-pw/LUCIFAX-PFS/main/wa-gateway';
  const cacheBust = `?t=${Date.now()}`;
  const filesToUpdate = [
    'server.js',
    'autonomous-po-processor.js',
    'wavis-interactive-engine.js',
    'wavis-pdf-generator.js',
    'fiva-logo.bin',
    'firebase-adapter.js',
    'notification-dispatcher.js',
    'ocr-engine.js',
    'bank-slip-parser.js',
    'onnx-visual-matcher.js',
    'package.json',
    'test-wavis-engine.js',
    'update.sh',
    'update.bat',
    'start.sh',
    'start-gateway.bat',
  ];

  console.log(`[AUTO-UPDATE] ⬇️ Mengunduh otomatis gateway v${remote.gateway} dari GitHub...`);

  try {
    const tmpMap = [];
    for (const fileName of filesToUpdate) {
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 20000);
      const resp = await fetch(`${repoBase}/${fileName}${cacheBust}`, {
        signal: controller.signal,
        headers: { 'User-Agent': 'Lucifax-Gateway' }
      });
      clearTimeout(timer);
      if (!resp.ok) {
        throw new Error(`HTTP ${resp.status} saat mengunduh ${fileName}`);
      }
      const buf = Buffer.from(await resp.arrayBuffer());
      if (buf.length === 0) {
        throw new Error(`File kosong saat mengunduh ${fileName}`);
      }
      const tmpPath = path.join(__dirname, `${fileName}.upd.tmp`);
      fs.writeFileSync(tmpPath, buf);
      tmpMap.push({ fileName, tmpPath });
    }

    // Download & validate version.json last
    const vResp = await fetch(`${repoBase}/version.json${cacheBust}`, {
      headers: { 'User-Agent': 'Lucifax-Gateway' }
    });
    if (!vResp.ok) throw new Error(`HTTP ${vResp.status} saat mengunduh version.json`);
    const vText = await vResp.text();
    JSON.parse(vText); // Ensure valid JSON
    const vTmp = path.join(__dirname, 'version.json.upd.tmp');
    fs.writeFileSync(vTmp, vText, 'utf8');
    tmpMap.push({ fileName: 'version.json', tmpPath: vTmp });

    // Atomically move .upd.tmp -> target files
    for (const { fileName, tmpPath } of tmpMap) {
      const destPath = path.join(__dirname, fileName);
      fs.renameSync(tmpPath, destPath);
      if (fileName.endsWith('.sh') && process.platform !== 'win32') {
        try { fs.chmodSync(destPath, 0o755); } catch (_) {}
      }
    }

    console.log(`[AUTO-UPDATE] ✅ Berhasil mengunduh v${remote.gateway}! Merestart gateway secara otomatis...`);
    try {
      await firebaseAdapter.updateGatewaySession({
        updateAvailable: false,
        currentVersion: remote.gateway,
        latestVersion: remote.gateway,
        updateChangelog: remote.changelog || '',
        lastRemoteCommandResult: `Berhasil update otomatis ke v${remote.gateway}, merestart...`,
        lastRemoteCommandAt: new Date(),
        autoUpdatedAt: new Date()
      });
    } catch (_) {}

    cleanupSocket();
    setTimeout(() => process.exit(42), 1000);
  } catch (err) {
    isSelfUpdating = false;
    console.warn(`[AUTO-UPDATE] ⚠️ Gagal auto-update (${err.message}). Akan dicoba lagi siklus berikutnya.`);
    // Clean up any leftover .upd.tmp files
    try {
      for (const f of fs.readdirSync(__dirname)) {
        if (f.endsWith('.upd.tmp')) {
          fs.unlinkSync(path.join(__dirname, f));
        }
      }
    } catch (_) {}
  }
}

async function checkForUpdates(isManualTrigger = false) {
  try {
    const https = require('https');
    const remoteUrl = `https://raw.githubusercontent.com/Lucifer-pw/LUCIFAX-PFS/main/wa-gateway/version.json?t=${Date.now()}`;
    const reqHeaders = { 'User-Agent': 'Lucifax-Gateway', 'Cache-Control': 'no-cache' };

    const remoteData = await new Promise((resolve, reject) => {
      https.get(remoteUrl, { headers: reqHeaders }, (res) => {
        if (res.statusCode === 301 || res.statusCode === 302) {
          https.get(res.headers.location, { headers: reqHeaders }, (res2) => {
            let data = '';
            res2.on('data', chunk => data += chunk);
            res2.on('end', () => resolve(data));
          }).on('error', reject);
          return;
        }
        let data = '';
        res.on('data', chunk => data += chunk);
        res.on('end', () => resolve(data));
      }).on('error', reject);
    });

    const remote = JSON.parse(remoteData);
    const localVersionFile = path.join(__dirname, 'version.json');
    let local = { gateway: '0.0.0', files: {} };
    if (fs.existsSync(localVersionFile)) {
      local = JSON.parse(fs.readFileSync(localVersionFile, 'utf8'));
    }

    if (remote.gateway !== local.gateway) {
      console.log(`\n╔══════════════════════════════════════════════════╗`);
      console.log(`║  🔔 UPDATE TERSEDIA!                             ║`);
      console.log(`║  Lokal : v${(local.gateway || '?').padEnd(38)}║`);
      console.log(`║  Remote: v${(remote.gateway || '?').padEnd(38)}║`);
      console.log(`║  ${(remote.changelog || '').substring(0, 48).padEnd(48)}║`);
      console.log(`╠══════════════════════════════════════════════════╣`);
      if (process.platform === 'win32') {
        console.log(`║  👉 Di Windows: Cukup jalankan update.bat        ║`);
      } else {
        console.log(`║  👉 Di Termux:  cd ~/wa-gateway && ./update.sh   ║`);
      }
      console.log(`╚══════════════════════════════════════════════════╝\n`);

      // Simpan info update ke Firestore agar bisa dibaca oleh app Flutter
      try {
        await firebaseAdapter.updateGatewaySession({
          updateAvailable: true,
          currentVersion: local.gateway,
          latestVersion: remote.gateway,
          updateChangelog: remote.changelog || '',
          updateCheckedAt: new Date(),
          ...(isManualTrigger ? {
            lastRemoteCommandResult: `Ditemukan v${remote.gateway}! Mengunduh update otomatis...`,
            lastRemoteCommandAt: new Date(),
          } : {}),
        });
      } catch (_) {}

      // Jalankan self-update otomatis di latar belakang (tanpa perlu Ctrl+C)
      await performSelfUpdate(remote);
    } else {
      console.log(`[UPDATE CHECK] ✅ Gateway sudah versi terbaru (v${local.gateway})`);
      if (isManualTrigger) {
        await firebaseAdapter.updateGatewaySession({
          updateAvailable: false,
          currentVersion: local.gateway,
          latestVersion: local.gateway,
          updateCheckedAt: new Date(),
          lastRemoteCommandResult: `Gateway sudah versi terbaru (v${local.gateway})`,
          lastRemoteCommandAt: new Date(),
        }).catch(() => {});
      }
    }
  } catch (e) {
    // Silent fail - jangan ganggu operasi gateway kalau check gagal
    console.log(`[UPDATE CHECK] ⚠️ Gagal cek update: ${e.message}`);
    if (isManualTrigger) {
      await firebaseAdapter.updateGatewaySession({
        lastRemoteCommandResult: `Gagal cek update: ${e.message}`,
        lastRemoteCommandAt: new Date(),
      }).catch(() => {});
    }
  }
}

let isShuttingDown = false;
async function gracefulShutdown(signal) {
  if (isShuttingDown) return;
  isShuttingDown = true;
  console.log(`\n[SHUTDOWN] 🛑 Menerima sinyal ${signal}. Menutup sesi WhatsApp & buffer dengan rapi...`);
  const forceExitTimer = setTimeout(() => process.exit(0), 2500);
  forceExitTimer.unref?.();

  try {
    await Promise.race([
      flushAllBuffers().catch(() => {}),
      new Promise(r => setTimeout(r, 1200)),
    ]);
  } catch (_) {}

  try {
    cleanupSocket();
  } catch (_) {}

  try {
    await Promise.race([
      firebaseAdapter.updateGatewayStatus({
        status: 'DISCONNECTED',
        lastDisconnectReason: `GRACEFUL_SHUTDOWN_${signal}`,
      }).catch(() => {}),
      new Promise(r => setTimeout(r, 800)),
    ]);
  } catch (_) {}

  console.log('[SHUTDOWN] ✅ Sesi WhatsApp ditutup bersih. Sampai jumpa!');
  clearTimeout(forceExitTimer);
  process.exit(0);
}

process.on('SIGINT', () => gracefulShutdown('SIGINT'));
process.on('SIGTERM', () => gracefulShutdown('SIGTERM'));
