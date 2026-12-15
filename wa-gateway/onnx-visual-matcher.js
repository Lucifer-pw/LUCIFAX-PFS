const fs = require('fs');
const path = require('path');
const https = require('https');

let ort = null;
let Jimp = null;
try {
  ort = require('onnxruntime-web');
  ({ Jimp } = require('jimp'));
} catch (_) {
  console.warn('[ONNX] ⚠️ Paket onnxruntime-web / jimp belum terpasang. Jalankan "npm install" di folder wa-gateway untuk mengaktifkan ONNX visual.');
}

const MODEL_DIR = path.join(__dirname, 'models');
const MODEL_PATH = path.join(MODEL_DIR, 'mobilenetv2-12.onnx');
const MODEL_URL = 'https://github.com/onnx/models/raw/main/validated/vision/classification/mobilenet/model/mobilenetv2-12.onnx';

let sessionPromise = null;

function downloadFile(url, dest) {
  return new Promise((resolve, reject) => {
    const file = fs.createWriteStream(dest);
    const request = (currentUrl, redirects = 0) => {
      if (redirects > 5) return reject(new Error('Too many redirects'));
      https.get(currentUrl, (res) => {
        if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
          return request(res.headers.location, redirects + 1);
        }
        if (res.statusCode !== 200) {
          return reject(new Error(`HTTP ${res.statusCode} downloading ONNX model`));
        }
        res.pipe(file);
        file.on('finish', () => file.close(() => resolve(dest)));
      }).on('error', (err) => {
        try { fs.unlinkSync(dest); } catch (_) {}
        reject(err);
      });
    };
    request(url);
  });
}

async function ensureModel() {
  if (fs.existsSync(MODEL_PATH) && fs.statSync(MODEL_PATH).size > 1000000) {
    return MODEL_PATH;
  }
  if (!fs.existsSync(MODEL_DIR)) {
    fs.mkdirSync(MODEL_DIR, { recursive: true });
  }
  console.log('[ONNX] ⬇️ Mengunduh model MobileNetV2 (~14 MB) untuk pertama kali...');
  await downloadFile(MODEL_URL, MODEL_PATH);
  console.log('[ONNX] ✅ Model MobileNetV2 siap digunakan secara offline.');
  return MODEL_PATH;
}

async function getSession() {
  if (!sessionPromise) {
    sessionPromise = (async () => {
      const modelPath = await ensureModel();
      const session = await ort.InferenceSession.create(modelPath, {
        executionProviders: ['wasm'],
      });
      return session;
    })().catch((err) => {
      sessionPromise = null;
      throw err;
    });
  }
  return sessionPromise;
}

function l2Normalize(arr) {
  let sumSq = 0;
  for (let i = 0; i < arr.length; i++) {
    sumSq += arr[i] * arr[i];
  }
  const norm = Math.sqrt(sumSq) || 1;
  const out = new Array(arr.length);
  for (let i = 0; i < arr.length; i++) {
    out[i] = Number((arr[i] / norm).toFixed(6));
  }
  return out;
}

function cosineSimilarity(vecA, vecB) {
  if (!Array.isArray(vecA) || !Array.isArray(vecB) || vecA.length === 0 || vecA.length !== vecB.length) {
    return 0;
  }
  let dot = 0;
  let normA = 0;
  let normB = 0;
  for (let i = 0; i < vecA.length; i++) {
    dot += vecA[i] * vecB[i];
    normA += vecA[i] * vecA[i];
    normB += vecB[i] * vecB[i];
  }
  const denom = Math.sqrt(normA) * Math.sqrt(normB);
  if (!denom) return 0;
  return Math.max(0, Math.min(1, dot / denom));
}

async function computeDHash(image) {
  const small = image.clone().resize({ w: 9, h: 8 }).greyscale();
  let bits = '';
  for (let y = 0; y < 8; y++) {
    for (let x = 0; x < 8; x++) {
      const idxL = (y * 9 + x) * 4;
      const idxR = (y * 9 + x + 1) * 4;
      bits += small.bitmap.data[idxL] > small.bitmap.data[idxR] ? '1' : '0';
    }
  }
  let hex = '';
  for (let i = 0; i < 64; i += 4) {
    hex += parseInt(bits.slice(i, i + 4), 2).toString(16);
  }
  return hex;
}

