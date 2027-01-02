const fs = require('fs');
const path = require('path');
const { isBankBlacklisted } = require('./bank-slip-parser');
const onnxMatcher = require('./onnx-visual-matcher');
const FA_VERSION = '3.3.397'; // v3.3.397 - ONNX Deep Learning Visual Transfer Profiles & Multi-Signal Receivable Scoring

class FirebaseAdapter {
  constructor() {
    this.mode = 'uninitialized';
    this.db = null;
    this.notificationDispatcher = null;
    this.customerProfiles = new Map();
    this.init();
  }

  setNotificationDispatcher(dispatcher) {
    this.notificationDispatcher = dispatcher;
  }

  init() {
    const serviceAccountPath = process.env.GOOGLE_APPLICATION_CREDENTIALS 
      || path.join(__dirname, 'serviceAccountKey.json');

    if (fs.existsSync(serviceAccountPath)) {
      try {
        const admin = require('firebase-admin');
        const serviceAccount = require(serviceAccountPath);
        if (!admin.apps.length) {
          admin.initializeApp({
            credential: admin.credential.cert(serviceAccount),
            projectId: serviceAccount.project_id || 'aplikasi-transaksi-fiva-frozen',
            storageBucket: 'aplikasi-transaksi-fiva-frozen.firebasestorage.app'
          });
        }
        this.db = admin.firestore();
        this.admin = admin;
        this.mode = 'admin';
        console.log('[FIREBASE] Berhasil terhubung via Firebase Admin SDK (serviceAccountKey.json)');
        return;
      } catch (err) {
        console.warn('[FIREBASE] Gagal inisialisasi serviceAccountKey.json, beralih ke Client SDK:', err.message);
      }
    }

    // Fallback: Client SDK
    try {
      const { initializeApp } = require('firebase/app');
      const { 
        getFirestore, 
        doc, 
        getDoc,
        getDocs,
        setDoc, 
        collection, 
        query,
        where,
        limit,
        addDoc, 
        onSnapshot, 
        serverTimestamp,
        updateDoc 
      } = require('firebase/firestore');
      const { getAuth, signInWithEmailAndPassword, signInAnonymously } = require('firebase/auth');

      const firebaseConfig = {
        apiKey: process.env.FIREBASE_API_KEY || "AIzaSyDLz_JIz7I7inIziST57QSkOoBjp42Tv40",
        authDomain: process.env.FIREBASE_AUTH_DOMAIN || "aplikasi-transaksi-fiva-frozen.firebaseapp.com",
        projectId: process.env.FIREBASE_PROJECT_ID || "aplikasi-transaksi-fiva-frozen",
        storageBucket: process.env.FIREBASE_STORAGE_BUCKET || "aplikasi-transaksi-fiva-frozen.firebasestorage.app",
        messagingSenderId: process.env.FIREBASE_MESSAGING_SENDER_ID || "388227024926",
        appId: process.env.FIREBASE_APP_ID || "1:388227024926:web:d9595a3ec0882e1814860f"
      };

      const app = initializeApp(firebaseConfig);
      this.clientDb = getFirestore(app);
      this.clientAuth = getAuth(app);
      this.clientSdk = { 
        doc, 
        getDoc, 
        getDocs, 
        setDoc, 
        collection, 
        query, 
        where, 
        limit, 
        addDoc, 
        onSnapshot, 
        serverTimestamp, 
        updateDoc 
      };
      this.mode = 'client';

      const email = process.env.FIREBASE_USER_EMAIL || 'admin@fivasolo.com';
      const password = process.env.FIREBASE_USER_PASSWORD || 'cabangjateng';

      this.authReadyPromise = signInWithEmailAndPassword(this.clientAuth, email, password)
        .then(userCred => {
          console.log('[FIREBASE] Client SDK berhasil login terautentikasi sebagai:', userCred.user.email);
          return userCred;
        })
        .catch(err => {
          console.warn('[FIREBASE] Gagal login email:', err.message);
          return null;
        });
    } catch (err) {
      console.error('[FIREBASE ERROR] Gagal menginisialisasi Firebase:', err.message);
    }
  }

  async ensureAuthenticated() {
    if (this.mode === 'client') {
      if (this.authReadyPromise) {
        try {
          await this.authReadyPromise;
        } catch (_) {}
      }
      if (!this.clientAuth?.currentUser) {
        try {
          const { signInWithEmailAndPassword } = require('firebase/auth');
          const email = process.env.FIREBASE_USER_EMAIL || 'admin@fivasolo.com';
          const password = process.env.FIREBASE_USER_PASSWORD || 'cabangjateng';
          await signInWithEmailAndPassword(this.clientAuth, email, password);
        } catch (e) {
          console.warn('[FIREBASE RE-AUTH WARN]:', e.message);
        }
      }
    }
  }

  async updateGatewayStatus(data) {
    const payload = {
      ...data,
      updatedAt: new Date(),
      lastHeartbeat: new Date()
    };

    if (this.mode === 'admin') {
      try {
        await this.db.collection('wa_bot_session').doc('gateway').set(payload, { merge: true });
        // Dual-write to wa_gateway_session for backward compatibility
        await this.db.collection('wa_gateway_session').doc('gateway').set(payload, { merge: true });
        if (payload.instanceId) {
          await this.db.collection('wa_gateway_nodes').doc(payload.instanceId).set({
            ...payload,
            updatedAt: new Date(),
            lastHeartbeat: new Date()
          }, { merge: true });
        }
      } catch (e) {
        console.error('[FIREBASE] Error updating status (Admin):', e.message);
      }
    } else if (this.mode === 'client') {
      try {
        const { doc, setDoc, serverTimestamp } = this.clientSdk;
        const cPayload = { ...payload, updatedAt: serverTimestamp(), lastHeartbeat: serverTimestamp() };
        await setDoc(doc(this.clientDb, 'wa_bot_session', 'gateway'), cPayload, { merge: true });
        await setDoc(doc(this.clientDb, 'wa_gateway_session', 'gateway'), cPayload, { merge: true });
        if (payload.instanceId) {
          await setDoc(doc(this.clientDb, 'wa_gateway_nodes', payload.instanceId), cPayload, { merge: true });
        }
      } catch (e) {
        console.error('[FIREBASE] Error updating status (Client):', e.message);
      }
    }
  }

  async claimMaster(instanceId, deviceName, devicePlatform) {
    const payload = {
      activeInstanceId: instanceId,
      activeDeviceName: deviceName,
      activeDevicePlatform: devicePlatform,
      claimedAt: new Date(),
      lastHeartbeat: new Date()
    };
    if (this.mode === 'admin') {
      try {
        const serverTs = this.admin.firestore.FieldValue.serverTimestamp();
        await this.db.collection('wa_bot_session').doc('gateway_master').set({
          ...payload,
          claimedAt: serverTs,
          lastHeartbeat: serverTs
        }, { merge: true });
        await this.db.collection('wa_gateway_nodes').doc(instanceId).set({
          status: 'CONNECTED',
          updatedAt: serverTs,
          lastHeartbeat: serverTs
        }, { merge: true });
      } catch (e) {
        console.error('[FIREBASE] Error claiming master (Admin):', e.message);
      }
    } else if (this.mode === 'client') {
      try {
        const { doc, setDoc, serverTimestamp } = this.clientSdk;
        await setDoc(doc(this.clientDb, 'wa_bot_session', 'gateway_master'), {
          ...payload,
          claimedAt: serverTimestamp(),
          lastHeartbeat: serverTimestamp()
        }, { merge: true });
        await setDoc(doc(this.clientDb, 'wa_gateway_nodes', instanceId), {
          status: 'CONNECTED',
          updatedAt: serverTimestamp(),
          lastHeartbeat: serverTimestamp()
        }, { merge: true });
      } catch (e) {
        console.error('[FIREBASE] Error claiming master (Client):', e.message);
      }
    }
  }

  async sendHeartbeat(instanceId, deviceName, devicePlatform, deviceDetails = null, status = 'ONLINE') {
    const payload = {
      deviceName,
      devicePlatform,
      instanceId,
      status,
      lastHeartbeat: new Date()
    };
    if (deviceDetails) {
      payload.deviceDetails = deviceDetails;
    }
    if (this.mode === 'admin') {
      try {
        const serverTs = this.admin.firestore.FieldValue.serverTimestamp();
        const adminPayload = { ...payload, lastHeartbeat: serverTs };
        let preemptedBy = null;
        if (status === 'CONNECTED') {
          const masterSnap = await this.db.collection('wa_bot_session').doc('gateway_master').get();
          const masterData = masterSnap.exists ? masterSnap.data() : null;
          const activeId = masterData && (masterData.activeInstanceId || masterData.instanceId);
          if (activeId && activeId !== instanceId) {
            preemptedBy = {
              activeInstanceId: activeId,
              activeDeviceName: masterData.activeDeviceName || masterData.deviceName || 'Perangkat Lain',
              claimedAt: masterData.claimedAt || masterData.lastConnectedAt || masterData.updatedAt,
              lastHeartbeat: masterData.lastHeartbeat || masterData.updatedAt
            };
          } else {
            await this.db.collection('wa_bot_session').doc('gateway').set(adminPayload, { merge: true });
            await this.db.collection('wa_bot_session').doc('gateway_master').set(adminPayload, { merge: true });
            await this.db.collection('wa_gateway_session').doc('gateway').set(adminPayload, { merge: true });
          }
        }
        // Always record node in cluster list
        await this.db.collection('wa_gateway_nodes').doc(instanceId).set({
          ...adminPayload,
          updatedAt: serverTs
        }, { merge: true });
        return preemptedBy ? { preemptedBy } : null;
      } catch (_) {}
    } else if (this.mode === 'client') {
      try {
        const { doc, getDoc, setDoc, serverTimestamp } = this.clientSdk;
        const cPayload = { ...payload, lastHeartbeat: serverTimestamp(), updatedAt: serverTimestamp() };
        let preemptedBy = null;
        if (status === 'CONNECTED') {
          const masterSnap = await getDoc(doc(this.clientDb, 'wa_bot_session', 'gateway_master'));
          const masterData = masterSnap.exists() ? masterSnap.data() : null;
          const activeId = masterData && (masterData.activeInstanceId || masterData.instanceId);
          if (activeId && activeId !== instanceId) {
            preemptedBy = {
              activeInstanceId: activeId,
              activeDeviceName: masterData.activeDeviceName || masterData.deviceName || 'Perangkat Lain',
              claimedAt: masterData.claimedAt || masterData.lastConnectedAt || masterData.updatedAt,
              lastHeartbeat: masterData.lastHeartbeat || masterData.updatedAt
            };
          } else {
            await setDoc(doc(this.clientDb, 'wa_bot_session', 'gateway'), cPayload, { merge: true });
            await setDoc(doc(this.clientDb, 'wa_bot_session', 'gateway_master'), cPayload, { merge: true });
          }
        }
        await setDoc(doc(this.clientDb, 'wa_gateway_nodes', instanceId), cPayload, { merge: true });
        return preemptedBy ? { preemptedBy } : null;
      } catch (_) {}
    }
    return null;
  }

  listenToMaster(currentInstanceId, onPreempted) {
    const checkDoc = (data) => {
      if (!data) return;
      const targetId = data.activeInstanceId || data.instanceId;
      if (targetId) {
        onPreempted({
          activeInstanceId: targetId,
          activeDeviceName: data.activeDeviceName || data.deviceName || 'Perangkat Lain',
          claimedAt: data.claimedAt || data.lastConnectedAt || data.updatedAt,
          lastHeartbeat: data.lastHeartbeat || data.updatedAt
        });
      }
    };

    const attach = () => {
      if (this.mode === 'admin') {
        try {
          this.db.collection('wa_bot_session').doc('gateway_master').onSnapshot(
            doc => {
              if (doc && doc.exists) checkDoc(doc.data());
            },
            err => {
              console.warn('[FIREBASE MASTER LISTENER WARN]', err.message, '- menyambung ulang dalam 5 detik...');
              setTimeout(attach, 5000);
            }
          );
        } catch (e) {
          console.warn('[FIREBASE MASTER LISTENER ERR]', e.message);
          setTimeout(attach, 5000);
        }
      } else if (this.mode === 'client') {
        try {
          const { doc, onSnapshot } = this.clientSdk;
          onSnapshot(
            doc(this.clientDb, 'wa_bot_session', 'gateway_master'),
            snap => {
              if (snap && snap.exists()) checkDoc(snap.data());
            },
            err => {
              console.warn('[FIREBASE MASTER LISTENER WARN]', err.message, '- menyambung ulang dalam 5 detik...');
              setTimeout(attach, 5000);
            }
          );
        } catch (e) {
          console.warn('[FIREBASE MASTER LISTENER ERR]', e.message);
          setTimeout(attach, 5000);
        }
      }
    };

    attach();
  }