/**
 * Extract L2-normalized visual embedding + 64-bit dHash from image buffer or URL
 * @param {Buffer} imageBuffer
 * @returns {Promise<{ embedding: number[], dHash: string }>}
 */
async function extractVisualFeatures(imageBuffer) {
  if (!ort || !Jimp) {
    return null;
  }
  const image = await Jimp.read(imageBuffer);
  const dHash = await computeDHash(image);

  const resized = image.clone().resize({ w: 224, h: 224 });
  const data = resized.bitmap.data; // RGBA
  const floatData = new Float32Array(3 * 224 * 224);
  const mean = [0.485, 0.456, 0.406];
  const std = [0.229, 0.224, 0.225];
  const planeSize = 224 * 224;

  for (let i = 0; i < planeSize; i++) {
    const base = i * 4;
    floatData[i] = (data[base] / 255 - mean[0]) / std[0];
    floatData[planeSize + i] = (data[base + 1] / 255 - mean[1]) / std[1];
    floatData[2 * planeSize + i] = (data[base + 2] / 255 - mean[2]) / std[2];
  }

  const session = await getSession();
  const inputName = session.inputNames[0];
  const tensor = new ort.Tensor('float32', floatData, [1, 3, 224, 224]);
  const outputs = await session.run({ [inputName]: tensor });
  const outputName = session.outputNames[0];
  const rawVec = Array.from(outputs[outputName].data);
  const embedding = l2Normalize(rawVec);

  return { embedding, dHash };
}

/**
 * Update a customer's prototype list with a new embedding using running average
 */
function mergePrototype(existingPrototypes = [], newEmbedding, meta = {}) {
  const prototypes = existingPrototypes.map(p => ({
    count: Number(p.count || 1),
    bankHint: p.bankHint || '',
    keywords: Array.isArray(p.keywords) ? [...p.keywords] : [],
    centroid: Array.isArray(p.centroid) ? [...p.centroid] : [],
  }));

  let bestIdx = -1;
  let bestSim = -1;
  for (let i = 0; i < prototypes.length; i++) {
    const sim = cosineSimilarity(prototypes[i].centroid, newEmbedding);
    if (sim > bestSim) {
      bestSim = sim;
      bestIdx = i;
    }
  }

  const cleanBank = (meta.bankHint || '').toUpperCase().trim();
  const newKeywords = Array.isArray(meta.keywords) ? meta.keywords.filter(Boolean).slice(0, 12) : [];

  if (bestIdx >= 0 && (bestSim >= 0.85 || prototypes.length >= 5)) {
    const target = prototypes[bestIdx];
    const n = target.count;
    const updated = new Array(newEmbedding.length);
    for (let i = 0; i < newEmbedding.length; i++) {
      updated[i] = (target.centroid[i] * n + newEmbedding[i]) / (n + 1);
    }
    target.centroid = l2Normalize(updated);
    target.count = n + 1;
    if (cleanBank && !target.bankHint) target.bankHint = cleanBank;
    const kwSet = new Set([...target.keywords, ...newKeywords]);
    target.keywords = Array.from(kwSet).slice(0, 15);
  } else {
    prototypes.push({
      count: 1,
      bankHint: cleanBank,
      keywords: newKeywords,
      centroid: newEmbedding,
    });
  }

  return prototypes;
}

/**
 * Score how well an incoming image embedding matches a customer's stored prototypes
 */
function scoreCustomerVisual(prototypes = [], incomingEmbedding, incomingBank = '') {
  if (!Array.isArray(prototypes) || prototypes.length === 0 || !Array.isArray(incomingEmbedding)) {
    return { bestSim: 0, bankMatch: false };
  }
  let bestSim = 0;
  let bankMatch = false;
  const cleanIncomingBank = (incomingBank || '').toUpperCase().trim();

  for (const proto of prototypes) {
    const sim = cosineSimilarity(proto.centroid, incomingEmbedding);
    if (sim > bestSim) bestSim = sim;
    if (cleanIncomingBank && proto.bankHint && proto.bankHint === cleanIncomingBank) {
      bankMatch = true;
    }
  }
  return { bestSim, bankMatch };
}

module.exports = {
  extractVisualFeatures,
  mergePrototype,
  scoreCustomerVisual,
  cosineSimilarity,
};