  listenToOcrRequests(processor) {
    const processingIds = new Set();
    let fallbackPollTimer = null;

    const getAgeMs = (createdAt) => {
      try {
        if (!createdAt) return 0;
        const ms = typeof createdAt.toMillis === 'function'
          ? createdAt.toMillis()
          : (createdAt instanceof Date ? createdAt.getTime() : Date.parse(createdAt));
        return Number.isFinite(ms) ? (Date.now() - ms) : 0;
      } catch (_) {
        return 0;
      }
    };

    const stopFallbackPoll = () => {
      if (fallbackPollTimer) {
        clearInterval(fallbackPollTimer);
        fallbackPollTimer = null;
      }
    };

    const startFallbackPoll = (pollFn) => {
      if (fallbackPollTimer) return;
      fallbackPollTimer = setInterval(async () => {
        try {
          await pollFn();
        } catch (_) {}
      }, 6000);
    };

    if (this.mode === 'admin') {
      let unsub = null;

      const handleDoc = async (doc) => {
        if (!doc || processingIds.has(doc.id)) return;
        const data = doc.data() || {};
        if (data.status !== 'pending') return;

        // Lewati dokumen pending basi (> 3 menit) agar tidak menyumbat antrean baru
        if (getAgeMs(data.createdAt) > 180000) {
          try {
            await doc.ref.update({ status: 'expired', error: 'Permintaan OCR kadaluarsa (> 3 menit)' });
          } catch (_) {}
          return;
        }

        processingIds.add(doc.id);
        try {
          await doc.ref.update({ status: 'processing', pickedAt: new Date() });
          const result = await processor(data, doc.id);
          await doc.ref.update({ status: 'completed', result, completedAt: new Date() });
        } catch (err) {
          console.warn('[OCR QUEUE ERROR]', err?.message || err);
          try {
            await doc.ref.update({ status: 'error', error: err?.message || String(err) });
          } catch (_) {}
        } finally {
          setTimeout(() => processingIds.delete(doc.id), 15000);
        }
      };

      const pollOnce = async () => {
        const snap = await this.db.collection('ocr_requests')
          .where('status', '==', 'pending')
          .limit(10)
          .get();
        if (!snap || snap.empty) return;
        for (const doc of snap.docs) {
          handleDoc(doc);
        }
      };

      const attach = () => {
        if (unsub) {
          try { unsub(); } catch (_) {}
          unsub = null;
        }
        try {
          unsub = this.db.collection('ocr_requests')
            .where('status', '==', 'pending')
            .limit(10)
            .onSnapshot(
              snap => {
                stopFallbackPoll();
                if (!snap || snap.empty) return;
                snap.docChanges().forEach(change => {
                  if (change.type === 'added') {
                    handleDoc(change.doc);
                  }
                });
              },
              err => {
                console.warn('[FIREBASE OCR LISTENER WARN]', err?.message || err, '- menyambung ulang dalam 5 detik...');
                startFallbackPoll(pollOnce);
                setTimeout(attach, 5000);
              }
            );
        } catch (err) {
          console.warn('[FIREBASE OCR LISTENER ERR]', err?.message || err, '- menyambung ulang dalam 5 detik...');
          startFallbackPoll(pollOnce);
          setTimeout(attach, 5000);
        }
      };

      attach();
    } else if (this.mode === 'client') {
      const { collection, query, where, limit, onSnapshot, getDocs, updateDoc, doc } = this.clientSdk;
      let unsub = null;

      const handleDoc = async (d) => {
        if (!d || processingIds.has(d.id)) return;
        const data = d.data() || {};
        if (data.status !== 'pending') return;

        if (getAgeMs(data.createdAt) > 180000) {
          try {
            await updateDoc(doc(this.clientDb, 'ocr_requests', d.id), {
              status: 'expired',
              error: 'Permintaan OCR kadaluarsa (> 3 menit)'
            });
          } catch (_) {}
          return;
        }

        processingIds.add(d.id);
        try {
          await updateDoc(doc(this.clientDb, 'ocr_requests', d.id), { status: 'processing', pickedAt: new Date() });
          const result = await processor(data, d.id);
          await updateDoc(doc(this.clientDb, 'ocr_requests', d.id), { status: 'completed', result, completedAt: new Date() });
        } catch (err) {
          console.warn('[OCR QUEUE ERROR]', err?.message || err);
          try {
            await updateDoc(doc(this.clientDb, 'ocr_requests', d.id), { status: 'error', error: err?.message || String(err) });
          } catch (_) {}
        } finally {
          setTimeout(() => processingIds.delete(d.id), 15000);
        }
      };

      const pollOnce = async () => {
        const q = query(collection(this.clientDb, 'ocr_requests'), where('status', '==', 'pending'), limit(10));
        const snap = await getDocs(q);
        if (!snap || snap.empty) return;
        snap.forEach(d => handleDoc(d));
      };

      const attach = () => {
        if (unsub) {
          try { unsub(); } catch (_) {}
          unsub = null;
        }
        try {
          const q = query(collection(this.clientDb, 'ocr_requests'), where('status', '==', 'pending'), limit(10));
          unsub = onSnapshot(
            q,
            snap => {
              stopFallbackPoll();
              if (!snap || snap.empty) return;
              snap.docChanges().forEach(change => {
                if (change.type === 'added') {
                  handleDoc(change.doc);
                }
              });
            },
            err => {
              console.warn('[FIREBASE OCR LISTENER WARN]', err?.message || err, '- menyambung ulang dalam 5 detik...');
              startFallbackPoll(pollOnce);
              setTimeout(attach, 5000);
            }
          );
        } catch (err) {
          console.warn('[FIREBASE OCR LISTENER ERR]', err?.message || err, '- menyambung ulang dalam 5 detik...');
          startFallbackPoll(pollOnce);
          setTimeout(attach, 5000);
        }
      };

      attach();
    }
  }

  async saveIncomingChat(chatData) {
    await this.ensureAuthenticated();
    const payload = {
      ...chatData,
      receivedAt: chatData.receivedAt || new Date(),
      status: chatData.status || 'pending',
      processedAt: chatData.processedAt !== undefined ? chatData.processedAt : null
    };

    if (this.mode === 'admin') {
      try {
        const res = await this.db.collection('incoming_po_chats').add(payload);
        // Dual-write to incoming_wa_orders for backward compatibility
        await this.db.collection('incoming_wa_orders').doc(res.id).set(payload);
        return res.id;
      } catch (e) {
        console.error('[FIREBASE] Error saving incoming chat (Admin):', e.message);
      }
    } else if (this.mode === 'client') {
      try {
        const { collection, addDoc, doc, setDoc, serverTimestamp } = this.clientSdk;
        const cPayload = { ...payload, receivedAt: chatData.receivedAt || serverTimestamp() };
        const res = await addDoc(collection(this.clientDb, 'incoming_po_chats'), cPayload);
        await setDoc(doc(this.clientDb, 'incoming_wa_orders', res.id), cPayload);
        return res.id;
      } catch (e) {
        console.error('[FIREBASE] Error saving incoming chat (Client):', e.message);
      }
    }
  }

  async uploadReceiptImage(buffer, filename = `receipt_${Date.now()}.jpg`) {
    if (!buffer) return null;
    const destPath = `payment_receipts/${filename}`;
    const token = `receipt_${Date.now()}_${Math.random().toString(36).substring(2, 9)}`;

    if (this.mode === 'admin' && this.admin) {
      try {
        const bucket = this.admin.storage().bucket();
        const file = bucket.file(destPath);
        await file.save(buffer, {
          metadata: {
            contentType: 'image/jpeg',
            cacheControl: 'public, max-age=31536000',
            metadata: {
              firebaseStorageDownloadTokens: token
            }
          }
        });
        const downloadUrl = `https://firebasestorage.googleapis.com/v0/b/${bucket.name}/o/${encodeURIComponent(destPath)}?alt=media&token=${token}`;
        console.log(`[FIREBASE STORAGE] 📸 Struk transfer berhasil diunggah: ${downloadUrl}`);
        return downloadUrl;
      } catch (err) {
        console.warn('[FIREBASE STORAGE ERROR] Gagal upload struk ke Firebase Storage:', err.message);
      }
    }
    return null;
  }

  async loadRecentMessageIds() {
    const ids = new Set();
    try {
      if (this.mode === 'admin' && this.db) {
        const snap = await this.db.collection('incoming_po_chats')
          .orderBy('receivedAt', 'desc')
          .limit(100)
          .get();
        snap.forEach(doc => {
          const d = doc.data();
          if (d.messageId) ids.add(d.messageId);
          if (Array.isArray(d.messageIds)) {
            d.messageIds.forEach(id => ids.add(id));
          }
        });
      }
    } catch (_) {}
    return ids;
  }

  async findChatByMessageId(messageId) {
    if (!messageId) return null;
    try {
      if (this.mode === 'admin' && this.db) {
        let snap = await this.db.collection('incoming_po_chats')
          .where('messageId', '==', messageId)
          .limit(1)
          .get();
        if (!snap.empty) return { id: snap.docs[0].id, ...snap.docs[0].data() };

        snap = await this.db.collection('incoming_po_chats')
          .where('messageIds', 'array-contains', messageId)
          .limit(1)
          .get();
        if (!snap.empty) return { id: snap.docs[0].id, ...snap.docs[0].data() };
      } else if (this.mode === 'client' && this.clientDb) {
        const { collection, query, where, limit, getDocs } = this.clientSdk;
        const q = query(collection(this.clientDb, 'incoming_po_chats'), where('messageId', '==', messageId), limit(1));
        const snap = await getDocs(q);
        if (!snap.empty) return { id: snap.docs[0].id, ...snap.docs[0].data() };
      }
    } catch (e) {
      console.warn('[FIREBASE] findChatByMessageId notice:', e.message);
    }
    return null;
  }

  async updateChatDocument(chatId, updateData) {
    if (!chatId || !updateData) return false;
    try {
      if (this.mode === 'admin' && this.db) {
        await this.db.collection('incoming_po_chats').doc(chatId).update(updateData);
        return true;
      } else if (this.mode === 'client' && this.clientDb) {
        const { doc, updateDoc } = this.clientSdk;
        await updateDoc(doc(this.clientDb, 'incoming_po_chats', chatId), updateData);
        return true;
      }
    } catch (e) {
      console.warn('[FIREBASE] updateChatDocument notice:', e.message);
    }
    return false;
  }

  async findRecentPendingTransferSlip(senderPhone, senderJid, amount = 0) {
    try {
      if (this.mode === 'admin' && this.db) {
        const snap = await this.db.collection('incoming_po_chats')
          .where('messageType', '==', 'TRANSFER_SLIP')
          .where('status', '==', 'pending')
          .limit(10)
          .get();
        if (!snap.empty) {
          const match = snap.docs.find(d => {
            const data = d.data();
            const phoneMatch = senderPhone && (data.senderPhone === senderPhone);
            const jidMatch = senderJid && (data.senderJid === senderJid);
            const amountMatch = (!amount || amount <= 0) || (data.transferInfo && Math.abs(Number(data.transferInfo.amount || 0) - amount) <= 100);
            return (phoneMatch || jidMatch) && amountMatch;
          });
          if (match) return { id: match.id, ...match.data() };
        }
      } else if (this.mode === 'client' && this.clientDb) {
        const { collection, query, where, limit, getDocs } = this.clientSdk;
        const q = query(collection(this.clientDb, 'incoming_po_chats'), where('messageType', '==', 'TRANSFER_SLIP'), where('status', '==', 'pending'), limit(10));
        const snap = await getDocs(q);
        if (!snap.empty) {
          const match = snap.docs.find(d => {
            const data = d.data();
            const phoneMatch = senderPhone && (data.senderPhone === senderPhone);
            const jidMatch = senderJid && (data.senderJid === senderJid);
            const amountMatch = (!amount || amount <= 0) || (data.transferInfo && Math.abs(Number(data.transferInfo.amount || 0) - amount) <= 100);
            return (phoneMatch || jidMatch) && amountMatch;
          });
          if (match) return { id: match.id, ...match.data() };
        }
      }
    } catch (e) {
      console.warn('[FIREBASE] findRecentPendingTransferSlip notice:', e.message);
    }
    return null;
  }

  async findAwaitingClarificationChat(senderPhone, senderJid, maxAgeMs = 30 * 60 * 1000) {
    try {
      const now = Date.now();
      const normalizeDigits = (val) => String(val || '').replace(/\D/g, '');
      const qPhone = normalizeDigits(senderPhone);
      const pickBest = (docs) => {
        const matches = docs
          .map(d => ({ id: d.id, ...(typeof d.data === 'function' ? d.data() : d) }))
          .filter(data => {
            const dPhone = normalizeDigits(data.senderPhone);
            const phoneMatch = qPhone && dPhone && (dPhone === qPhone || dPhone.endsWith(qPhone.slice(-9)) || qPhone.endsWith(dPhone.slice(-9)));
            const jidMatch = senderJid && data.senderJid === senderJid;
            if (!phoneMatch && !jidMatch) return false;
            const rawAt = data.clarificationData?.askedAt || data.receivedAt;
            let atMs = 0;
            if (rawAt && typeof rawAt.toDate === 'function') atMs = rawAt.toDate().getTime();
            else if (rawAt) atMs = new Date(rawAt).getTime();
            return !atMs || (now - atMs <= maxAgeMs);
          })
          .sort((a, b) => {
            const getMs = (x) => (x.receivedAt && typeof x.receivedAt.toDate === 'function') ? x.receivedAt.toDate().getTime() : new Date(x.receivedAt || 0).getTime();
            return getMs(b) - getMs(a);
          });
        return matches[0] || null;
      };

      if (this.mode === 'admin' && this.db) {
        const snap = await this.db.collection('incoming_po_chats')
          .where('status', '==', 'awaiting_clarification')
          .limit(15)
          .get();
        if (!snap.empty) return pickBest(snap.docs);
      } else if (this.mode === 'client' && this.clientDb) {
        const { collection, query, where, limit, getDocs } = this.clientSdk;
        const q = query(collection(this.clientDb, 'incoming_po_chats'), where('status', '==', 'awaiting_clarification'), limit(15));
        const snap = await getDocs(q);
        if (!snap.empty) return pickBest(snap.docs);
      }
    } catch (e) {
      console.warn('[FIREBASE] findAwaitingClarificationChat notice:', e.message);
    }
    return null;
  }

  async saveAiKnowledgeRule(rule) {
    if (!rule || !rule.keyword || !rule.mappedValue) return false;
    if (isBankBlacklisted(String(rule.keyword))) {
      console.log(`[ESL LEARN REJECTED] ❌ Keyword terblokir blacklist perbankan: "${rule.keyword}"`);
      return false;
    }
    try {
      const payload = {
        type: rule.type || 'customer_alias',
        keyword: String(rule.keyword).trim().toUpperCase(),
        mappedValue: String(rule.mappedValue).trim().toUpperCase(),
        bankName: rule.bankName ? String(rule.bankName).trim().toUpperCase() : null,
        accountNumber: rule.accountNumber ? String(rule.accountNumber).trim() : null,
        status: rule.status || 'approved',
        source: rule.source || 'WA_GATEWAY_ESL',
        createdAt: new Date()
      };
      if (this.mode === 'admin' && this.db) {
        const existing = await this.db.collection('ai_knowledge_rules')
          .where('keyword', '==', payload.keyword)
          .where('mappedValue', '==', payload.mappedValue)
          .limit(1)
          .get();
        if (existing.empty) {
          await this.db.collection('ai_knowledge_rules').add(payload);
          console.log(`[ESL LEARN] 🧠 Aturan baru dipelajari: "${payload.keyword}" -> "${payload.mappedValue}"`);
        }
        return true;
      } else if (this.mode === 'client' && this.clientDb) {
        const { collection, query, where, limit, getDocs, addDoc } = this.clientSdk;
        const q = query(
          collection(this.clientDb, 'ai_knowledge_rules'),
          where('keyword', '==', payload.keyword),
          where('mappedValue', '==', payload.mappedValue),
          limit(1)
        );
        const existing = await getDocs(q);
        if (existing.empty) {
          await addDoc(collection(this.clientDb, 'ai_knowledge_rules'), payload);
          console.log(`[ESL LEARN] 🧠 Aturan baru dipelajari: "${payload.keyword}" -> "${payload.mappedValue}"`);
        }
        return true;
      }
    } catch (e) {
      console.warn('[ESL LEARN NOTICE]:', e.message);
    }
    return false;
  }

  listenToCommands(onCommand) {
    let isExecuting = false;
    let fallbackPollTimer = null;

    const handleCommandData = async (data, markExecuted) => {
      if (data && data.command && !data.executed && !isExecuting) {
        isExecuting = true;
        try {
          await markExecuted();
          onCommand(data.command, data);
        } finally {
          setTimeout(() => { isExecuting = false; }, 2000);
        }
      }
    };

    const stopFallbackPoll = () => {
      if (fallbackPollTimer) {
        clearInterval(fallbackPollTimer);
        fallbackPollTimer = null;
      }
    };

    const startFallbackPoll = (pollFn) => {
      if (fallbackPollTimer) return;
      fallbackPollTimer = setInterval(async () => {
        if (isExecuting) return;
        try {
          await pollFn();
        } catch (_) {}
      }, 15000);
    };

    if (this.mode === 'admin') {
      let unsub = null;
      const pollOnce = async () => {
        const doc = await this.db.collection('wa_bot_session').doc('gateway_command').get();
        if (doc.exists) {
          await handleCommandData(doc.data(), () => doc.ref.update({ executed: true, executedAt: new Date() }));
        }
      };
      const attach = () => {
        if (unsub) { try { unsub(); } catch (_) {} }
        unsub = this.db.collection('wa_bot_session').doc('gateway_command').onSnapshot(
          async doc => {
            stopFallbackPoll();
            if (doc.exists) {
              await handleCommandData(doc.data(), () => doc.ref.update({ executed: true, executedAt: new Date() }));
            }
          },
          err => {
            console.warn('[FIREBASE COMMAND LISTENER WARN]', err?.message || err);
            startFallbackPoll(pollOnce);
            setTimeout(attach, 5000);
          }
        );
      };
      attach();
    } else if (this.mode === 'client') {
      const { doc, onSnapshot, updateDoc, getDoc, serverTimestamp } = this.clientSdk;
      const cmdRef = doc(this.clientDb, 'wa_bot_session', 'gateway_command');
      let unsub = null;
      const pollOnce = async () => {
        const snap = await getDoc(cmdRef);
        if (snap.exists()) {
          await handleCommandData(snap.data(), () => updateDoc(cmdRef, {
            executed: true,
            executedAt: serverTimestamp()
          }));
        }
      };
      const attach = () => {
        if (unsub) { try { unsub(); } catch (_) {} }
        unsub = onSnapshot(
          cmdRef,
          async snap => {
            stopFallbackPoll();
            if (snap.exists()) {
              await handleCommandData(snap.data(), () => updateDoc(cmdRef, {
                executed: true,
                executedAt: serverTimestamp()
              }));
            }
          },
          err => {
            console.warn('[FIREBASE COMMAND LISTENER WARN]', err?.message || err);
            startFallbackPoll(pollOnce);
            setTimeout(attach, 5000);
          }
        );
      };
      attach();
    }
  }

  listenToSettings(onSettings) {
    if (this.mode === 'admin') {
      const attachPrimary = () => {
        const unsub = this.db.collection('app_settings').doc('wa_auto_po_settings').onSnapshot(doc => {
          if (doc && doc.exists) {
            onSettings(doc.data());
          }
        }, err => {
          console.warn('[FIREBASE ADMIN SETTINGS WARN]', err.message, '- menyambung ulang dalam 10 detik...');
          try { unsub(); } catch (_) {}
          setTimeout(attachPrimary, 10000);
        });
      };
      attachPrimary();

      // Fallback listener ganda ke wa_bot_session/settings
      const attachFallback = () => {
        const unsub = this.db.collection('wa_bot_session').doc('settings').onSnapshot(doc => {
          if (doc && doc.exists) {
            onSettings(doc.data());
          }
        }, () => {
          try { unsub(); } catch (_) {}
          setTimeout(attachFallback, 10000);
        });
      };
      attachFallback();
    } else if (this.mode === 'client') {
      const { doc, onSnapshot } = this.clientSdk;
      const attachPrimary = () => {
        const unsub = onSnapshot(doc(this.clientDb, 'app_settings', 'wa_auto_po_settings'), snap => {
          if (snap && snap.exists()) {
            onSettings(snap.data());
          }
        }, err => {
          console.warn('[FIREBASE CLIENT SETTINGS WARN]', err.message, '- menyambung ulang dalam 10 detik...');
          try { unsub(); } catch (_) {}
          setTimeout(attachPrimary, 10000);
        });
      };
      attachPrimary();

      // Fallback listener ganda ke wa_bot_session/settings
      const attachFallback = () => {
        const unsub = onSnapshot(doc(this.clientDb, 'wa_bot_session', 'settings'), snap => {
          if (snap && snap.exists()) {
            onSettings(snap.data());
          }
        }, () => {
          try { unsub(); } catch (_) {}
          setTimeout(attachFallback, 10000);
        });
      };
      attachFallback();
    }
  }

  // Sinkronisasi realtime ID pesan di antara seluruh node klaster (Laptop, Redmi, Asus)
  listenToRecentMessageIds(onNewIds) {
    if (typeof onNewIds !== 'function') return;
    try {
      if (this.mode === 'admin' && this.db) {
        const attach = () => {
          const unsub = this.db.collection('incoming_po_chats')
            .orderBy('receivedAt', 'desc')
            .limit(30)
            .onSnapshot(snap => {
              if (!snap || snap.empty) return;
              const ids = [];
              snap.docChanges().forEach(change => {
                if (change.type === 'added' || change.type === 'modified') {
                  const d = change.doc.data();
                  if (d.messageId) ids.push(d.messageId);
                  if (Array.isArray(d.messageIds)) {
                    d.messageIds.forEach(id => ids.push(id));
                  }
                }
              });
              if (ids.length > 0) onNewIds(ids);
            }, err => {
              console.warn('[FIREBASE RECENT MSG IDS WARN]', err.message, '- menyambung ulang dalam 10 detik...');
              try { unsub(); } catch (_) {}
              setTimeout(attach, 10000);
            });
        };
        attach();
      } else if (this.mode === 'client' && this.clientDb) {
        const { collection, query, orderBy, limit, onSnapshot } = this.clientSdk;
        const q = query(
          collection(this.clientDb, 'incoming_po_chats'),
          orderBy('receivedAt', 'desc'),
          limit(30)
        );
        const attach = () => {
          const unsub = onSnapshot(q, snap => {
            if (!snap || snap.empty) return;
            const ids = [];
            snap.docChanges().forEach(change => {
              if (change.type === 'added' || change.type === 'modified') {
                const d = change.doc.data();
                if (d.messageId) ids.push(d.messageId);
                if (Array.isArray(d.messageIds)) {
                  d.messageIds.forEach(id => ids.push(id));
                }
              }
            });
            if (ids.length > 0) onNewIds(ids);
          }, err => {
            console.warn('[FIREBASE CLIENT RECENT MSG IDS WARN]', err.message, '- menyambung ulang dalam 10 detik...');
            try { unsub(); } catch (_) {}
            setTimeout(attach, 10000);
          });
        };
        attach();
      }
    } catch (e) {
      console.warn('[FIREBASE LISTEN MSG IDS INIT ERROR]', e.message);
    }
  }

  /**
   * Membangun daftar kandidat tagihan untuk pencocokan bukti transfer:
   * - Guard Anti-#434/#436/#449/#465: Faktur berstatus 'DIKIRIM' yang sudah tidak ada di koleksi `receivables` (Menu Kartu Piutang)
   *   otomatis dilewati agar faktur lama yang bukti/datanya sudah dibereskan tidak pernah salah cocok.
   * - Faktur yang masih 'PENDING' / 'PARSIAL' tetap diikutkan meski belum tersinkron ke `receivables`.
   * - Jika dokumen ada di `receivables`, status `isLunas` / `isLocked` pada `receivables` diprioritaskan.
   */
  _buildPaymentCandidatePool(trDocs = [], recDocs = [], amount = 0) {
    const exactAmountUnpaidList = [];
    const allUnpaidCandidates = [];
    const allOpenInvoices = [];
    const tokoToCustomerId = new Map();

    const receivablesByNo = new Map();
    for (const entry of (recDocs || [])) {
      const d = entry?.data || entry || {};
      const cleanNo = String(d.noInvoice || d.invoiceNo || '').replace(/\D/g, '');
      if (cleanNo) {
        receivablesByNo.set(cleanNo, { id: entry?.id || cleanNo, data: d });
      }
    }

    for (const entry of (trDocs || [])) {
      const id = entry?.id || entry?.invoiceNo || '';
      const d = entry?.data || entry || {};
      const statusTransfer = (d.statusTransfer || '').toUpperCase();
      if (statusTransfer === 'PAID') continue;
      if (d.isLocked === true) continue;
      const status = (d.status || '').toUpperCase();
      const note = (d.note || '').toUpperCase();
      if (status === 'DIPINDAH' || note.startsWith('DIPINDAH') || d.movedToInvoice || Number(d.grandTotal || 0) <= 0) continue;

      const noInvoice = String(d.invoiceNo || id || '').replace(/\D/g, '');
      const toko = (d.aliasName || d.customerName || '').toUpperCase();
      const fullCust = (d.customerName || '').toUpperCase();
      const fullAlias = (d.aliasName || '').toUpperCase();
      const custId = String(d.customerId || '').trim();
      if (custId && toko) {
        tokoToCustomerId.set(toko.replace(/\([^)]*\)/g, '').trim(), custId);
        if (fullCust) tokoToCustomerId.set(fullCust.replace(/\([^)]*\)/g, '').trim(), custId);
        if (fullAlias) tokoToCustomerId.set(fullAlias.replace(/\([^)]*\)/g, '').trim(), custId);
      }

      // Guard Menu Kartu Piutang (`receivables`):
      const recEntry = noInvoice ? receivablesByNo.get(noInvoice) : null;
      if (recEntry) {
        const rd = recEntry.data || {};
        if (rd.isLunas === true || rd.isLocked === true) continue;
      } else if (status === 'DIKIRIM') {
        // Faktur lama DIKIRIM yang tidak ada di koleksi `receivables` (seperti #434/#436/#449/#465) DIABAIKAN aman
        continue;
      }

      const total = Number(d.grandTotal || 0) - Number(d.returnAmount || 0);
      const paid = Number(d.paidAmount || 0);
      const remaining = Math.max(0, total - paid);
      const targetAmt = remaining > 0 ? remaining : total;

      let trDate = null;
      if (d.date && typeof d.date.toDate === 'function') trDate = d.date.toDate();
      else if (d.date) trDate = new Date(d.date);

      const item = {
        noInvoice,
        toko,
        fullCust,
        customerId: custId,
        nominal: targetAmt,
        isLunas: false,
        docId: id,
        fromTransaction: true,
        trDate,
      };

      if (noInvoice && targetAmt > 0) {
        allOpenInvoices.push(item);
      }

      const amountDiff = Math.abs(targetAmt - amount);
      const isAmountMatch = amountDiff <= 150 || (targetAmt > 1000000 && amount > 10000 && Math.abs(Math.floor(targetAmt / 1000) - amount) <= 1);
      if (!isAmountMatch) continue;

      exactAmountUnpaidList.push(item);
      allUnpaidCandidates.push(item);
    }

    for (const entry of (recDocs || [])) {
      const docId = entry?.id || '';
      const d = entry?.data || entry || {};
      if (d.isLunas || d.isLocked) continue;
      const noInvoice = String(d.noInvoice || d.invoiceNo || '').replace(/\D/g, '');
      const toko = (d.toko || d.customerName || '').toUpperCase();
      const nominal = Number(d.nominal || d.totalTagihan || d.total || 0);
      const paid = Number(d.paidAmount || (Array.isArray(d.payments) ? d.payments.reduce((s, p) => s + (Number(p.amount) || 0), 0) : 0));
      const remaining = Math.max(0, nominal - paid);
      const targetAmt = remaining > 0 ? remaining : nominal;

      let trDate = null;
      if (d.tanggal && typeof d.tanggal.toDate === 'function') trDate = d.tanggal.toDate();
      else if (d.tanggal) trDate = new Date(d.tanggal);

      const resolvedCustId = String(d.customerId || tokoToCustomerId.get(toko.replace(/\([^)]*\)/g, '').trim()) || '').trim();
      const item = {
        noInvoice,
        toko,
        fullCust: toko,
        customerId: resolvedCustId,
        nominal: targetAmt,
        isLunas: false,
        docId,
        fromTransaction: false,
        trDate,
      };

      if (noInvoice && targetAmt > 0) {
        const existingOpen = allOpenInvoices.find(x => x.noInvoice === noInvoice);
        if (existingOpen) {
          existingOpen.nominal = targetAmt;
        } else {
          allOpenInvoices.push(item);
        }
      }

      if (allUnpaidCandidates.some(c => c.noInvoice === noInvoice)) continue;

      const amountDiff = Math.abs(targetAmt - amount);
      const isAmountMatch = amountDiff <= 150 || (targetAmt > 1000000 && amount > 10000 && Math.abs(Math.floor(targetAmt / 1000) - amount) <= 1);
      if (!isAmountMatch) continue;

      exactAmountUnpaidList.push(item);
      allUnpaidCandidates.push(item);
    }

    return {
      exactAmountUnpaidList,
      allUnpaidCandidates,
      allOpenInvoices,
    };
  }

  async findMatchingReceivable(customerHint, amount, rawOcrText = '', visualFeatures = null, referenceNo = '', options = {}) {
    if (!amount || amount <= 0) return null;
    const cleanHint = (customerHint || '').toUpperCase().trim();
    const upperOcr = (rawOcrText || '').toUpperCase();
    const cleanOutgoing = (options?.outgoingContextHint || '').toUpperCase().trim();
    const cleanRef = (referenceNo || '').replace(/[^A-Za-z0-9]/g, '').toUpperCase();
    const incomingDHash = visualFeatures?.dHash || '';
    const incomingEmbedding = visualFeatures?.embedding || null;
    const incomingBank = (visualFeatures?.bankHint || '').toUpperCase().trim();

    try {
      await this.ensureAuthenticated();
      if (this.customerProfiles.size === 0) {
        await this.loadCustomerTransferProfiles();
      }

      // 0. ENGINE SELF-LEARNING (ESL): Ambil memori aturan yang pernah dipelajari
      let learnedRules = [];
      try {
        if (this.mode === 'admin' && this.db) {
          const rulesSnap = await this.db.collection('ai_knowledge_rules')
            .where('type', 'in', ['customer_alias', 'bank_transfer_profile'])
            .get();
          learnedRules = rulesSnap.docs.map(d => d.data());
        } else if (this.mode === 'client' && this.clientDb) {
          const { collection, query, where, getDocs } = this.clientSdk;
          const rulesSnap = await getDocs(query(collection(this.clientDb, 'ai_knowledge_rules'), where('type', 'in', ['customer_alias', 'bank_transfer_profile'])));
          learnedRules = rulesSnap.docs.map(d => d.data());
        }
      } catch (_) {}

      const getInitials = (str) => {
        return str
          .replace(/[^A-Za-z0-9\s]/g, ' ')
          .split(/\s+/)
          .filter(Boolean)
          .map(w => w[0])
          .join('')
          .toUpperCase();
      };

      const isNameMatched = (toko, hint) => {
        if (!toko) return false;
        const cleanToko = toko.toUpperCase().trim();

        for (const rule of learnedRules) {
          const kw = (rule.keyword || '').toUpperCase().trim();
          const target = (rule.mappedValue || '').toUpperCase().trim();
          if (isBankBlacklisted(kw)) continue;

          if (rule.type === 'bank_transfer_profile') {
            const accNum = (rule.accountNumber || '').replace(/[^0-9]/g, '');
            const ocrDigits = upperOcr.replace(/[^0-9]/g, '');
            const isAccHit = accNum.length >= 3 && ocrDigits.includes(accNum);
            const isNameHit = kw.length >= 3 && upperOcr.includes(kw);
            if (isAccHit || isNameHit) {
              if (cleanToko.includes(target) || target.includes(cleanToko)) {
                return true;
              }
            }
          } else {
            if (kw.length >= 3 && target.length >= 3) {
              const kwDigits = kw.replace(/[^0-9]/g, '');
              const ocrDigits = upperOcr.replace(/[^0-9]/g, '');
              const isNumericMatch = (kwDigits.length >= 6 && ocrDigits.includes(kwDigits));
              const isOcrHit = upperOcr.includes(kw) || cleanHint.includes(kw) || isNumericMatch;
              if (isOcrHit) {
                if (cleanToko.includes(target) || target.includes(cleanToko)) {
                  return true;
                }
              }
            }
          }
        }

        if (upperOcr) {
          if (cleanToko.includes('(')) {
            const parts = cleanToko.split('(');
            const outside = parts[0].trim();
            const inside = parts[1].replace(')', '').trim();
            if (inside.length >= 3 && upperOcr.includes(inside)) return true;
            if (outside.length >= 3 && upperOcr.includes(outside)) return true;
          } else if (cleanToko.length >= 3 && upperOcr.includes(cleanToko)) {
            return true;
          }
        }

        if (!hint) return false;
        const filteredHint = hint
          .replace(/\b(DARI|KE|PENGIRIM|SEABANK|BCA|MANDIRI|BRI|BNI|BANK|TRANSFER|BI-FAST|REALTIME|SUKSES|BERHASIL|BAYAR|BERES|LUNAS|TITIP|INVOICE|INV)\b/gi, ' ')
          .replace(/[^A-Za-z0-9\s]/g, ' ')
          .trim();

        if (!filteredHint) return false;

        const tokoInitials = getInitials(cleanToko);
        const hintInitials = getInitials(filteredHint);

        if (filteredHint.includes(cleanToko) || cleanToko.includes(filteredHint)) return true;
        if (filteredHint === tokoInitials || hintInitials === filteredHint || tokoInitials === hintInitials) return true;
        const stopTokens = new Set(['CV', 'PT', 'UD', 'PD', 'FA', 'TOKO', 'WARUNG', 'MARKET', 'FROZEN', 'FOOD', 'FF', 'DAN', 'YANG', 'DARI', 'UNTUK', 'SUDAH', 'ADA', 'YANG', 'NOV', 'DES', 'JAN', 'FEB', 'MAR', 'APR', 'MEI', 'JUN', 'JUL', 'AGU', 'SEP', 'OKT']);
        const hintWords = filteredHint.split(/\s+/).filter(w => w.length >= 2 && !stopTokens.has(w));
        const tokoWords = cleanToko.replace(/[()]/g, ' ').split(/\s+/).filter(w => w.length >= 2 && !stopTokens.has(w));
        if (hintWords.some(w => w.length >= 3 && cleanToko.includes(w))) return true;
        if (tokoWords.some(tw => tw.length >= 2 && hintWords.includes(tw))) return true;

        return false;
      };

      // Extract optional date hint from OCR/caption (e.g. "4 nov", "4/12", "04-11")
      const extractDateHints = (txt) => {
        const hints = [];
        const monthMap = {
          jan: 0, januari: 0, feb: 1, februari: 1, mar: 2, maret: 2, apr: 3, april: 3,
          mei: 4, jun: 5, juni: 5, jul: 6, juli: 6, agu: 7, agustus: 7, ags: 7,
          sep: 8, september: 8, okt: 9, oktober: 9, nov: 10, november: 10, des: 11, desember: 11
        };
        const mText = txt.match(/\b(\d{1,2})\s+(jan|januari|feb|februari|mar|maret|apr|april|mei|jun|juni|jul|juli|agu|agustus|ags|sep|september|okt|oktober|nov|november|des|desember)\b/gi) || [];
        for (const mt of mText) {
          const p = mt.trim().split(/\s+/);
          const day = parseInt(p[0], 10);
          const mon = monthMap[p[1].toLowerCase()];
          if (day >= 1 && day <= 31 && mon !== undefined) hints.push({ day, mon });
        }
        return hints;
      };
      const dateHints = extractDateHints(`${cleanHint} ${upperOcr}`);

      // Extract explicit invoice numbers from OCR/caption (e.g. "706", "#706", "4/12-706")
      const explicitInvNums = new Set();
      const invMatches = `${cleanHint} ${upperOcr}`.match(/(?:#|INV(?:OICE)?\s*[:#-]?\s*|\/\d{1,2}\s*[-–]\s*)(\d{2,5})\b/gi) || [];
      for (const im of invMatches) {
        const d = im.match(/(\d{2,5})$/);
        if (d) explicitInvNums.add(d[1]);
      }

      // Extract invoice numbers mentioned in outgoing Admin context (e.g. "yang 664 dan 665?")
      const outgoingInvNums = new Set();
      if (cleanOutgoing) {
        const outTagMatches = cleanOutgoing.match(/(?:#|INV(?:OICE)?\s*[:#-]?\s*|FAKTUR\s*#?\s*)(\d{2,5})\b/gi) || [];
        for (const im of outTagMatches) {
          const d = im.match(/(\d{2,5})$/);
          if (d) outgoingInvNums.add(d[1]);
        }
        const standaloneNums = cleanOutgoing.match(/\b(\d{3,4})\b/g) || [];
        for (const numStr of standaloneNums) {
          const n = parseInt(numStr, 10);
          if (n >= 100 && n <= 9999 && (n < 2020 || n > 2035)) {
            outgoingInvNums.add(numStr);
          }
        }
      }

      // 1. PRIORITAS UTAMA: Periksa transaksi & receivables
      let trDocs = [];
      if (this.mode === 'admin' && this.db) {
        const trSnap = await this.db.collection('transactions').get();
        trDocs = trSnap.docs.map(doc => ({ id: doc.id, data: doc.data() }));
      } else if (this.mode === 'client' && this.clientDb) {
        const { collection, getDocs } = this.clientSdk;
        const trSnap = await getDocs(collection(this.clientDb, 'transactions'));
        trDocs = trSnap.docs.map(doc => ({ id: doc.id, data: doc.data() }));
      }

      // Anti-Double-Pay check against PAID transactions
      for (const { id, data: d } of trDocs) {
        const stTr = (d.statusTransfer || '').toUpperCase();
        if (stTr !== 'PAID') continue;
        const usedRefs = Array.isArray(d.usedProofRefs) ? d.usedProofRefs : [];
        const usedHashes = Array.isArray(d.usedProofHashes) ? d.usedProofHashes : [];
        if ((cleanRef.length >= 10 && usedRefs.includes(cleanRef)) || (incomingDHash && usedHashes.includes(incomingDHash))) {
          return {
            isDuplicateProof: true,
            duplicateInvoiceNo: String(d.invoiceNo || id),
            duplicateCustomer: d.aliasName || d.customerName || '',
          };
        }
      }

      // Ambil juga koleksi receivables (Menu Kartu Piutang) agar faktur DIKIRIM lama yang sudah dihapus dari Kartu Piutang (#434/#436/#449/#465) tidak pernah ikut cocok
      let recDocs = [];
      if (this.mode === 'admin' && this.db) {
        const recSnap = await this.db.collection('receivables').get();
        recDocs = recSnap.docs.map(doc => ({ id: doc.id, data: doc.data() }));
      } else if (this.mode === 'client' && this.clientDb) {
        const { collection, getDocs } = this.clientSdk;
        const recSnap = await getDocs(collection(this.clientDb, 'receivables'));
        recDocs = recSnap.docs.map(doc => ({ id: doc.id, data: doc.data() }));
      }

      const {
        exactAmountUnpaidList,
        allUnpaidCandidates,
        allOpenInvoices,
      } = this._buildPaymentCandidatePool(trDocs, recDocs, amount);

      // 2. MULTI-SIGNAL SCORING for all unpaid exact-amount candidates
      const scored = allUnpaidCandidates.map(c => {
        let score = 0;
        const reasons = [];

        if (explicitInvNums.has(c.noInvoice)) {
          score += 50;
          reasons.push(`No.Faktur #${c.noInvoice}`);
        } else if (outgoingInvNums.has(c.noInvoice)) {
          score += 35;
          reasons.push(`Konteks Chat #${c.noInvoice}`);
        }

        if (isNameMatched(c.toko, cleanHint)) {
          score += 35;
          reasons.push('Nama/ESL cocok');
        } else if (cleanOutgoing && isNameMatched(c.toko, cleanOutgoing)) {
          score += 20;
          reasons.push('Konteks chat toko cocok');
        }

        // ONNX Visual Profile lookup
        const profileKey = (c.customerId || c.toko || '').toUpperCase().trim();
        const profile = this.customerProfiles.get(profileKey) || this.customerProfiles.get(c.toko) || null;
        if (profile && incomingEmbedding) {
          const { bestSim, bankMatch } = onnxMatcher.scoreCustomerVisual(profile.prototypes, incomingEmbedding, incomingBank);
          if (bestSim >= 0.88) {
            score += 30;
            reasons.push(`ONNX Visual ${(bestSim * 100).toFixed(0)}%`);
          } else if (bestSim >= 0.82) {
            score += 20;
            reasons.push(`ONNX Visual ${(bestSim * 100).toFixed(0)}%`);
          }
          if (bankMatch) {
            score += 10;
            reasons.push(`Bank ${incomingBank}`);
          }
        }

        // Date hint match (e.g. "4 nov")
        if (dateHints.length > 0 && c.trDate && !isNaN(c.trDate.getTime())) {
          const cDay = c.trDate.getDate();
          const cMon = c.trDate.getMonth();
          if (dateHints.some(dh => dh.day === cDay && dh.mon === cMon)) {
            score += 25;
            reasons.push('Tanggal nota cocok');
          }
        }

        // Unique unpaid amount bonus
        if (exactAmountUnpaidList.length === 1) {
          score += 30;
          reasons.push('Nominal unik (1 nota)');
        }

        return { ...c, confidenceScore: score, matchReasons: reasons };
      });

      scored.sort((a, b) => (b.confidenceScore - a.confidenceScore) || (Number(b.noInvoice || 0) - Number(a.noInvoice || 0)));

      if (scored.length > 0) {
        const top1 = scored[0];
        const top2 = scored[1] || null;
        const isUniqueOrClearLead = !top2 || (top1.confidenceScore - top2.confidenceScore >= 15);

        if (top1.confidenceScore >= 45 && isUniqueOrClearLead) {
          console.log(`[MULTI-SIGNAL MATCH] 🎯 #${top1.noInvoice} (${top1.toko}) Skor=${top1.confidenceScore} [${top1.matchReasons.join(', ')}]`);
          try {
            if (this.mode === 'admin' && top1.fromTransaction) {
              const recSnapUp = await this.db.collection('receivables').where('noInvoice', '==', top1.noInvoice).get();
              recSnapUp.forEach(rDoc => {
                if (Math.abs(Number(rDoc.data().nominal || 0) - top1.nominal) > 100) {
                  rDoc.ref.update({ nominal: top1.nominal });
                }
              });
            }
          } catch (_) {}
          return { ...top1, topCandidates: scored.slice(0, 3) };
        }

        if (scored.some(s => s.confidenceScore > 0)) {
          console.log(`[MULTI-SIGNAL AMBIGUOUS] ⚠️ Kandidat terlalu dekat/skor rendah: ${scored.slice(0, 3).map(s => `#${s.noInvoice}(${s.toko}:${s.confidenceScore})`).join(' vs ')}`);
          return { ambiguous: true, candidates: scored.slice(0, 3) };
        }
      }

      // 3. TAHAP B: PENCARIAN GABUNGAN MULTI-FAKTUR (SUBSET-SUM PER TOKO, OPSI 1)
      if (!options?.skipMultiMatch && allOpenInvoices.length >= 2) {
        const customerGroups = new Map();
        for (const inv of allOpenInvoices) {
          const normToko = (inv.toko || inv.fullCust || '').replace(/\([^)]*\)/g, '').replace(/\s+/g, ' ').trim();
          const groupKey = inv.customerId ? `ID:${inv.customerId}` : `NAME:${normToko}`;
          if (!normToko && !inv.customerId) continue;
          if (!customerGroups.has(groupKey)) {
            customerGroups.set(groupKey, {
              groupKey,
              toko: inv.toko || inv.fullCust || normToko,
              customerId: inv.customerId || '',
              invoices: [],
            });
          }
          const grp = customerGroups.get(groupKey);
          if (!grp.invoices.some(x => x.noInvoice === inv.noInvoice)) {
            grp.invoices.push(inv);
          }
        }

        const slipDate = this.parseSlipDateTime(options?.rawDate || '', rawOcrText, null);
        const slipDateLimitMs = (slipDate && !isNaN(slipDate.getTime())) ? (slipDate.getTime() + 36 * 60 * 60 * 1000) : null;
        const TOLERANCE_RP = 150;
        const rawMatchedCombos = [];

        for (const grp of customerGroups.values()) {
          if (grp.invoices.length < 2) continue;

          // Urutkan FIFO (faktur terlama ke terbaru), dahulukan yang disebut di chat jika > 22 nota
          const sortedInvs = [...grp.invoices].sort((a, b) => {
            const ta = a.trDate && !isNaN(a.trDate.getTime()) ? a.trDate.getTime() : 0;
            const tb = b.trDate && !isNaN(b.trDate.getTime()) ? b.trDate.getTime() : 0;
            if (ta !== tb) return ta - tb;
            return (parseInt(a.noInvoice, 10) || 0) - (parseInt(b.noInvoice, 10) || 0);
          });

          let pool = sortedInvs;
          if (pool.length > 22) {
            const priority = pool.filter(x => explicitInvNums.has(x.noInvoice) || outgoingInvNums.has(x.noInvoice));
            const rest = pool.filter(x => !explicitInvNums.has(x.noInvoice) && !outgoingInvNums.has(x.noInvoice));
            pool = [...priority, ...rest].slice(0, 22);
          }

          const totalPool = pool.reduce((s, x) => s + x.nominal, 0);
          if (totalPool + TOLERANCE_RP < amount) continue;

          const byAmtDesc = [...pool].sort((a, b) => b.nominal - a.nominal);
          const max5Sum = byAmtDesc.slice(0, Math.min(5, byAmtDesc.length)).reduce((s, x) => s + x.nominal, 0);
          if (max5Sum + TOLERANCE_RP < amount) continue;

          const foundForGroup = [];
          const seenKeys = new Set();
          const maxK = Math.min(5, pool.length);

          // Iterative deepening k = 2..5 agar pasangan 2 faktur selalu diprioritaskan
          for (let targetK = 2; targetK <= maxK; targetK++) {
            const searchK = (startIdx, current, currentSum) => {
              if (foundForGroup.length >= 3) return;
              if (current.length === targetK) {
                if (Math.abs(currentSum - amount) <= TOLERANCE_RP) {
                  const key = current.map(x => x.noInvoice).sort().join(',');
                  if (!seenKeys.has(key)) {
                    seenKeys.add(key);
                    foundForGroup.push({
                      invoices: [...current],
                      totalNominal: currentSum,
                    });
                  }
                }
                return;
              }
              const need = targetK - current.length;
              if (startIdx + need > pool.length) return;
              for (let i = startIdx; i <= pool.length - need; i++) {
                const nextSum = currentSum + pool[i].nominal;
                if (nextSum > amount + TOLERANCE_RP) continue;
                searchK(i + 1, [...current, pool[i]], nextSum);
                if (foundForGroup.length >= 3) return;
              }
            };
            searchK(0, [], 0);
            if (foundForGroup.length > 0) break;
          }

          for (const fc of foundForGroup) {
            rawMatchedCombos.push({
              toko: grp.toko,
              customerId: grp.customerId,
              invoices: fc.invoices,
              totalNominal: fc.totalNominal,
              oldestPoolCount: pool.length,
              isFifoHead: fc.invoices.every((x, idx) => pool[idx] && pool[idx].noInvoice === x.noInvoice),
            });
          }
        }

        if (rawMatchedCombos.length > 0) {
          const isSingleUniqueCombo = rawMatchedCombos.length === 1;
          const scoredCombos = rawMatchedCombos.map(mc => {
            let score = 0;
            const reasons = [];

            const ocrInvHits = mc.invoices.filter(x => explicitInvNums.has(x.noInvoice)).length;
            const outInvHits = mc.invoices.filter(x => outgoingInvNums.has(x.noInvoice)).length;

            if (ocrInvHits === mc.invoices.length) {
              score += 55;
              reasons.push(`No.Faktur cocok semua (#${mc.invoices.map(x => x.noInvoice).join('+#')})`);
            } else if (ocrInvHits > 0) {
              score += 30;
              reasons.push(`${ocrInvHits} No.Faktur di struk cocok`);
            }

            if (outInvHits >= 2 && outInvHits === mc.invoices.length) {
              score += 45;
              reasons.push(`Konteks chat Admin cocok (#${mc.invoices.map(x => x.noInvoice).join('+#')})`);
            } else if (outInvHits > 0) {
              score += 25;
              reasons.push(`Konteks chat Admin sebut ${outInvHits} faktur`);
            }

            const ocrNameHit = isNameMatched(mc.toko, cleanHint);
            const outNameHit = Boolean(cleanOutgoing && isNameMatched(mc.toko, cleanOutgoing));
            if (ocrNameHit) {
              score += 35;
              reasons.push('Nama/ESL toko cocok');
            } else if (outNameHit) {
              score += 25;
              reasons.push('Konteks chat sebut toko');
            }

            let onnxStrongMatch = false;
            const profileKey = (mc.customerId || mc.toko || '').toUpperCase().trim();
            const profile = this.customerProfiles.get(profileKey) || this.customerProfiles.get(mc.toko) || null;
            if (profile && incomingEmbedding) {
              const { bestSim, bankMatch } = onnxMatcher.scoreCustomerVisual(profile.prototypes, incomingEmbedding, incomingBank);
              if (bestSim >= 0.88) {
                score += 30;
                reasons.push(`ONNX Visual ${(bestSim * 100).toFixed(0)}%`);
                if (bankMatch) onnxStrongMatch = true;
              } else if (bestSim >= 0.82) {
                score += 20;
                reasons.push(`ONNX Visual ${(bestSim * 100).toFixed(0)}%`);
              }
              if (bankMatch) {
                score += 10;
                reasons.push(`Bank ${incomingBank}`);
              }
            }

            let dateValid = true;
            if (slipDateLimitMs) {
              const hasFutureInv = mc.invoices.some(x => x.trDate && !isNaN(x.trDate.getTime()) && x.trDate.getTime() > slipDateLimitMs);
              if (hasFutureInv) {
                dateValid = false;
                score -= 25;
                reasons.push('Tanggal nota > tanggal transfer');
              } else {
                score += 15;
                reasons.push('Tanggal nota valid');
              }
            }

            if (mc.isFifoHead) {
              score += 10;
              reasons.push('Urutan piutang terlama (FIFO)');
            }

            if (isSingleUniqueCombo) {
              score += 20;
              reasons.push('Kombinasi unik 1 toko di database');
            }

            const hasOwnerEvidence = Boolean(
              ocrInvHits > 0 ||
              ocrNameHit ||
              (outInvHits >= 2) ||
              (outNameHit && outInvHits >= 1) ||
              (outNameHit && isSingleUniqueCombo) ||
              onnxStrongMatch
            );

            return {
              ...mc,
              score,
              reasons,
              dateValid,
              hasOwnerEvidence,
              invoiceNos: mc.invoices.map(x => x.noInvoice),
            };
          });

          scoredCombos.sort((a, b) => (b.score - a.score) || (a.invoices.length - b.invoices.length));

          const serializedCombos = scoredCombos.slice(0, 3).map(c => ({
            toko: c.toko,
            customerId: c.customerId,
            invoiceNos: c.invoiceNos,
            invoices: c.invoices.map(i => ({
              noInvoice: i.noInvoice,
              nominal: i.nominal,
              trDate: i.trDate && !isNaN(i.trDate.getTime()) ? i.trDate.toISOString() : null,
            })),
            totalNominal: c.totalNominal,
            score: c.score,
            matchReasons: c.reasons,
            hasOwnerEvidence: c.hasOwnerEvidence,
          }));

          const topCombo = scoredCombos[0];
          const secondCombo = scoredCombos[1] || null;
          const isLeadClear = !secondCombo || (topCombo.score - secondCombo.score >= 15);

          if (topCombo.hasOwnerEvidence && topCombo.dateValid && topCombo.score >= 45 && isLeadClear) {
            console.log(`[MULTI-INVOICE AUTO-MATCH] 🎯 ${topCombo.toko} [${topCombo.invoiceNos.map(n => `#${n}`).join(' + ')}] = Rp ${topCombo.totalNominal.toLocaleString('id-ID')} | Skor=${topCombo.score} [${topCombo.reasons.join(', ')}]`);
            return {
              isMultiMatch: true,
              isAutoMatchEligible: true,
              noInvoice: topCombo.invoiceNos[0],
              invoiceNos: topCombo.invoiceNos,
              invoices: topCombo.invoices,
              toko: topCombo.toko,
              customerId: topCombo.customerId,
              isLunas: false,
              confidenceScore: topCombo.score,
              matchReasons: topCombo.reasons,
              suggestedMultiMatches: serializedCombos,
            };
          }

          console.log(`[MULTI-INVOICE RECOMMEND] 💡 Ditemukan ${serializedCombos.length} kandidat gabungan (Opsi 1 tahan untuk konfirmasi): ${serializedCombos.map(c => `${c.toko}[${c.invoiceNos.map(n => `#${n}`).join('+')}]`).join(' | ')}`);
          return {
            isMultiMatch: true,
            isAutoMatchEligible: false,
            ambiguous: true,
            candidates: [],
            suggestedMultiMatches: serializedCombos,
          };
        }
      }

      return null;
    } catch (err) {
      console.warn('[FIREBASE RECEIVABLE MATCH ERROR]:', err.message);
      return null;
    }
  }

  parseSlipDateTime(rawDate, rawOcr, fallbackDate) {
    const text = ((rawDate || '') + '\n' + (rawOcr || '')).trim();

    const months = {
      'jan': 0, 'januari': 0, 'january': 0,
      'feb': 1, 'februari': 1, 'february': 1,
      'mar': 2, 'maret': 2, 'march': 2,
      'apr': 3, 'april': 3,
      'mei': 4, 'may': 4,
      'jun': 5, 'juni': 5, 'june': 5,
      'jul': 6, 'juli': 6, 'july': 6,
      'agu': 7, 'agust': 7, 'agustus': 7, 'aug': 7, 'august': 7,
      'sep': 8, 'september': 8,
      'okt': 9, 'oktober': 9, 'oct': 9, 'october': 9,
      'nop': 10, 'nov': 10, 'november': 10,
      'des': 11, 'desember': 11, 'dec': 11, 'december': 11
    };

    let hr = 12, min = 0, sec = 0;
    // Prioritaskan format jam eksplisit e.g. "14:15:59" atau dengan label "Waktu / Jam / Pukul: 14:15"
    // Cegah angka desimal float e.g. "962.00" dikira sebagai jam 2:00
    const explicitTimeMatch = text.match(/(?:Jam|Pukul|Waktu|Time)\s*[:=]?\s*([0-2]?[0-9])[:.]([0-5][0-9])(?:[:.]([0-5][0-9]))?/i);
    const standardTimeMatch = text.match(/\b([0-2][0-9]):([0-5][0-9])(?::([0-5][0-9]))?\b/);
    const timeMatch = explicitTimeMatch || standardTimeMatch;
    if (timeMatch) {
      hr = parseInt(timeMatch[1], 10);
      min = parseInt(timeMatch[2], 10);
      if (timeMatch[3]) sec = parseInt(timeMatch[3], 10);
    }

    const dmyMatch = text.match(/(?:Tanggal|Tgl|Date)?\s*[:=]?\s*([0-3]?[0-9])[\/\-\.]([0-1]?[0-9])[\/\-\.]([0-9]{2,4})/i);
    if (dmyMatch) {
      const d = parseInt(dmyMatch[1], 10);
      const m = parseInt(dmyMatch[2], 10) - 1;
      let y = parseInt(dmyMatch[3], 10);
      if (y < 100) y += 2000;
      return new Date(y, m, d, hr, min, sec);
    }

    const textMonthMatch = text.match(/([0-3]?[0-9])\s+([A-Za-z]{3,9})\s+([0-9]{2,4})/i);
    if (textMonthMatch) {
      const d = parseInt(textMonthMatch[1], 10);
      const mStr = textMonthMatch[2].toLowerCase();
      const m = months[mStr] !== undefined ? months[mStr] : (months[mStr.substring(0, 3)] !== undefined ? months[mStr.substring(0, 3)] : 0);
      let y = parseInt(textMonthMatch[3], 10);
      if (y < 100) y += 2000;
      return new Date(y, m, d, hr, min, sec);
    }

    return fallbackDate || new Date();
  }

  async checkInvoiceExists(invoiceNo) {
    await this.ensureAuthenticated();
    const invClean = String(invoiceNo || '').replace(/\D/g, '').trim();
    if (!invClean) return false;
    try {
      if (this.mode === 'admin') {
        const trSnap = await this.db.collection('transactions').doc(invClean).get();
        if (trSnap.exists && (Number(trSnap.data()?.grandTotal) > 0 || trSnap.data()?.customerName)) {
          return true;
        }
        const recSnap = await this.db.collection('receivables').where('noInvoice', '==', invClean).get();
        return !recSnap.empty;
      } else if (this.mode === 'client') {
        const { doc, getDoc, collection, query, where, getDocs } = this.clientSdk;
        const trSnap = await getDoc(doc(this.clientDb, 'transactions', invClean));
        if (trSnap.exists() && (Number(trSnap.data()?.grandTotal) > 0 || trSnap.data()?.customerName)) {
          return true;
        }
        const recSnap = await getDocs(query(collection(this.clientDb, 'receivables'), where('noInvoice', '==', invClean)));
        return !recSnap.empty;
      }
    } catch (_) {}
    return false;
  }

  async settleInvoicePayment(invoiceNo, paymentData = {}) {
    await this.ensureAuthenticated();
    let invClean = String(invoiceNo || '').replace(/\D/g, '').trim();
    if (!invClean) return { success: false };

    // Validasi apakah faktur ini ada di database; jika tidak dan digit > 3, coba cari prefix valid (misal '69406' -> '694')
    const exists = await this.checkInvoiceExists(invClean);
    if (!exists && invClean.length > 3) {
      for (let len = 4; len >= 2; len--) {
        if (invClean.length > len) {
          const sub = invClean.substring(0, len);
          if (await this.checkInvoiceExists(sub)) {
            console.log(`[AUTO-SETTLE RESOLVE] 🎯 Faktur #${invClean} dialihkan ke #${sub} karena faktur #${sub} sah ditemukan di database.`);
            invClean = sub;
            break;
          }
        }
      }
    }

    try {
      console.log(`[AUTO-SETTLE] Memproses pembayaran otomatis Faktur #${invClean}...`);
      const transferDate = this.parseSlipDateTime(paymentData.rawDate, paymentData.rawOcrText, paymentData.receivedAt);
      const payAmount = Number(paymentData.amount) || 0;
      let effectiveNominal = 0;
      let newPaidAmount = payAmount;
      let willBeLunas = true;
      let remainingAfter = 0;
      let matchedReceivable = false;

      // 1. Process receivables update
      if (this.mode === 'admin') {
        const snap = await this.db.collection('receivables').where('noInvoice', '==', invClean).get();
        if (!snap.empty) {
          matchedReceivable = true;
          for (const d of snap.docs) {
            const existing = d.data();
            effectiveNominal = Number(existing.nominal || existing.totalTagihan || existing.total || 0);
            const currentPaid = Number(existing.paidAmount || (Array.isArray(existing.payments) ? existing.payments.reduce((sum, p) => sum + (Number(p.amount) || 0), 0) : 0));
            newPaidAmount = currentPaid + (payAmount > 0 ? payAmount : (effectiveNominal - currentPaid));
            willBeLunas = newPaidAmount >= (effectiveNominal - 1.0);
            remainingAfter = willBeLunas ? 0 : Math.max(0, effectiveNominal - newPaidAmount);

            const payments = Array.isArray(existing.payments) ? [...existing.payments] : [];
            payments.push({
              id: `pay_${Date.now()}`,
              amount: payAmount > 0 ? payAmount : effectiveNominal,
              date: transferDate,
              method: paymentData.bank ? `Transfer ${paymentData.bank}` : 'TRANSFER',
              notes: willBeLunas
                ? `Pelunasan otomatis via WhatsApp Gateway (${paymentData.bank || 'Transfer'})`
                : `Pembayaran Cicilan via WhatsApp Gateway (${paymentData.bank || 'Transfer'}) - Sisa Rp ${remainingAfter.toLocaleString('id-ID')}`,
              receiptUrl: paymentData.imageUrl || '',
              createdAt: new Date()
            });

            await d.ref.update({
              isLunas: willBeLunas,
              paidAmount: newPaidAmount,
              payments,
              updatedAt: new Date()
            });
          }
        }
      } else if (this.mode === 'client') {
        const { collection, query, where, getDocs, updateDoc } = this.clientSdk;
        const q = query(collection(this.clientDb, 'receivables'), where('noInvoice', '==', invClean));
        const snap = await getDocs(q);
        if (!snap.empty) {
          matchedReceivable = true;
          for (const d of snap.docs) {
            const existing = d.data();
            effectiveNominal = Number(existing.nominal || existing.totalTagihan || existing.total || 0);
            const currentPaid = Number(existing.paidAmount || (Array.isArray(existing.payments) ? existing.payments.reduce((sum, p) => sum + (Number(p.amount) || 0), 0) : 0));
            newPaidAmount = currentPaid + (payAmount > 0 ? payAmount : (effectiveNominal - currentPaid));
            willBeLunas = newPaidAmount >= (effectiveNominal - 1.0);
            remainingAfter = willBeLunas ? 0 : Math.max(0, effectiveNominal - newPaidAmount);

            const payments = Array.isArray(existing.payments) ? [...existing.payments] : [];
            payments.push({
              id: `pay_${Date.now()}`,
              amount: payAmount > 0 ? payAmount : effectiveNominal,
              date: transferDate,
              method: paymentData.bank ? `Transfer ${paymentData.bank}` : 'TRANSFER',
              notes: willBeLunas
                ? `Pelunasan otomatis via WhatsApp Gateway (${paymentData.bank || 'Transfer'})`
                : `Pembayaran Cicilan via WhatsApp Gateway (${paymentData.bank || 'Transfer'}) - Sisa Rp ${remainingAfter.toLocaleString('id-ID')}`,
              receiptUrl: paymentData.imageUrl || '',
              createdAt: new Date()
            });

            await updateDoc(d.ref, {
              isLunas: willBeLunas,
              paidAmount: newPaidAmount,
              payments,
              updatedAt: new Date()
            });
          }
        }
      }

      // If not in receivables yet, read transaction to check grandTotal
      if (!matchedReceivable) {
        let trSnap;
        if (this.mode === 'admin') {
          trSnap = await this.db.collection('transactions').doc(invClean).get();
        } else if (this.mode === 'client') {
          const { doc, getDoc } = this.clientSdk;
          trSnap = await getDoc(doc(this.clientDb, 'transactions', invClean));
        }
        if (trSnap && (trSnap.exists || (typeof trSnap.exists === 'function' && trSnap.exists()))) {
          const trData = trSnap.data();
          effectiveNominal = Number(trData.grandTotal || 0);
          if (effectiveNominal > 0 && payAmount > 0) {
            willBeLunas = payAmount >= (effectiveNominal - 1.0);
            remainingAfter = willBeLunas ? 0 : Math.max(0, effectiveNominal - payAmount);
          }
        }
      }

      // 2. Update transactions collection
      const updateData = {
        statusTransfer: willBeLunas ? 'PAID' : 'PARTIAL',
        transferDate: transferDate,
        transferReceiptUrl: paymentData.imageUrl || null,
        transferBankDetails: {
          bank: paymentData.bank || '',
          amount: payAmount,
          berita: paymentData.berita || '',
          refNo: paymentData.refNo || '',
          senderName: paymentData.senderName || '',
          transferDate: transferDate.toISOString(),
          settledAt: new Date().toISOString(),
          settleSource: 'WA_GATEWAY_AUTO_SETTLE',
          isPartial: !willBeLunas,
          remaining: remainingAfter,
          totalPaid: newPaidAmount,
          totalTagihan: effectiveNominal
        }
      };

      if (this.mode === 'admin') {
        const cleanRefSave = (paymentData.refNo || '').replace(/[^A-Za-z0-9]/g, '').toUpperCase();
        if (cleanRefSave.length >= 10) {
          updateData.usedProofRefs = this.admin.firestore.FieldValue.arrayUnion(cleanRefSave);
        }
        if (paymentData.proofDHash) {
          updateData.usedProofHashes = this.admin.firestore.FieldValue.arrayUnion(paymentData.proofDHash);
        }
        const docRef = this.db.collection('transactions').doc(invClean);
        const docSnap = await docRef.get();
        if (docSnap.exists) {
          await docRef.update(updateData);
        } else {
          console.warn(`[AUTO-SETTLE WARN] Faktur #${invClean} tidak ada di transactions. Melewati update dokumen.`);
        }
      } else if (this.mode === 'client') {
        const { doc, getDoc, updateDoc } = this.clientSdk;
        const docRef = doc(this.clientDb, 'transactions', invClean);
        const docSnap = await getDoc(docRef);
        if (docSnap.exists()) {
          await updateDoc(docRef, updateData);
        } else {
          console.warn(`[AUTO-SETTLE WARN] Faktur #${invClean} tidak ada di transactions. Melewati update dokumen.`);
        }
      }

      const statusLog = willBeLunas ? 'LUNAS PENUH' : `CICILAN (Sisa: Rp ${remainingAfter.toLocaleString('id-ID')})`;
      console.log(`[AUTO-SETTLE SUCCESS] 🎉 Faktur #${invClean} BERHASIL DIPROSES! Status: ${statusLog}`);
      return {
        success: true,
        isLunas: willBeLunas,
        remaining: remainingAfter,
        paidAmount: newPaidAmount,
        totalTagihan: effectiveNominal
      };
    } catch (err) {
      console.error(`[AUTO-SETTLE ERROR] Gagal memproses Faktur #${invClean}:`, err.message);
      return { success: false, error: err.message };
    }
  }

  async getNextInvoiceNo() {
    try {
      if (this.mode === 'admin') {
        const counterRef = this.db.collection('counters').doc('transactions');
        return await this.db.runTransaction(async (transaction) => {
          const snap = await transaction.get(counterRef);
          let currentNo = 180;
          if (snap.exists) {
            currentNo = snap.data().lastInvoiceNo || currentNo;
          }
          const nextNo = currentNo + 1;
          transaction.set(counterRef, { lastInvoiceNo: nextNo }, { merge: true });
          return String(nextNo);
        });
      } else if (this.mode === 'client') {
        const { doc, getDoc, setDoc } = this.clientSdk;
        const counterRef = doc(this.clientDb, 'counters', 'transactions');
        const snap = await getDoc(counterRef);
        let currentNo = 180;
        if (snap.exists && (typeof snap.exists === 'function' ? snap.exists() : true)) {
          currentNo = snap.data()?.lastInvoiceNo || currentNo;
        }
        const nextNo = currentNo + 1;
        await setDoc(counterRef, { lastInvoiceNo: nextNo }, { merge: true });
        return String(nextNo);
      }
    } catch (e) {
      console.error('[FIREBASE GET NEXT INVOICE ERROR]', e.message);
      return String(Date.now() % 1000000);
    }
  }

  async saveTransaction(invoiceNo, transactionData) {
    const invStr = String(invoiceNo);
    if (this.mode === 'admin') {
      await this.db.collection('transactions').doc(invStr).set(transactionData);
    } else if (this.mode === 'client') {
      const { doc, setDoc } = this.clientSdk;
      await setDoc(doc(this.clientDb, 'transactions', invStr), transactionData);
    }
  }

  async getChatDocument(chatDocId) {
    if (!chatDocId) return null;
    try {
      if (this.mode === 'admin' && this.db) {
        const doc = await this.db.collection('incoming_po_chats').doc(chatDocId).get();
        return doc.exists ? { id: doc.id, ...doc.data() } : null;
      } else if (this.mode === 'client' && this.clientDb) {
        const { doc: docRef, getDoc } = this.clientSdk;
        const snap = await getDoc(docRef(this.clientDb, 'incoming_po_chats', chatDocId));
        return snap.exists() ? { id: snap.id, ...snap.data() } : null;
      }
    } catch (e) {
      console.warn('[FIREBASE] getChatDocument error:', e.message);
    }
    return null;
  }

  async getCustomerProductMemory(customerId, customerName, aliasName) {
    try {
      const cleanCustId = (customerId || '').trim();
      const cleanCust = (customerName || '').trim().toLowerCase();
      const cleanAlias = (aliasName || '').trim().toLowerCase();

      if (this.mode === 'admin' && this.db) {
        // 1. Cek by customerId langsung
        if (cleanCustId) {
          const memDoc = await this.db.collection('customer_product_memory').doc(cleanCustId).get();
          if (memDoc.exists && memDoc.data().products) {
            return memDoc.data().products;
          }
          // Cek semua doc kalau ID field cocok
          const memSnap = await this.db.collection('customer_product_memory').get();
          for (const d of memSnap.docs) {
            const mData = d.data();
            const mCustId = (mData.customerId || '').toString().toLowerCase().trim();
            if (mCustId === cleanCustId.toLowerCase() || mCustId.replace(/g/g, '') === cleanCustId.toLowerCase().replace(/g/g, '')) {
              if (mData.products) return mData.products;
            }
          }
        } else {
          // Unregistered customer: cek by name/alias exact match
          if (cleanAlias.length >= 3 || cleanCust.length >= 3) {
            const memSnap = await this.db.collection('customer_product_memory').get();
            for (const d of memSnap.docs) {
              const mData = d.data();
              const mName = (mData.customerName || '').toString().trim().toLowerCase();
              const mAlias = (mData.aliasName || '').toString().trim().toLowerCase();
              if ((cleanAlias.length >= 3 && mAlias && cleanAlias === mAlias) ||
                  (cleanCust.length >= 3 && mName && cleanCust === mName)) {
                if (mData.products) return mData.products;
              }
            }
          }
        }
      }
    } catch (e) {
      console.warn('[FIREBASE] getCustomerProductMemory error:', e.message);
    }
    return [];
  }

  async getLastCustomerProductPricing(customerName, productId, customerId, productName) {
    try {
      const cleanCustId = (customerId || '').trim();
      const cleanCust = (customerName || '').trim().toLowerCase();
      const cleanProdId = (productId || '').trim().toLowerCase();
      const cleanProdName = (productName || '').trim().toLowerCase();

      if (this.mode === 'admin' && this.db) {
        const snap = await this.db.collection('transactions')
          .orderBy('createdAt', 'desc')
          .limit(350)
          .get();

        for (const doc of snap.docs) {
          const data = doc.data();
          const docCustId = (data.customerId || '').toString().trim().toLowerCase();
          const cName = (data.customerName || '').toString().trim().toLowerCase();
          const cAlias = (data.aliasName || '').toString().trim().toLowerCase();

          let matchCust = false;
          if (cleanCustId) {
            if (docCustId) {
              matchCust = (docCustId === cleanCustId.toLowerCase() || docCustId.replace(/g/g, '') === cleanCustId.toLowerCase().replace(/g/g, ''));
            } else if (cleanCust.length >= 4 && cName && (cName === cleanCust || cAlias === cleanCust)) {
              matchCust = true;
            }
          } else {
            if (cleanCust.length >= 3 && cName && cName === cleanCust) matchCust = true;
            else if (cleanCust.length >= 3 && cAlias && cAlias === cleanCust) matchCust = true;
          }

          if (matchCust) {
            const itemsRaw = data.items || [];
            for (const itemMap of itemsRaw) {
              if (!itemMap || typeof itemMap !== 'object') continue;
              const pId = (itemMap.productId || '').toString().trim().toLowerCase();
              const pName = (itemMap.productName || '').toString().trim().toLowerCase();
              const itemPrice = Number(itemMap.price) || 0;
              const isBonus = itemMap.isBonus === true || pName.includes('(bonus)');
              if (itemPrice <= 0 || isBonus) continue;

              let matchProd = false;
              if (cleanProdId && pId === cleanProdId) {
                matchProd = true;
              } else if (cleanProdName) {
                if (pName === cleanProdName || pName.startsWith(cleanProdName) || cleanProdName.startsWith(pName)) {
                  matchProd = true;
                } else {
                  // Variant family normalization
                  const pNorm = pName.replace(/[^a-z0-9]/g, '').replace(/24s/g, '24').replace(/13s/g, '13').replace(/7s/g, '7');
                  const targetNorm = cleanProdName.replace(/[^a-z0-9]/g, '').replace(/24s/g, '24').replace(/13s/g, '13').replace(/7s/g, '7');
                  if (pNorm && pNorm === targetNorm) matchProd = true;
                }
              }

              if (matchProd) {
                return {
                  price: itemPrice,
                  discountPercent: Number(itemMap.discountPercent) || 0,
                  discountAmount: Number(itemMap.discountAmount) || 0,
                  invoiceNo: data.invoiceNo || '',
                  productName: itemMap.productName || '',
                };
              }
            }
          }
        }
      }
    } catch (e) {
      console.warn('[FIREBASE] getLastCustomerProductPricing error:', e.message);
    }
    return null;
  }

  async claimChatForAutoPo(chatDocId, leaseMs = 60000, { expectedFromStatus = null, extraFields = {} } = {}) {
    if (!chatDocId) return true;
    const toMillis = (v) => {
      if (!v) return 0;
      if (typeof v.toDate === 'function') return v.toDate().getTime();
      if (typeof v._seconds === 'number') return v._seconds * 1000;
      if (v instanceof Date) return v.getTime();
      const parsed = Date.parse(v);
      return isNaN(parsed) ? 0 : parsed;
    };

    try {
      const claimUntil = new Date(Date.now() + leaseMs);
      if (this.mode === 'admin' && this.db) {
        const ref = this.db.collection('incoming_po_chats').doc(chatDocId);
        return await this.db.runTransaction(async (tx) => {
          const snap = await tx.get(ref);
          if (!snap.exists) return false;
          const d = snap.data() || {};
          const st = String(d.status || 'pending').toLowerCase();
          if (st === 'processed' || st === 'dismissed' || st === 'processing_termux') return false;
          if (expectedFromStatus && st !== String(expectedFromStatus).toLowerCase()) return false;
          const claimMs = toMillis(d.autoClaimUntil);
          if (claimMs > Date.now()) return false;

          tx.update(ref, {
            ...extraFields,
            status: 'processing_termux',
            autoClaimUntil: claimUntil,
          });
          return true;
        });
      } else if (this.mode === 'client' && this.clientDb) {
        const { doc, runTransaction, getDoc, updateDoc } = this.clientSdk;
        const ref = doc(this.clientDb, 'incoming_po_chats', chatDocId);
        if (typeof runTransaction === 'function') {
          return await runTransaction(this.clientDb, async (tx) => {
            const snap = await tx.get(ref);
            if (!snap.exists()) return false;
            const d = snap.data() || {};
            const st = String(d.status || 'pending').toLowerCase();
            if (st === 'processed' || st === 'dismissed' || st === 'processing_termux') return false;
            if (expectedFromStatus && st !== String(expectedFromStatus).toLowerCase()) return false;
            const claimMs = toMillis(d.autoClaimUntil);
            if (claimMs > Date.now()) return false;

            tx.update(ref, {
              ...extraFields,
              status: 'processing_termux',
              autoClaimUntil: claimUntil,
            });
            return true;
          });
        }
        const snap = await getDoc(ref);
        if (!snap.exists()) return false;
        const d = snap.data() || {};
        const st = String(d.status || 'pending').toLowerCase();
        if (st === 'processed' || st === 'dismissed' || st === 'processing_termux') return false;
        if (expectedFromStatus && st !== String(expectedFromStatus).toLowerCase()) return false;
        if (toMillis(d.autoClaimUntil) > Date.now()) return false;
        await updateDoc(ref, {
          ...extraFields,
          status: 'processing_termux',
          autoClaimUntil: claimUntil,
        });
        return true;
      }
    } catch (e) {
      console.warn('[CLAIM AUTO-PO WARN]', e.message);
      return false;
    }
    return false;
  }

  async releaseAutoPoClaim(chatDocId, fallbackStatus = 'pending') {
    if (!chatDocId) return;
    try {
      if (this.mode === 'admin' && this.db) {
        const ref = this.db.collection('incoming_po_chats').doc(chatDocId);
        await this.db.runTransaction(async (tx) => {
          const snap = await tx.get(ref);
          if (!snap.exists) return;
          const d = snap.data() || {};
          if (String(d.status || '').toLowerCase() === 'processing_termux') {
            tx.update(ref, { status: fallbackStatus, autoClaimUntil: null });
          }
        });
      } else if (this.mode === 'client' && this.clientDb) {
        const { doc, getDoc, updateDoc } = this.clientSdk;
        const ref = doc(this.clientDb, 'incoming_po_chats', chatDocId);
        const snap = await getDoc(ref);
        if (snap.exists() && String(snap.data()?.status || '').toLowerCase() === 'processing_termux') {
          await updateDoc(ref, { status: fallbackStatus, autoClaimUntil: null });
        }
      }
    } catch (e) {
      console.warn('[RELEASE AUTO-PO CLAIM WARN]', e.message);
    }
  }

  async markChatAsProcessed(chatDocId, invoiceNo, extraFields = {}) {
    if (!chatDocId) return;
    const invStr = String(invoiceNo);
    const updatePayload = {
      status: 'processed',
      createdInvoiceNo: invStr,
      createdTransactionId: invStr,
      processedAt: new Date(),
      autoClaimUntil: null,
      ...extraFields
    };
    try {
      if (this.mode === 'admin') {
        await this.db.collection('incoming_po_chats').doc(chatDocId).update(updatePayload);
        await this.db.collection('incoming_wa_orders').doc(chatDocId).set(updatePayload, { merge: true }).catch(() => {});
      } else if (this.mode === 'client') {
        const { doc, updateDoc, setDoc } = this.clientSdk;
        await updateDoc(doc(this.clientDb, 'incoming_po_chats', chatDocId), updatePayload);
        await setDoc(doc(this.clientDb, 'incoming_wa_orders', chatDocId), updatePayload, { merge: true }).catch(() => {});
      }
    } catch (e) {
      console.warn('[MARK CHAT PROCESSED ERROR]', e.message);
    }
  }

  async findRecentDuplicateTransaction(customerId, customerName, items, windowHours = 24) {
    try {
      if (!Array.isArray(items) || items.length === 0) return null;
      const cleanCustId = (customerId || '').trim().toLowerCase();
      const cleanCust = (customerName || '').trim().toLowerCase();
      const now = Date.now();
      const maxAgeMs = windowHours * 60 * 60 * 1000;

      let snap = null;
      if (this.mode === 'admin' && this.db) {
        snap = await this.db.collection('transactions')
          .orderBy('createdAt', 'desc')
          .limit(100)
          .get();
      } else if (this.mode === 'client' && this.clientDb) {
        const { collection, getDocs, query, orderBy, limit } = this.clientSdk;
        snap = await getDocs(query(collection(this.clientDb, 'transactions'), orderBy('createdAt', 'desc'), limit(100)));
      }

      if (!snap || snap.empty) return null;

      // Filter item inti (non-bonus) dari pesanan baru
      const coreNewItems = items.filter(it => !it.isBonus);
      if (coreNewItems.length === 0) return null;

      for (const docSnap of snap.docs) {
        const trData = docSnap.data();
        let trCreatedAt = 0;
        if (trData.createdAt) {
          if (typeof trData.createdAt.toDate === 'function') trCreatedAt = trData.createdAt.toDate().getTime();
          else if (trData.createdAt._seconds) trCreatedAt = trData.createdAt._seconds * 1000;
          else trCreatedAt = new Date(trData.createdAt).getTime();
        } else if (trData.date) {
          if (typeof trData.date.toDate === 'function') trCreatedAt = trData.date.toDate().getTime();
          else if (trData.date._seconds) trCreatedAt = trData.date._seconds * 1000;
          else trCreatedAt = new Date(trData.date).getTime();
        }

        if (!trCreatedAt || isNaN(trCreatedAt)) continue;
        const ageMs = now - trCreatedAt;
        if (ageMs > maxAgeMs || ageMs < -60000) continue; // di luar rentang waktu windowHours

        // Cek kecocokan customer
        const docCustId = (trData.customerId || '').toString().trim().toLowerCase();
        const cName = (trData.customerName || '').toString().trim().toLowerCase();
        const cAlias = (trData.aliasName || '').toString().trim().toLowerCase();

        let matchCust = false;
        if (cleanCustId && docCustId) {
          matchCust = (docCustId === cleanCustId || docCustId.replace(/g/g, '') === cleanCustId.replace(/g/g, ''));
        }
        if (!matchCust && cleanCust) {
          matchCust = (cName === cleanCust || cAlias === cleanCust || (cName && cleanCust.includes(cName)) || (cAlias && cleanCust.includes(cAlias)));
        }

        if (!matchCust) continue;

        // Bandingkan item barang dan kuantiti
        const trItems = (trData.items || []).filter(it => !it.isBonus);
        if (trItems.length !== coreNewItems.length) continue;

        let allItemsMatch = true;
        for (const newItem of coreNewItems) {
          const nPId = (newItem.productId || '').trim().toLowerCase();
          const nPName = (newItem.productName || '').trim().toLowerCase();
          const nQty = Number(newItem.qty) || 0;

          const matchedExisting = trItems.find(ex => {
            const exPId = (ex.productId || '').trim().toLowerCase();
            const exPName = (ex.productName || '').trim().toLowerCase();
            const exQty = Number(ex.qty) || 0;

            const isSameProduct = (nPId && exPId && nPId === exPId) || (nPName && exPName && nPName === exPName);
            return isSameProduct && exQty === nQty;
          });

          if (!matchedExisting) {
            allItemsMatch = false;
            break;
          }
        }

        if (allItemsMatch) {
          const diffHours = Math.max(0.1, (now - trCreatedAt) / (60 * 60 * 1000));
          return {
            invoiceNo: trData.invoiceNo || docSnap.id,
            createdAt: trCreatedAt,
            diffHours: Math.round(diffHours * 10) / 10,
            customerName: trData.customerName || trData.aliasName || customerName,
            grandTotal: trData.grandTotal || 0,
            items: trData.items
          };
        }
      }

      return null;
    } catch (err) {
      console.warn('[DEDUP CHECK ERROR]', err.message);
      return null;
    }
  }

  async markChatAsDuplicate(chatDocId, existingInvoiceNo, reason = 'Pesanan kembar identik dalam 24 jam') {
    if (!chatDocId) return;
    const invStr = String(existingInvoiceNo).replace(/\D/g, '');
    const updatePayload = {
      status: 'processed',
      createdInvoiceNo: invStr,
      createdTransactionId: invStr,
      isDuplicate: true,
      duplicateReason: reason,
      processedAt: new Date()
    };
    try {
      if (this.mode === 'admin') {
        await this.db.collection('incoming_po_chats').doc(chatDocId).update(updatePayload);
        await this.db.collection('incoming_wa_orders').doc(chatDocId).set(updatePayload, { merge: true }).catch(() => {});
      } else if (this.mode === 'client') {
        const { doc, updateDoc, setDoc } = this.clientSdk;
        await updateDoc(doc(this.clientDb, 'incoming_po_chats', chatDocId), updatePayload);
        await setDoc(doc(this.clientDb, 'incoming_wa_orders', chatDocId), updatePayload, { merge: true }).catch(() => {});
      }
    } catch (e) {
      console.warn('[MARK CHAT DUPLICATE ERROR]', e.message);
    }
  }

  async loadCustomerTransferProfiles() {
    try {
      await this.ensureAuthenticated();
      if (this.mode === 'admin' && this.db) {
        const snap = await this.db.collection('customer_transfer_profiles').get();
        snap.forEach(doc => {
          const d = doc.data();
          const key = (d.customerId || d.customerName || doc.id).toUpperCase().trim();
          this.customerProfiles.set(key, { id: doc.id, ...d });
          if (d.customerName) {
            this.customerProfiles.set(d.customerName.toUpperCase().trim(), { id: doc.id, ...d });
          }
        });
        console.log(`[ONNX PROFILES] 🧠 Memuat ${snap.size} profil visual bukti transfer customer.`);
      }
    } catch (e) {
      console.warn('[ONNX PROFILES LOAD WARN]', e.message);
    }
  }

  async learnCustomerTransferProof({ customerId, customerName, embedding, bankHint = '', keywords = [], imageUrl = '', invoiceNo = '' }) {
    if (!embedding || (!customerId && !customerName)) return;
    try {
      await this.ensureAuthenticated();
      const docKey = String(customerId || customerName).replace(/[^\w\-]/g, '_').toUpperCase();
      const existing = this.customerProfiles.get(docKey) || this.customerProfiles.get((customerName || '').toUpperCase().trim());
      const prototypes = onnxMatcher.mergePrototype(existing?.prototypes || [], embedding, { bankHint, keywords });
      const totalPhotosLearned = Number(existing?.totalPhotosLearned || 0) + 1;
      const sampleProofs = Array.isArray(existing?.sampleProofs) ? [...existing.sampleProofs] : [];
      if (imageUrl && !sampleProofs.some(sp => sp.url === imageUrl)) {
        sampleProofs.unshift({ url: imageUrl, invoiceNo: String(invoiceNo || '') });
        if (sampleProofs.length > 8) sampleProofs.pop();
      }
      const payload = {
        customerId: customerId || '',
        customerName: (customerName || '').toUpperCase().trim(),
        totalPhotosLearned,
        prototypes,
        sampleProofs,
        updatedAt: new Date(),
      };
      if (this.mode === 'admin' && this.db) {
        await this.db.collection('customer_transfer_profiles').doc(docKey).set(payload, { merge: true });
      }
      this.customerProfiles.set(docKey, { id: docKey, ...payload });
      if (payload.customerName) {
        this.customerProfiles.set(payload.customerName, { id: docKey, ...payload });
      }
    } catch (e) {
      console.warn('[ONNX LEARN WARN]', e.message);
    }
  }

  async learnFromStorageUrl({ customerId = '', customerName = '', imageUrl = '', invoiceNo = '', bankHint = '' }) {
    if (!imageUrl || (!customerId && !customerName)) return;
    try {
      const buf = await this._downloadStorageImageBuffer(imageUrl);
      if (!buf) return;
      const res = await onnxMatcher.extractVisualFeatures(buf);
      if (!res?.embedding) return;
      await this.learnCustomerTransferProof({
        customerId,
        customerName,
        embedding: res.embedding,
        bankHint,
        imageUrl,
        invoiceNo,
      });
      console.log(`[ONNX LEARN MANUAL] 🧠 Foto Faktur #${invoiceNo} dipelajari ke profil "${customerName}".`);
    } catch (e) {
      console.warn('[ONNX LEARN URL WARN]', e.message);
    }
  }

  async _downloadStorageImageBuffer(url) {
    if (!url || typeof url !== 'string') return null;
    const m = url.match(/\/o\/([^?]+)/);
    if (m && m[1] && this.mode === 'admin' && this.admin) {
      try {
        const filePath = decodeURIComponent(m[1]);
        const [buf] = await this.admin.storage().bucket().file(filePath).download();
        return buf;
      } catch (_) {}
    }
    try {
      const res = await fetch(url);
      if (!res.ok) return null;
      const arr = await res.arrayBuffer();
      return Buffer.from(arr);
    } catch (_) {
      return null;
    }
  }

  async trainProfilesFromLedger(onProgress) {
    if (this.mode !== 'admin' || !this.db) {
      throw new Error('Training hanya didukung pada mode Admin SDK');
    }
    await this.ensureAuthenticated();

    const collectUrls = (val, out) => {
      if (!val) return;
      if (typeof val === 'string' && (val.includes('firebasestorage.googleapis.com') || val.includes('payment_receipts/') || val.includes('receipts/'))) {
        out.add(val);
      } else if (Array.isArray(val)) {
        val.forEach(v => collectUrls(v, out));
      } else if (typeof val === 'object') {
        Object.values(val).forEach(v => collectUrls(v, out));
      }
    };

    const jobs = [];
    const trSnap = await this.db.collection('transactions').get();
    trSnap.forEach(doc => {
      const d = doc.data();
      const urls = new Set();
      collectUrls(d.transferReceiptUrl, urls);
      collectUrls(d.proofImageUrl, urls);
      collectUrls(d.proofImages, urls);
      collectUrls(d.payments, urls);
      collectUrls(d.paymentHistory, urls);
      const custName = (d.aliasName || d.customerName || '').trim();
      const custId = (d.customerId || '').trim();
      const invNo = String(d.invoiceNo || doc.id || '').replace(/\D/g, '');
      if (custName && urls.size > 0) {
        urls.forEach(url => jobs.push({ customerId: custId, customerName: custName, invoiceNo: invNo, url }));
      }
    });

    const recSnap = await this.db.collection('receivables').get();
    recSnap.forEach(doc => {
      const d = doc.data();
      const urls = new Set();
      collectUrls(d.latestReceiptUrl, urls);
      collectUrls(d.transferReceiptUrl, urls);
      collectUrls(d.proofImageUrl, urls);
      collectUrls(d.proofImages, urls);
      collectUrls(d.payments, urls);
      const custName = (d.toko || d.customerName || '').trim();
      const custId = (d.customerId || '').trim();
      const invNo = String(d.noInvoice || d.invoiceNo || '').replace(/\D/g, '');
      if (custName && urls.size > 0) {
        urls.forEach(url => {
          if (!jobs.some(j => j.url === url)) {
            jobs.push({ customerId: custId, customerName: custName, invoiceNo: invNo, url });
          }
        });
      }
    });

    let done = 0;
    let learned = 0;
    const total = jobs.length;
    if (onProgress) await onProgress({ status: 'running', done: 0, total, learned: 0 });

    // Reset in-memory & start clean aggregation per customer
    const grouped = new Map();
    for (const job of jobs) {
      done++;
      try {
        const buf = await this._downloadStorageImageBuffer(job.url);
        if (buf) {
          const { embedding } = await onnxMatcher.extractVisualFeatures(buf);
          const docKey = String(job.customerId || job.customerName).replace(/[^\w\-]/g, '_').toUpperCase();
          const prev = grouped.get(docKey) || {
            customerId: job.customerId || '',
            customerName: job.customerName.toUpperCase(),
            totalPhotosLearned: 0,
            prototypes: [],
            sampleProofs: [],
          };
          prev.prototypes = onnxMatcher.mergePrototype(prev.prototypes, embedding, {});
          prev.totalPhotosLearned++;
          if (prev.sampleProofs.length < 8 && !prev.sampleProofs.some(sp => sp.url === job.url)) {
            prev.sampleProofs.push({ url: job.url, invoiceNo: job.invoiceNo || '' });
          }
          grouped.set(docKey, prev);
          learned++;
        }
      } catch (e) {
        console.warn(`[ONNX TRAIN WARN] ${job.customerName}: ${e.message}`);
      }
      if (onProgress && (done % 3 === 0 || done === total)) {
        await onProgress({ status: 'running', done, total, learned });
      }
    }

    for (const [docKey, payload] of grouped.entries()) {
      await this.db.collection('customer_transfer_profiles').doc(docKey).set({
        ...payload,
        updatedAt: new Date(),
      }, { merge: true });
      this.customerProfiles.set(docKey, { id: docKey, ...payload });
      this.customerProfiles.set(payload.customerName, { id: docKey, ...payload });
    }

    if (onProgress) await onProgress({ status: 'done', done, total, learned, customers: grouped.size });
    return { total, learned, customers: grouped.size };
  }
}

module.exports = new FirebaseAdapter();
