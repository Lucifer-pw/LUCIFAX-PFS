// Content script running on Odoo ERP (http://erp.fivafood.co.id:8069)
console.log('[Lucifax-Odoo] L.O.R.A (Lucifax Odoo Robotic Assistant) loaded on Odoo ERP');

(function() {
  let currentPayload = null;

  // 1. Create floating UI widget
  function createFloatingWidget() {
    if (document.getElementById('lucifax-odoo-widget')) return;

    const widget = document.createElement('div');
    widget.id = 'lucifax-odoo-widget';
    widget.style.cssText = `
      position: fixed;
      top: 65px;
      right: 20px;
      width: 330px;
      background: #0F172A;
      color: #F8FAFC;
      border: 1.5px solid #38BDF8;
      border-radius: 12px;
      box-shadow: 0 10px 25px -5px rgba(0, 0, 0, 0.6), 0 8px 10px -6px rgba(0, 0, 0, 0.4);
      z-index: 999999;
      font-family: system-ui, -apple-system, sans-serif;
      font-size: 12px;
      overflow: hidden;
      transition: all 0.2s ease;
    `;

    widget.innerHTML = `
      <div id="lucifax-header" style="
        background: linear-gradient(135deg, #1E293B, #0F172A);
        padding: 10px 14px;
        display: flex;
        align-items: center;
        justify-content: space-between;
        border-bottom: 1px solid #334155;
        cursor: move;
        user-select: none;
      ">
        <div style="display: flex; align-items: center; gap: 8px;">
          <span style="font-size: 18px; line-height: 1;">⚡</span>
          <div style="display: flex; flex-direction: column; line-height: 1.2;">
            <strong style="color: #38BDF8; font-size: 13.5px; font-weight: 800; letter-spacing: 0.5px;">L.O.R.A</strong>
            <span style="color: #94A3B8; font-size: 9.5px; font-weight: normal; margin-top: 1px;">(Lucifax Odoo Robotic Assistant) v.1.2.17</span>
          </div>
        </div>
        <div style="display: flex; gap: 6px;">
          <button id="lucifax-toggle-btn" style="
            background: #334155;
            border: none;
            color: #94A3B8;
            border-radius: 4px;
            width: 22px;
            height: 22px;
            cursor: pointer;
            font-weight: bold;
          ">−</button>
        </div>
      </div>

      <div id="lucifax-body" style="padding: 12px;">
        <div id="lucifax-invoice-box" style="
          background: #1E293B;
          border: 1px solid #334155;
          border-radius: 8px;
          padding: 8px 10px;
          margin-bottom: 8px;
          transition: all 0.35s ease;
        ">
          <div id="lucifax-invoice-status" style="color: #94A3B8; font-size: 11px; line-height: 1.4;">
            Belum ada transaksi dipilih.<br/>
            Klik <b>[Siapkan ke Odoo]</b> di Lucifax PFS.
          </div>
        </div>

        <div id="lucifax-paste-section" style="margin-bottom: 10px;">
          <input id="lucifax-paste-input" type="text" placeholder="📋 Klik di sini lalu tekan Ctrl+V" style="
            width: 100%;
            box-sizing: border-box;
            padding: 7px 10px;
            background: #020617;
            border: 1.5px dashed #38BDF8;
            border-radius: 6px;
            color: #F8FAFC;
            font-size: 11px;
            outline: none;
            text-align: center;
            cursor: pointer;
          " />
        </div>

        <div style="display: flex; flex-direction: column; gap: 8px;">
          <button id="btn-fill-pt-po" style="
            background: #0284C7;
            color: #FFFFFF;
            border: none;
            padding: 9px 12px;
            border-radius: 6px;
            font-weight: bold;
            font-size: 12px;
            cursor: pointer;
            display: flex;
            align-items: center;
            justify-content: center;
            gap: 6px;
            box-shadow: 0 2px 4px rgba(0,0,0,0.2);
          ">
            <span>⚡</span> Auto-Fill PT PO (Purchase)
          </button>

          <button id="btn-fill-pt-so" style="
            background: #D97706;
            color: #FFFFFF;
            border: none;
            padding: 9px 12px;
            border-radius: 6px;
            font-weight: bold;
            font-size: 12px;
            cursor: pointer;
            display: flex;
            align-items: center;
            justify-content: center;
            gap: 6px;
            box-shadow: 0 2px 4px rgba(0,0,0,0.2);
          ">
            <span>⚡</span> Auto-Fill PT SO (Sales PT)
          </button>

          <button id="btn-fill-cv-so" style="
            background: #10B981;
            color: #FFFFFF;
            border: none;
            padding: 9px 12px;
            border-radius: 6px;
            font-weight: bold;
            font-size: 12px;
            cursor: pointer;
            display: flex;
            align-items: center;
            justify-content: center;
            gap: 6px;
            box-shadow: 0 2px 4px rgba(0,0,0,0.2);
          ">
            <span>⚡</span> Auto-Fill CV SO (Sales CV)
          </button>
        </div>

        <div style="margin-top: 10px; background: #0F172A; border: 1px solid #334155; border-radius: 6px; padding: 6px 8px;">
          <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 4px;">
            <span style="font-size: 10px; color: #94A3B8; font-weight: bold;">Kecepatan / Pacing:</span>
            <span id="lucifax-speed-badge" style="font-size: 10px; color: #38BDF8; font-weight: bold;">🛡️ Mode Aman</span>
          </div>
          <select id="lucifax-speed-select" style="
            width: 100%;
            background: #1E293B;
            color: #F8FAFC;
            border: 1px solid #475569;
            border-radius: 4px;
            padding: 4px 6px;
            font-size: 11px;
            outline: none;
            cursor: pointer;
          ">
            <option value="safe" selected>🛡️ Mode Aman / Jaringan Lambat (Rekomendasi)</option>
            <option value="ultra_safe">🐢 Mode Sangat Santai (Extra Verifikasi)</option>
            <option value="fast">⚡ Mode Cepat (Jaringan Cepat)</option>
          </select>
          <label style="display: flex; align-items: center; gap: 6px; margin-top: 6px; padding-top: 5px; border-top: 1px solid #1E293B; cursor: pointer; user-select: none;">
            <input id="lucifax-autosave-ptpo" type="checkbox" checked style="margin: 0; accent-color: #10B981; cursor: pointer;" />
            <span style="font-size: 10.5px; color: #E2E8F0;">Auto-Save <b>PT PO</b> jika 100% Cocok</span>
          </label>
        </div>

        <div style="margin-top: 10px; display: flex; justify-content: space-between; align-items: center; gap: 6px;">
          <button id="btn-paste-clipboard" style="
            background: #1E293B;
            border: 1px solid #38BDF8;
            color: #38BDF8;
            border-radius: 4px;
            padding: 5px 9px;
            font-size: 11px;
            font-weight: bold;
            cursor: pointer;
          ">📋 Ambil / Tempel (Ctrl+V)</button>

          <button id="btn-cancel-autofill" style="
            display: none;
            background: #7F1D1D;
            border: 1px solid #F87171;
            color: #FECACA;
            border-radius: 4px;
            padding: 5px 9px;
            font-size: 11px;
            font-weight: bold;
            cursor: pointer;
          ">⏹ Batalkan</button>
          
          <span id="lucifax-mode-label" style="font-size: 9.5px; color: #64748B;">PT PO: Auto | SO: Draft</span>
        </div>

        <div id="lucifax-log" style="
          margin-top: 10px;
          padding: 6px 8px;
          background: #020617;
          border-radius: 4px;
          font-family: monospace;
          font-size: 10.5px;
          color: #38BDF8;
          max-height: 80px;
          overflow-y: auto;
          display: none;
        "></div>
      </div>
    `;

    document.body.appendChild(widget);

    // Make widget draggable
    const header = document.getElementById('lucifax-header');
    let isDragging = false;
    let offsetX, offsetY;

    header.addEventListener('mousedown', (e) => {
      isDragging = true;
      offsetX = e.clientX - widget.getBoundingClientRect().left;
      offsetY = e.clientY - widget.getBoundingClientRect().top;
    });

    document.addEventListener('mousemove', (e) => {
      if (isDragging) {
        widget.style.left = `${e.clientX - offsetX}px`;
        widget.style.top = `${e.clientY - offsetY}px`;
        widget.style.right = 'auto';
      }
    });

    document.addEventListener('mouseup', () => {
      isDragging = false;
    });

    // Toggle minimize
    const toggleBtn = document.getElementById('lucifax-toggle-btn');
    const body = document.getElementById('lucifax-body');
    let isMinimized = false;

    toggleBtn.addEventListener('click', () => {
      isMinimized = !isMinimized;
      body.style.display = isMinimized ? 'none' : 'block';
      toggleBtn.innerText = isMinimized ? '+' : '−';
      widget.style.width = isMinimized ? '220px' : '330px';
    });

    // Button & input event listeners
    document.getElementById('btn-fill-pt-po').addEventListener('click', () => runAutoFill('PT_PO'));
    document.getElementById('btn-fill-pt-so').addEventListener('click', () => runAutoFill('PT_SO'));
    document.getElementById('btn-fill-cv-so').addEventListener('click', () => runAutoFill('CV_SO'));
    document.getElementById('btn-paste-clipboard').addEventListener('click', () => pasteFromClipboard(true));
    document.getElementById('btn-cancel-autofill').addEventListener('click', () => {
      cancelRequested = true;
      logMessage('⏹ Membatalkan proses pengisian sesuai permintaan...', false, true);
    });

    const pasteInput = document.getElementById('lucifax-paste-input');
    if (pasteInput) {
      pasteInput.addEventListener('focus', () => pasteInput.select());
      pasteInput.addEventListener('paste', (e) => {
        const text = (e.clipboardData || window.clipboardData)?.getData('text');
        if (text && applyPayloadText(text, true)) {
          pasteInput.value = '';
          pasteInput.blur();
        }
      });
      pasteInput.addEventListener('input', () => {
        const text = pasteInput.value;
        if (text && applyPayloadText(text, true)) {
          pasteInput.value = '';
          pasteInput.blur();
        }
      });
    }

    const speedSelect = document.getElementById('lucifax-speed-select');
    const speedBadge = document.getElementById('lucifax-speed-badge');
    if (speedSelect && speedBadge) {
      speedSelect.addEventListener('change', () => {
        if (speedSelect.value === 'ultra_safe') speedBadge.innerText = '🐢 Sangat Santai';
        else if (speedSelect.value === 'fast') speedBadge.innerText = '⚡ Mode Cepat';
        else speedBadge.innerText = '🛡️ Mode Aman';
      });
    }

    const autoSaveCb = document.getElementById('lucifax-autosave-ptpo');
    if (autoSaveCb) {
      autoSaveCb.addEventListener('change', () => {
        autoSavePtPoEnabled = !!autoSaveCb.checked;
        updateModeLabel();
        safeSendMessage({ action: 'SET_AUTO_SAVE_PT_PO', enabled: autoSavePtPoEnabled });
      });
    }
  }

  // Helper log
  function logMessage(msg, isSuccess = false, isError = false) {
    const logBox = document.getElementById('lucifax-log');
    if (!logBox) return;
    logBox.style.display = 'block';
    logBox.style.color = isError ? '#F87171' : (isSuccess ? '#4ADE80' : '#38BDF8');
    logBox.innerHTML = `> ${msg}`;
    logBox.scrollTop = logBox.scrollHeight;
  }

  let isAutoFillRunning = false;
  let cancelRequested = false;
  let activeFormUrlSnapshot = '';
  let currentPtPoRef = null;
  let autoSavePtPoEnabled = true;
  let pendingCustomerRefToApply = null;

  function updateModeLabel() {
    const lbl = document.getElementById('lucifax-mode-label');
    if (lbl) {
      lbl.innerText = autoSavePtPoEnabled ? 'PT PO: Auto | SO: Draft' : 'Mode: Draft Only';
    }
  }

  function getMatchingPtPoRef() {
    if (!currentPtPoRef || !currentPayload || !currentPayload.invoiceNo) return '';
    if (String(currentPtPoRef.invoiceNo) !== String(currentPayload.invoiceNo)) return '';
    return (currentPtPoRef.fullReference || '').trim();
  }
  function setButtonsRunningState(running, activeMode = null) {
    isAutoFillRunning = running;
    if (!running) cancelRequested = false;
    const poBtn = document.getElementById('btn-fill-pt-po');
    const soBtn = document.getElementById('btn-fill-pt-so');
    const cvBtn = document.getElementById('btn-fill-cv-so');
    const pasteBtn = document.getElementById('btn-paste-clipboard');
    const cancelBtn = document.getElementById('btn-cancel-autofill');

    if (poBtn) {
      poBtn.disabled = running;
      poBtn.style.opacity = running && activeMode !== 'PT_PO' ? '0.5' : '1';
      poBtn.style.cursor = running ? 'not-allowed' : 'pointer';
      poBtn.innerHTML = running && activeMode === 'PT_PO' ? '<span>⏳</span> Mengisi PT PO...' : '<span>⚡</span> Auto-Fill PT PO (Purchase)';
    }
    if (soBtn) {
      soBtn.disabled = running;
      soBtn.style.opacity = running && activeMode !== 'PT_SO' ? '0.5' : '1';
      soBtn.style.cursor = running ? 'not-allowed' : 'pointer';
      soBtn.innerHTML = running && activeMode === 'PT_SO' ? '<span>⏳</span> Mengisi PT SO...' : '<span>⚡</span> Auto-Fill PT SO (Sales PT)';
    }
    if (cvBtn) {
      cvBtn.disabled = running;
      cvBtn.style.opacity = running && activeMode !== 'CV_SO' ? '0.5' : '1';
      cvBtn.style.cursor = running ? 'not-allowed' : 'pointer';
      cvBtn.innerHTML = running && activeMode === 'CV_SO' ? '<span>⏳</span> Mengisi CV SO...' : '<span>⚡</span> Auto-Fill CV SO (Sales CV)';
    }
    if (pasteBtn) {
      pasteBtn.style.display = running ? 'none' : 'inline-block';
      pasteBtn.disabled = running;
    }
    if (cancelBtn) {
      cancelBtn.style.display = running ? 'inline-block' : 'none';
    }
  }

  function getOdooFormSignature() {
    const h = (window.location.hash || '').split('&').filter(p => p.startsWith('model=') || p.startsWith('view_type=') || p.startsWith('id=')).join('&');
    return `${window.location.pathname}#${h}`;
  }

  function hasFatalOdooErrorDialog() {
    const dialogs = Array.from(document.querySelectorAll('.modal, .modal-dialog, .o_error_dialog, [role="dialog"]'));
    for (const d of dialogs) {
      const rect = d.getBoundingClientRect();
      if (rect.width === 0 || rect.height === 0 || d.style.display === 'none') continue;
      const txt = (d.innerText || '').toLowerCase();
      if (txt.includes('session expired') || txt.includes('sesi telah berakhir') ||
          txt.includes('odoo server error') || txt.includes('xmlhttprequesterror') ||
          txt.includes('traceback') || txt.includes('internal server error')) {
        return txt.includes('session') || txt.includes('sesi')
          ? 'Sesi login Odoo habis (Session Expired). Silakan refresh halaman lalu login ulang.'
          : 'Terjadi Odoo Server Error. Tutup dialog error / refresh halaman lalu coba lagi.';
      }
    }
    return null;
  }

  function throwIfAbortedOrNavigated() {
    if (cancelRequested) {
      throw new Error('Proses dibatalkan oleh pengguna.');
    }
    if (activeFormUrlSnapshot && getOdooFormSignature() !== activeFormUrlSnapshot) {
      throw new Error('Halaman Odoo berpindah menu / form berubah. Proses dihentikan aman.');
    }
    const fatalErr = hasFatalOdooErrorDialog();
    if (fatalErr) {
      throw new Error(fatalErr);
    }
  }

  function isConnectionLostState() {
    if (typeof navigator !== 'undefined' && navigator.onLine === false) return true;
    const notices = Array.from(document.querySelectorAll('.o_notification, .o_notification_manager .toast, .alert, .o_connection_lost'));
    for (const n of notices) {
      const rect = n.getBoundingClientRect();
      if (rect.width === 0 || rect.height === 0) continue;
      const t = (n.innerText || '').toLowerCase();
      if (t.includes('connection lost') || t.includes('trying to reconnect') || t.includes('koneksi terputus') || t.includes('menghubungkan kembali')) {
        return true;
      }
    }
    return isOdooLoading();
  }

  // Safely set input value across Odoo widgets without failing when OS focus moves
  function setInputValueSafely(input, text, triggerAutocomplete = true) {
    if (!input) return;
    if (document.hasFocus()) {
      try {
        input.focus();
        input.select();
        document.execCommand('selectAll', false, null);
        document.execCommand('delete', false, null);
        document.execCommand('insertText', false, text);
      } catch (_) {}
    }
    try {
      const proto = input.tagName === 'TEXTAREA' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
      if (setter) setter.call(input, text);
      else input.value = text;
    } catch (_) {
      input.value = text;
    }
    try {
      input.dispatchEvent(new InputEvent('input', { bubbles: true, data: text, inputType: 'insertText' }));
    } catch (_) {
      input.dispatchEvent(new Event('input', { bubbles: true }));
    }
    input.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true }));
    input.dispatchEvent(new KeyboardEvent('keyup', { key: 'h', bubbles: true }));
    if (triggerAutocomplete) {
      try {
        if (window.jQuery && typeof window.jQuery(input).autocomplete === 'function') {
          window.jQuery(input).autocomplete('search', text);
        }
      } catch (_) {}
    }
  }

  // Update UI with payload info
  function updateInvoiceBox(payload, isNewData = false) {
    const isDifferentInvoice = payload && (!currentPayload || currentPayload.invoiceNo !== payload.invoiceNo);
    if (isDifferentInvoice && currentPtPoRef && String(currentPtPoRef.invoiceNo) !== String(payload.invoiceNo)) {
      currentPtPoRef = null;
    }
    currentPayload = payload;
    const box = document.getElementById('lucifax-invoice-status');
    const invoiceBox = document.getElementById('lucifax-invoice-box');
    const pasteInput = document.getElementById('lucifax-paste-input');
    if (!box) return;

    if (payload && payload.invoiceNo) {
      const allItems = payload.items || [];
      const bonusItems = allItems.filter(it => it.isBonus === true || (it.productName && it.productName.toUpperCase().includes('(BONUS)')) || (it.priceUnit === 0 && (it.pricePoSo === 0 || !it.pricePoSo) && it.subtotal === 0));
      const billableCount = allItems.length - bonusItems.length;
      const bonusBadge = bonusItems.length > 0 ? ` <span style="color: #FBBF24; font-size: 10px;">(${bonusItems.length} Bonus Di-skip)</span>` : '';

      const now = new Date();
      const timeStr = `${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}:${String(now.getSeconds()).padStart(2, '0')} WIB`;
      const matchedPoRef = getMatchingPtPoRef();
      const poRefBanner = matchedPoRef
        ? `<div style="margin-top: 5px; padding: 3px 6px; background: rgba(16,185,129,0.14); border: 1px solid rgba(16,185,129,0.45); border-radius: 4px; color: #6EE7B7; font-size: 10px; font-weight: bold; white-space: nowrap; overflow: hidden; text-overflow: ellipsis;" title="${matchedPoRef}">🔗 Ref PO: ${matchedPoRef}</div>`
        : '';

      box.innerHTML = `
        <div style="font-weight: bold; color: #38BDF8; font-size: 12px; margin-bottom: 2px; display: flex; justify-content: space-between; align-items: center;">
          <span>Invoice #${payload.invoiceNo} - ${payload.customerAlias || payload.customerName}</span>
          <span style="background: #059669; color: #FFFFFF; font-size: 9px; padding: 1px 6px; border-radius: 4px; font-weight: bold;">SIAP</span>
        </div>
        <div style="color: #CBD5E1; font-size: 11px;">
          Kota: <b>${payload.city}</b> | Total: <b>${billableCount} Item</b> (${payload.grandTotalCarton || 0} Ktn)${bonusBadge}
        </div>
        <div style="display: flex; justify-content: space-between; align-items: center; margin-top: 5px; padding-top: 4px; border-top: 1px solid rgba(255,255,255,0.06);">
          <span style="color: #4ADE80; font-size: 11px; font-weight: bold;">
            Rp ${Number(payload.grandTotal || 0).toLocaleString('id-ID')}
          </span>
          <span style="color: #94A3B8; font-size: 9.5px;" title="Waktu data invoice termutakhir">
            ⏱️ ${timeStr}
          </span>
        </div>
        ${poRefBanner}
      `;

      if (pasteInput) {
        pasteInput.placeholder = `✅ Invoice #${payload.invoiceNo} Siap Diisi`;
        pasteInput.style.borderColor = '#10B981';
        pasteInput.style.color = '#34D399';
      }

      // Visual Glow / Flash Animation when data is updated or changed
      if (invoiceBox && (isDifferentInvoice || isNewData)) {
        invoiceBox.style.border = '1.5px solid #38BDF8';
        invoiceBox.style.boxShadow = '0 0 16px rgba(56, 189, 248, 0.6)';
        invoiceBox.style.background = '#0F2744';
        setTimeout(() => {
          if (invoiceBox) {
            invoiceBox.style.border = '1px solid #334155';
            invoiceBox.style.boxShadow = 'none';
            invoiceBox.style.background = '#1E293B';
          }
        }, 1200);
      }
    } else {
      box.innerHTML = `
        <div style="color: #94A3B8; font-size: 11px; line-height: 1.4;">
          Belum ada transaksi dipilih.<br/>
          Klik <b>[Siapkan ke Odoo]</b> di Lucifax PFS.
        </div>
      `;
    }
  }

  // Safe wrapper for chrome.runtime.sendMessage to prevent "Extension context invalidated" errors
  function safeSendMessage(message, callback) {
    try {
      if (typeof chrome !== 'undefined' && chrome.runtime && chrome.runtime.sendMessage) {
        chrome.runtime.sendMessage(message, (response) => {
          if (chrome.runtime && chrome.runtime.lastError) {
            // Silently ignore context invalidation
          }
          if (callback) callback(response);
        });
        return;
      }
    } catch (_) {}
    if (callback) callback(null);
  }

  // Check storage on load
  function loadStoredPayload() {
    safeSendMessage({ action: 'GET_INVOICE_PAYLOAD' }, (response) => {
      if (response) {
        if (response.ptPoRef) currentPtPoRef = response.ptPoRef;
        if (typeof response.autoSavePtPo === 'boolean') {
          autoSavePtPoEnabled = response.autoSavePtPo;
          const cb = document.getElementById('lucifax-autosave-ptpo');
          if (cb) cb.checked = autoSavePtPoEnabled;
          updateModeLabel();
        }
      }
      if (response && response.payload && response.payload.invoiceNo) {
        updateInvoiceBox(response.payload);
        setTimeout(maybeAutoCaptureSavedPtPoOnLoad, 400);
      } else {
        updateInvoiceBox(null);
        pasteFromClipboard(false);
      }
    });
  }

  // Helper to read clipboard text in both HTTPS and HTTP contexts
  async function readClipboardText() {
    if (navigator.clipboard && navigator.clipboard.readText) {
      try {
        const text = await navigator.clipboard.readText();
        if (text) return text;
      } catch (_) {}
    }

    try {
      const ta = document.createElement('textarea');
      ta.style.position = 'fixed';
      ta.style.left = '-9999px';
      ta.style.top = '-9999px';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.focus();
      document.execCommand('paste');
      const val = ta.value;
      document.body.removeChild(ta);
      if (val) return val;
    } catch (_) {}

    return null;
  }

  function applyPayloadText(text, manualTrigger = false) {
    if (!text || !text.includes('LUCIFAX_ODOO_PAYLOAD:')) {
      if (manualTrigger) logMessage('Data tidak valid / tidak ada format Lucifax!', false, true);
      return false;
    }
    try {
      const jsonStr = text.substring(text.indexOf('LUCIFAX_ODOO_PAYLOAD:') + 'LUCIFAX_ODOO_PAYLOAD:'.length).trim();
      const payload = JSON.parse(jsonStr);
      updateInvoiceBox(payload, true);
      safeSendMessage({ action: 'STORE_INVOICE_PAYLOAD', payload: payload });
      if (manualTrigger) logMessage(`Data Invoice #${payload.invoiceNo} berhasil dimuat!`, true);
      return true;
    } catch (e) {
      if (manualTrigger) logMessage('Gagal parse data: ' + e.message, false, true);
      return false;
    }
  }

  // Read clipboard as fallback / cross-profile sync
  let isSyncingClipboard = false;
  async function pasteFromClipboard(manualTrigger = true) {
    if (isSyncingClipboard) return false;
    isSyncingClipboard = true;
    const pasteInput = document.getElementById('lucifax-paste-input');
    const prevPlaceholder = pasteInput ? pasteInput.placeholder : '';

    if (pasteInput && manualTrigger) {
      pasteInput.placeholder = '🔄 Memeriksa data invoice...';
      pasteInput.style.borderColor = '#38BDF8';
    }

    try {
      const text = await readClipboardText();
      if (text && applyPayloadText(text, manualTrigger)) {
        return true;
      }

      if (pasteInput && manualTrigger) {
        pasteInput.placeholder = prevPlaceholder;
      }

      if (manualTrigger) {
        const manual = prompt('Silakan tempelkan data (tekan Ctrl+V lalu Enter):');
        if (manual && applyPayloadText(manual, true)) {
          return true;
        }
      }
      return false;
    } finally {
      isSyncingClipboard = false;
    }
  }

  // Sleep utility
  const sleep = (ms) => new Promise(r => setTimeout(r, ms));

  // Helper to trigger events
  function triggerEvents(element) {
    element.dispatchEvent(new Event('input', { bubbles: true }));
    element.dispatchEvent(new Event('change', { bubbles: true }));
    element.dispatchEvent(new Event('blur', { bubbles: true }));
  }

  // Helper to find input by field name or label in Odoo DOM
  function findFieldInput(fieldName, labelKeywords = []) {
    let el = document.querySelector(`div[name="${fieldName}"] input`)
      || document.querySelector(`input[name="${fieldName}"]`)
      || document.querySelector(`[data-name="${fieldName}"] input`)
      || document.querySelector(`.o_field_widget[name="${fieldName}"] input`)
      || document.querySelector(`.o_field_many2manytags[name="${fieldName}"] input`);
    if (el) return el;

    if (labelKeywords && labelKeywords.length > 0) {
      const labels = Array.from(document.querySelectorAll('label.o_form_label, label'));
      for (const kw of labelKeywords) {
        const kwLower = kw.toLowerCase().trim();
        const matchedLabel = labels.find(l => {
          const txt = l.innerText.toLowerCase().trim();
          return txt === kwLower || txt.startsWith(kwLower);
        });
        if (matchedLabel) {
          const forId = matchedLabel.getAttribute('for');
          if (forId) {
            const byFor = document.getElementById(forId);
            if (byFor) {
              const inp = byFor.tagName === 'INPUT' ? byFor : byFor.querySelector('input');
              if (inp) return inp;
            }
          }
          const parentRow = matchedLabel.closest('tr, .o_row, .o_cell, .row, .o_group, div');
          if (parentRow) {
            const inp = parentRow.querySelector('input');
            if (inp) return inp;
          }
        }
      }
    }
    return null;
  }

  // Dismiss any unwanted Odoo modal (Record modified / Do you want to create)
  function dismissOdooModals() {
    const modals = Array.from(document.querySelectorAll('.modal, .modal-dialog, [role="dialog"]'));
    for (const modal of modals) {
      const rect = modal.getBoundingClientRect();
      if (rect.width === 0 || rect.height === 0 || modal.style.display === 'none') continue;
      const text = modal.innerText.toLowerCase();
      // 1. "Record has been modified, your changes will be discarded" -> click Cancel
      if (text.includes('discarded') || text.includes('modified') || text.includes('diabaikan')) {
        const cancelBtn = Array.from(modal.querySelectorAll('button')).find(b => 
          b.innerText.toLowerCase().includes('cancel') || 
          b.innerText.toLowerCase().includes('batal')
        );
        if (cancelBtn) {
          cancelBtn.click();
          return true;
        }
      }
      // 2. "Do you want to create X as a new Y?" -> click Cancel so it doesn't create unwanted records or freeze Odoo!
      if (text.includes('create') && (text.includes('as a new') || text.includes('apakah anda ingin membuat') || text.includes('new tags') || text.includes('new delivery address'))) {
        const cancelBtn = Array.from(modal.querySelectorAll('button')).find(b => 
          b.innerText.toLowerCase().includes('cancel') || 
          b.innerText.toLowerCase().includes('batal')
        );
        if (cancelBtn) {
          cancelBtn.click();
          return true;
        }
      }
    }
    return false;
  }
  const dismissDiscardModal = dismissOdooModals;

  // Detect if Odoo is currently busy / loading in server
  function isOdooLoading() {
    // 1. Standard loading indicators & overlays
    const loadingIndicators = Array.from(document.querySelectorAll('.o_loading, .oe_loading, .o_spinner, .o_blockUI, .blockUI, div.ui-autocomplete-loading'));
    for (const el of loadingIndicators) {
      if (!el.classList.contains('d-none') && el.style.display !== 'none') {
        const rect = el.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) {
          return true;
        }
      }
    }
    // 2. Check if "still loading" text exists in any visible element
    const centerSpinners = Array.from(document.querySelectorAll('div, span, p')).filter(el => {
      if (el.children.length > 0) return false;
      const text = el.innerText.toLowerCase();
      if (!text.includes('still loading') && !text.includes('loading...')) return false;
      const rect = el.getBoundingClientRect();
      return rect.width > 0 && rect.height > 0 && el.style.display !== 'none';
    });
    if (centerSpinners.length > 0) return true;

    // 3. jQuery active network calls
    try {
      if (window.jQuery && typeof window.jQuery.active === 'number' && window.jQuery.active > 0) {
        return true;
      }
    } catch (_) {}

    return false;
  }

  // Helper: Wait until Odoo's network RPCs, loading overlays, and temporary disconnects are settled (with Cancel & Fatal Error guards)
  async function waitForOdooRpcSettled(extraDelay = 400, maxWaitMs = 35000) {
    const startTime = Date.now();
    let lastLogTime = 0;

    while (Date.now() - startTime < maxWaitMs) {
      throwIfAbortedOrNavigated();
      dismissOdooModals();
      if (!isConnectionLostState()) {
        break;
      }
      if (Date.now() - lastLogTime > 2000) {
        const offlineNote = (typeof navigator !== 'undefined' && navigator.onLine === false)
          ? '⏳ Internet terputus! Menunggu koneksi kembali (Auto-Reconnect)...'
          : '⏳ Menunggu server Odoo merespons / koneksi pulih...';
        logMessage(offlineNote);
        lastLogTime = Date.now();
      }
      await sleep(200);
    }
    throwIfAbortedOrNavigated();
    await sleep(extraDelay);
    dismissOdooModals();
  }

  // Check whether a Many2One header field is filled, valid (not purple/red o_field_invalid), and matches expected tokens
  function isMany2OneValid(fieldName, labelKeywords = [], expectedTokens = []) {
    const input = findFieldInput(fieldName, labelKeywords);
    if (!input) return false;
    const rawVal = (input.value || '').trim();
    if (!rawVal) return false;
    const wrapper = input.closest('.o_field_widget, .o_field_many2one');
    if (input.classList.contains('o_field_invalid') || (wrapper && wrapper.classList.contains('o_field_invalid'))) {
      return false;
    }
    if (expectedTokens && expectedTokens.length > 0) {
      const lowerVal = rawVal.toLowerCase();
      return expectedTokens.some(tok => lowerVal.includes(tok.toLowerCase()));
    }
    return true;
  }

  // Helper to set Odoo Many2One autocomplete dropdown with robust polling, RPC settle, and read-back verification
  async function setMany2OneField(fieldName, searchText, labelKeywords = [], exactMatch = false, targetMatchText = null, maxAttempts = 3) {
    if (!searchText) return false;
    const searchTarget = (targetMatchText || searchText).toLowerCase().trim();
    const searchNormalized = searchTarget.replace(/\s+/g, ' ');
    const expectedTokens = searchNormalized.split(' ').filter(t => t.length > 1).slice(0, 2);

    // Fast path: already validly filled with expected record
    if (isMany2OneValid(fieldName, labelKeywords, expectedTokens)) {
      const curVal = (findFieldInput(fieldName, labelKeywords)?.value || '').trim();
      logMessage(`✓ [${fieldName}] sudah terisi: "${curVal.substring(0, 35)}"`);
      return true;
    }

    for (let outerAttempt = 1; outerAttempt <= maxAttempts; outerAttempt++) {
      const input = findFieldInput(fieldName, labelKeywords);
      if (!input) {
        logMessage(`Field ${fieldName} tidak ditemukan.`);
        return false;
      }

      dismissOdooModals();
      await waitForOdooRpcSettled(200);

      input.click();
      await sleep(100);
      setInputValueSafely(input, searchText, true);

      // Poll up to 20 times (5s normal; auto-extends up to 35s if server still loading/reconnecting, but stops promptly if server already answered empty)
      let matchedItem = null;
      const pollStart = Date.now();
      for (let attempt = 0; attempt < 20 || (isConnectionLostState() && Date.now() - pollStart < 35000); attempt++) {
        throwIfAbortedOrNavigated();
        await sleep(250);
        dismissOdooModals();

        const visibleMenus = Array.from(document.querySelectorAll('ul.ui-autocomplete, .o-autocomplete--dropdown-menu'))
          .filter(m => {
            const rect = m.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0 && m.style.display !== 'none';
          });

        let options = [];
        if (visibleMenus.length > 0) {
          options = visibleMenus.flatMap(m => Array.from(m.querySelectorAll('.ui-menu-item:not(.o_m2o_dropdown_option), .dropdown-item')));
        } else {
          options = Array.from(document.querySelectorAll('.ui-autocomplete .ui-menu-item:not(.o_m2o_dropdown_option), .o-autocomplete--dropdown-menu .dropdown-item'))
            .filter(el => {
              const rect = el.getBoundingClientRect();
              return rect.width > 0 && rect.height > 0;
            });
        }

        // Fast-exit if Odoo ALREADY finished RPC and showed only "Create..." / no matches (don't fake-wait 35s for nonexistent record!)
        if (attempt >= 8 && !isConnectionLostState() && visibleMenus.length > 0 && options.length > 0) {
          const onlyCreateOrSearch = options.every(opt => {
            const t = opt.innerText.toLowerCase().trim();
            return t.startsWith('create ') || t.startsWith('buat ') || t.includes('search more') || t.includes('cari lebih banyak') || t.includes('no results');
          });
          if (onlyCreateOrSearch) break;
        }

        const cleanOptions = options.filter(opt => {
          const rect = opt.getBoundingClientRect();
          if (rect.width === 0 && rect.height === 0) return false;
          const t = opt.innerText.toLowerCase().trim();
          return !t.startsWith('create ') && !t.startsWith('buat ') && !t.includes('search more') && !t.includes('cari lebih banyak');
        });

        if (cleanOptions.length > 0) {
          matchedItem = cleanOptions.find(opt => {
            const optText = opt.innerText.toLowerCase().replace(/\s+/g, ' ').trim();
            return optText === searchNormalized;
          });

          if (!matchedItem && !exactMatch) {
            matchedItem = cleanOptions.find(opt => {
              const optText = opt.innerText.toLowerCase().replace(/\s+/g, ' ').trim();
              return optText.includes(searchNormalized);
            });
          }

          if (!matchedItem) {
            const searchTokens = searchNormalized.split(' ').filter(t => t.length > 1);
            if (searchTokens.length > 0) {
              matchedItem = cleanOptions.find(opt => {
                const optText = opt.innerText.toLowerCase();
                return searchTokens.every(tok => optText.includes(tok));
              });
            }
          }

          if (matchedItem) break;
        }
      }

      if (matchedItem) {
        logMessage(`✓ Memilih [${fieldName}]: ${matchedItem.innerText.trim().substring(0, 35)}`);
        const link = matchedItem.querySelector('a') || matchedItem;
        link.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true, view: window }));
        link.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
        link.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
        link.click();
        matchedItem.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
        matchedItem.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
        matchedItem.click();

        // Wait for onchange RPC to finish BEFORE reading back!
        await waitForOdooRpcSettled(550);
        dismissOdooModals();

        if (isMany2OneValid(fieldName, labelKeywords, expectedTokens)) {
          return true;
        }

        // Fallback jQuery autocompleteselect if click didn't bind the Many2One record
        try {
          const freshInput = findFieldInput(fieldName, labelKeywords);
          if (window.jQuery && freshInput) {
            const itemData = window.jQuery(matchedItem).data('ui-autocomplete-item') || window.jQuery(matchedItem).data('item.autocomplete');
            if (itemData) {
              window.jQuery(freshInput).trigger('autocompleteselect', { item: itemData });
              await waitForOdooRpcSettled(550);
              if (isMany2OneValid(fieldName, labelKeywords, expectedTokens)) {
                return true;
              }
            }
          }
        } catch (_) {}

        logMessage(`⏳ Nilai [${fieldName}] belum terkunci (percobaan ${outerAttempt}/${maxAttempts}), mengulang...`);
      } else {
        logMessage(`⚠️ Pilihan "${searchText}" belum muncul di [${fieldName}] (percobaan ${outerAttempt}/${maxAttempts}).`);
        input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
        input.value = '';
        input.dispatchEvent(new Event('input', { bubbles: true }));
        if (document.activeElement && typeof document.activeElement.blur === 'function') {
          document.activeElement.blur();
        }
        await sleep(300);
        dismissOdooModals();
      }
    }
    return false;
  }

  // Helper: Find strict Many2Many Tags container (never accidentally match tax_id in Order Lines!)
  function getTagFieldContainer(fieldName = 'tag_ids') {
    return document.querySelector(`div[name="${fieldName}"]`)
      || document.querySelector(`[data-name="${fieldName}"]`)
      || document.querySelector(`.o_field_many2manytags[name="${fieldName}"]`)
      || document.querySelector(`.o_field_widget[name="${fieldName}"]`);
  }

  // Helper: Deduplicate nested badge spans so each Odoo pill counts strictly once
  function getDistinctTagBadges(container) {
    if (!container) return [];
    const raw = Array.from(container.querySelectorAll('.badge, .o_tag, .badge-pill, .o_badge'));
    return raw.filter(el => !raw.some(other => other !== el && other.contains(el)));
  }

  // Helper: Tag matches strictly when ALL expected words exist (so "JOKO" does NOT match "Joko Setiawan"!)
  function isExactTargetTagText(badgeText, targetTagText = 'Joko Setiawan') {
    const clean = (badgeText || '').toLowerCase().replace(/[^a-z0-9\s]/g, ' ').replace(/\s+/g, ' ').trim();
    const tokens = targetTagText.toLowerCase().split(/\s+/).filter(t => t.length > 1);
    return tokens.length > 0 && tokens.every(tok => clean.includes(tok));
  }

  // Dedicated Helper to set Odoo Many2Many Tags (tag_ids: "Joko Setiawan")
  async function setTagsField(fieldName, tagText, labelKeywords = ['tags', 'tag']) {
    if (!tagText) return false;
    dismissOdooModals();

    const getTagContainer = () => getTagFieldContainer(fieldName);

    let container = getTagContainer();
    const targetNorm = tagText.toLowerCase().replace(/\s+/g, ' ').trim();

    // Helper: Purge unwanted tags (e.g. "Follow Up", "JOKO" incomplete tag, or duplicates)
    async function purgeUnwantedTags() {
      for (let pass = 0; pass < 5; pass++) {
        const c = getTagContainer();
        if (!c) return;
        const badges = getDistinctTagBadges(c);
        let removedAny = false;
        let targetCount = 0;
        for (const b of badges) {
          const isTarget = isExactTargetTagText(b.innerText, tagText);
          if (!isTarget) {
            removedAny = true;
            logMessage(`🧹 Menghapus tag tidak sesuai: "${b.innerText.trim()}"...`);
            const delBtn = b.querySelector('.o_delete, .fa-times, .fa-times-circle, .close, a') || b;
            delBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
            delBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
            delBtn.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window }));
            delBtn.click();
            if (window.jQuery) {
              try {
                window.jQuery(delBtn).trigger('click');
                window.jQuery(b).find('.o_delete, .fa-times, .fa-times-circle').trigger('click');
              } catch (_) {}
            }
            await sleep(250);
          } else {
            targetCount++;
            if (targetCount > 1) {
              // DUPLICATE TARGET TAG: Remove extra "Joko Setiawan"!
              removedAny = true;
              logMessage(`🧹 Menghapus tag ganda: "${b.innerText.trim()}"...`);
              const delBtn = b.querySelector('.o_delete, .fa-times, .fa-times-circle, .close, a') || b;
              delBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
              delBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
              delBtn.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window }));
              delBtn.click();
              if (window.jQuery) {
                try {
                  window.jQuery(delBtn).trigger('click');
                  window.jQuery(b).find('.o_delete, .fa-times, .fa-times-circle').trigger('click');
                } catch (_) {}
              }
              await sleep(250);
            }
          }
        }
        if (!removedAny) break;
        await sleep(300);
        await waitForOdooRpcSettled(300);
      }
    }

    // Pre-clean: Remove any unwanted tag (e.g. Follow Up, JOKO) or duplicate before starting
    await purgeUnwantedTags();

    // Check if target tag is ALREADY attached and no unwanted or duplicate tag exists
    container = getTagContainer();
    if (container) {
      const badges = getDistinctTagBadges(container);
      const targetMatches = badges.filter(b => isExactTargetTagText(b.innerText, tagText));
      if (targetMatches.length === 1 && badges.length === 1) {
        logMessage(`✓ Tag [${tagText}] sudah sesuai (1 tag).`);
        return true;
      }
      if (targetMatches.length > 0) {
        await purgeUnwantedTags();
        const freshBadges = getDistinctTagBadges(getTagContainer());
        const freshMatches = freshBadges.filter(b => isExactTargetTagText(b.innerText, tagText));
        if (freshMatches.length === 1 && freshBadges.length === 1) {
          logMessage(`✓ Tag [${tagText}] sudah sesuai (1 tag).`);
          return true;
        }
      }
    }

    // 2. Search full tagText FIRST ("Joko Setiawan"), fallback to short keyword only if needed
    const searchKeywords = [tagText, 'Joko'];
    let matchedOption = null;

    for (const kw of searchKeywords) {
      if (matchedOption) break;
      dismissOdooModals();

      // Always query fresh live input element from tags container
      const liveInput = getTagContainer()?.querySelector('input') || findFieldInput(fieldName, labelKeywords);
      if (!liveInput) {
        logMessage(`Input field [${fieldName}] tidak ditemukan.`);
        return false;
      }

      liveInput.click();
      await sleep(100);
      setInputValueSafely(liveInput, kw, true);

      // Poll for autocomplete dropdown
      for (let attempt = 0; attempt < 18; attempt++) {
        await sleep(200);
        dismissOdooModals();

        // Find visible menus using getBoundingClientRect
        const visibleMenus = Array.from(document.querySelectorAll('ul.ui-autocomplete, .o-autocomplete--dropdown-menu'))
          .filter(m => {
            const rect = m.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0 && m.style.display !== 'none';
          });

        let menuOptions = [];
        if (visibleMenus.length > 0) {
          menuOptions = visibleMenus.flatMap(m => Array.from(m.querySelectorAll('.ui-menu-item, .dropdown-item')));
        } else {
          menuOptions = Array.from(document.querySelectorAll('.ui-autocomplete .ui-menu-item, .o-autocomplete--dropdown-menu .dropdown-item'))
            .filter(el => {
              const rect = el.getBoundingClientRect();
              return rect.width > 0 && rect.height > 0;
            });
        }

        const validOptions = menuOptions.filter(opt => {
          const rect = opt.getBoundingClientRect();
          if (rect.width === 0 && rect.height === 0) return false;
          const t = opt.innerText.toLowerCase().trim();
          return !t.startsWith('create ') && !t.startsWith('buat ') && !t.includes('search more') && !t.includes('cari lebih banyak');
        });

        if (validOptions.length > 0) {
          // Priority 1: Exact match
          matchedOption = validOptions.find(opt => {
            const optNorm = opt.innerText.toLowerCase().replace(/\s+/g, ' ').trim();
            return optNorm === targetNorm;
          });

          // Priority 2: Contains both "joko" and "setiawan"
          if (!matchedOption) {
            matchedOption = validOptions.find(opt => {
              const optNorm = opt.innerText.toLowerCase().replace(/\s+/g, ' ').trim();
              return optNorm.includes(targetNorm) || (optNorm.includes('joko') && optNorm.includes('setiawan'));
            });
          }

          if (matchedOption) break;
        }
      }
    }

    const currentLiveInput = getTagContainer()?.querySelector('input') || findFieldInput(fieldName, labelKeywords);

    if (matchedOption) {
      logMessage(`✓ Memilih Tag: "${matchedOption.innerText.trim()}"`);
      const clickEl = matchedOption.querySelector('a') || matchedOption;
      clickEl.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true, view: window }));
      clickEl.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
      clickEl.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
      clickEl.click();
      matchedOption.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
      matchedOption.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
      matchedOption.click();

      // Wait for DOM & Odoo RPC to render the newly clicked tag BEFORE deciding whether fallback is needed (prevents duplicate tags!)
      await waitForOdooRpcSettled(450);
      const postClickContainer = getTagContainer();
      const tagAlreadySelected = postClickContainer && getDistinctTagBadges(postClickContainer)
        .some(b => isExactTargetTagText(b.innerText, tagText));

      // If click truly didn't trigger selection after RPC settled, fallback to jQuery UI autocompleteselect
      if (!tagAlreadySelected) {
        try {
          if (window.jQuery && currentLiveInput) {
            const itemData = window.jQuery(matchedOption).data('ui-autocomplete-item')
                          || window.jQuery(matchedOption).data('item.autocomplete')
                          || window.jQuery(clickEl).data('ui-autocomplete-item');
            if (itemData) {
              window.jQuery(currentLiveInput).trigger(window.jQuery.Event('autocompleteselect', { item: itemData }));
              await waitForOdooRpcSettled(400);
            }
          }
        } catch (_) {}
      }

      // Close tag dropdown cleanly and post-clean to guarantee strictly ONE "Joko Setiawan" tag remains
      const tagInpAfter = getTagContainer()?.querySelector('input');
      if (tagInpAfter) {
        tagInpAfter.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
        tagInpAfter.value = '';
      }
      await purgeUnwantedTags();

      // Strict final check: MUST have strictly 1 tag and it MUST be "Joko Setiawan" (no leftover Follow Up!)
      const postContainer = getTagContainer();
      if (postContainer) {
        const badges = getDistinctTagBadges(postContainer);
        const exactMatches = badges.filter(b => isExactTargetTagText(b.innerText, tagText));
        if (badges.length === 1 && exactMatches.length === 1) {
          logMessage(`✓ Berhasil memasang Tag "${tagText}"!`, true);
          return true;
        }
        logMessage(`⚠️ Tag di Other Info masih berisi [${badges.map(b => b.innerText.trim()).join(', ')}] (harus hanya "${tagText}").`, false, true);
      }
      return false;
    } else {
      logMessage(`⚠️ Tag "${tagText}" tidak ditemukan di dropdown autocomplete. Menutup dropdown.`);
      if (currentLiveInput) {
        currentLiveInput.value = '';
        currentLiveInput.dispatchEvent(new Event('input', { bubbles: true }));
        currentLiveInput.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
      }
      if (document.activeElement && typeof document.activeElement.blur === 'function') {
        document.activeElement.blur();
      }
      await sleep(200);
      dismissOdooModals();
      await purgeUnwantedTags();
      return false;
    }
  }

  // Helper to set plain text field safely
  function setTextField(fieldName, value) {
    if (!value) return false;
    const input = findFieldInput(fieldName);
    if (!input) return false;
    setInputValueSafely(input, value, false);
    input.dispatchEvent(new Event('change', { bubbles: true }));
    input.dispatchEvent(new Event('blur', { bubbles: true }));
    return true;
  }

  function isPurchaseOrderPage() {
    const href = (window.location.href || '').toLowerCase();
    const title = (document.querySelector('.o_menu_brand, .breadcrumb, .o_control_panel')?.innerText || '').toLowerCase();
    return href.includes('purchase.order') || href.includes('purchase') || title.includes('requests for quotation') || title.includes('purchase order');
  }

  function isSalesEditableDraftPage() {
    const href = (window.location.href || '').toLowerCase();
    const title = (document.querySelector('.o_menu_brand, .breadcrumb, .o_control_panel')?.innerText || '').toLowerCase();
    const isSales = href.includes('sale.order') || href.includes('sale') || title.includes('quotations') || title.includes('sales order');
    if (!isSales) return false;
    const saveBtn = document.querySelector('button.o_form_button_save');
    const saveRect = saveBtn ? saveBtn.getBoundingClientRect() : null;
    const isEditMode = (saveRect && saveRect.width > 0 && saveRect.height > 0) || !!document.querySelector('.o_form_view.o_form_editable');
    return isEditMode;
  }

  function extractSavedPtPoReference() {
    if (!isPurchaseOrderPage()) return null;
    // Read PO Number from breadcrumb or header title (e.g. P18618)
    const activeBreadcrumb = (document.querySelector('ol.breadcrumb li.active, .breadcrumb-item.active, .o_control_panel .breadcrumb li:last-child')?.innerText || '').trim();
    const titleText = (document.querySelector('.o_form_sheet span[name="name"], .o_form_sheet h1, h1 [name="name"]')?.innerText || '').trim();

    let poNumber = '';
    const titleMatch = titleText.match(/\b([A-Z]*\d{3,})\b/i);
    if (titleMatch) {
      poNumber = titleMatch[1].trim();
    } else {
      const bcMatch = activeBreadcrumb.match(/\b([A-Z]*\d{3,})\b/i);
      if (bcMatch) poNumber = bcMatch[1].trim();
    }
    if (!poNumber || /^new$/i.test(poNumber)) return null;

    // Read Vendor Reference (e.g. UMI KHAUREEN JEPARA)
    const refInput = findFieldInput('partner_ref');
    const refSpan = document.querySelector('[name="partner_ref"], [data-name="partner_ref"]');
    const vendorRefDom = (refInput?.value || refSpan?.innerText || '').trim();
    const expectedVendorRef = vendorRefDom || (currentPayload?.vendorRef || `${currentPayload?.customerAlias || currentPayload?.customerName || ''} ${currentPayload?.city || ''}`.trim());

    let fullReference = '';
    if (activeBreadcrumb && activeBreadcrumb.toUpperCase().includes(poNumber.toUpperCase()) && activeBreadcrumb.includes('(')) {
      fullReference = activeBreadcrumb.replace(/^\s*\/\s*/, '').replace(/\s+/g, ' ').trim();
    } else {
      fullReference = expectedVendorRef ? `${poNumber} (${expectedVendorRef})` : poNumber;
    }

    return {
      invoiceNo: currentPayload?.invoiceNo ? String(currentPayload.invoiceNo) : '',
      vendorRef: expectedVendorRef,
      poNumber,
      fullReference,
      capturedAt: Date.now()
    };
  }

  function storePtPoRef(poRef) {
    if (!poRef || !poRef.fullReference) return;
    currentPtPoRef = poRef;
    safeSendMessage({ action: 'STORE_PT_PO_REF', poRef }, () => {
      updateInvoiceBox(currentPayload, true);
    });
  }

  async function tryAutoSavePtPoAndCaptureRef() {
    const saveBtn = Array.from(document.querySelectorAll('button.o_form_button_save')).find(b => {
      const r = b.getBoundingClientRect();
      return r.width > 0 && r.height > 0 && !b.disabled;
    });
    if (!saveBtn) {
      // Maybe already saved
      const existing = extractSavedPtPoReference();
      if (existing) {
        if (!existing.invoiceNo && currentPayload?.invoiceNo) existing.invoiceNo = String(currentPayload.invoiceNo);
        storePtPoRef(existing);
        return existing;
      }
      return null;
    }

    // Safety check: ensure Total > 0 before auto-saving!
    const totalEl = Array.from(document.querySelectorAll('.oe_subtotal_footer_separator .o_field_monetary, [name="amount_total"]')).pop();
    const totalNum = parseOdooNumber(totalEl?.innerText || '');
    if (!isNaN(totalNum) && totalNum <= 0) {
      logMessage('⚠️ Total PT PO Rp 0, Auto-Save dibatalkan demi keamanan.', false, true);
      return null;
    }

    logMessage('💾 Audit 100% cocok! Otomatis menekan SAVE PT PO...');
    saveBtn.click();
    await sleep(450);
    await waitForOdooRpcSettled(400, 20000);

    // Poll briefly for Odoo to assign P-number (e.g. P18618) after Save completes
    for (let w = 0; w < 24; w++) {
      throwIfAbortedOrNavigated();
      await sleep(250);
      if (isOdooLoading()) continue;
      const captured = extractSavedPtPoReference();
      if (captured) {
        if (!captured.invoiceNo && currentPayload?.invoiceNo) {
          captured.invoiceNo = String(currentPayload.invoiceNo);
        }
        storePtPoRef(captured);
        return captured;
      }
    }
    return null;
  }

  async function applyCustomerReferenceToSalesForm(refText) {
    if (!refText || !isSalesEditableDraftPage()) return false;
    try {
      const curTabIsOther = (document.querySelector('.nav-tabs .active, .nav-link.active, [role="tab"][aria-selected="true"]')?.innerText || '').toLowerCase().includes('other info');
      if (!curTabIsOther) {
        clickTab('Other Info');
        await sleep(250);
      }
      const existingVal = (findFieldInput('client_order_ref')?.value || '').trim();
      if (existingVal === refText) {
        if (!curTabIsOther) {
          clickTab('Order Lines');
          await sleep(200);
        }
        return true;
      }
      const ok = setTextField('client_order_ref', refText);
      await sleep(200);
      if (!curTabIsOther) {
        clickTab('Order Lines');
        await sleep(200);
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  // Helper to click tab
  function clickTab(tabText) {
    const tabs = Array.from(document.querySelectorAll('.nav-tabs a, .nav-link, [role="tab"], .o_notebook_headers a, .o_notebook_headers li a'));
    const matched = tabs.find(t => t.innerText.trim().toLowerCase().includes(tabText.toLowerCase()));
    if (matched) {
      matched.click();
      return true;
    }
    return false;
  }

  // Helper to set "Deliver To" in PT PO (Other Information -> picking_type_id)
  async function setDeliverToField() {
    logMessage('2. Mengatur Deliver To di tab Other Information...');
    clickTab('Other Information');
    await sleep(350);
    await waitForOdooRpcSettled(300);

    const container = document.querySelector('div[name="picking_type_id"], [data-name="picking_type_id"], .o_field_widget[name="picking_type_id"]');
    const findDeliverInput = () =>
      (container && container.querySelector('input')) ||
      findFieldInput('picking_type_id', ['deliver to', 'kirim ke']);

    let input = findDeliverInput();
    if (!input) {
      logMessage('⚠️ Field Deliver To (picking_type_id) tidak ditemukan.');
      clickTab('Products');
      return false;
    }

    dismissOdooModals();

    const isAlreadyJateng = (val) => {
      const t = (val || '').toLowerCase();
      return (t.includes('jawa') && t.includes('tengah')) || t.includes('jateng');
    };

    // 1. Check if ALREADY set & valid to Jawa Tengah (not purple o_field_invalid!)
    if (isAlreadyJateng(input.value) && isMany2OneValid('picking_type_id', ['deliver to', 'kirim ke'], ['jawa', 'jateng'])) {
      logMessage(`✓ Deliver To sudah Jawa Tengah: "${input.value.trim()}"`);
      clickTab('Products');
      await sleep(300);
      return true;
    }

    function getCleanDropdownOptions() {
      const visibleMenus = Array.from(document.querySelectorAll('ul.ui-autocomplete, .o-autocomplete--dropdown-menu, .dropdown-menu'))
        .filter(m => {
          const rect = m.getBoundingClientRect();
          return rect.width > 0 && rect.height > 0 && m.style.display !== 'none';
        });
      let menuOptions = [];
      if (visibleMenus.length > 0) {
        menuOptions = visibleMenus.flatMap(m => Array.from(m.querySelectorAll('.ui-menu-item:not(.o_m2o_dropdown_option), .dropdown-item, li.ui-menu-item')));
      } else {
        menuOptions = Array.from(document.querySelectorAll('.ui-autocomplete .ui-menu-item:not(.o_m2o_dropdown_option), .o-autocomplete--dropdown-menu .dropdown-item, li.ui-menu-item'))
          .filter(el => {
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          });
      }
      return menuOptions.filter(opt => {
        const rect = opt.getBoundingClientRect();
        if (rect.width === 0 && rect.height === 0) return false;
        const t = opt.innerText.toLowerCase().trim();
        return !t.startsWith('create ') && !t.startsWith('buat ') && !t.includes('search more') && !t.includes('cari lebih banyak');
      });
    }

    function findJatengOption(options) {
      return options.find(opt => {
        const t = opt.innerText.toLowerCase();
        return (t.includes('jawa') && t.includes('tengah')) || t.includes('jateng');
      }) || null;
    }

    async function selectDropdownOption(matched, liveInput) {
      logMessage(`✓ Memilih Deliver To: "${matched.innerText.trim()}"`);
      const link = matched.querySelector('a') || matched;
      link.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true, view: window }));
      link.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
      link.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
      link.click();
      matched.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
      matched.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
      matched.click();

      await sleep(300);
      await waitForOdooRpcSettled(400);

      const curInput = findDeliverInput() || liveInput;
      if (!isAlreadyJateng(curInput?.value)) {
        try {
          if (window.jQuery && curInput) {
            const itemData = window.jQuery(matched).data('ui-autocomplete-item')
                          || window.jQuery(matched).data('item.autocomplete');
            if (itemData) {
              window.jQuery(curInput).trigger('autocompleteselect', { item: itemData });
              await sleep(300);
              await waitForOdooRpcSettled(400);
            }
          }
        } catch (_) {}
      }
      return isAlreadyJateng((findDeliverInput() || liveInput)?.value) &&
             isMany2OneValid('picking_type_id', ['deliver to', 'kirim ke'], ['jawa', 'jateng']);
    }

    // 2. Strategy A: Clear existing default ("Surabaya: Receipts") and search "Jawa Tengah" directly (2 passes + patient reconnect wait)
    const searchKeywords = ['Jawa Tengah', 'Jawa Tengah: Receipts'];
    for (let outerAttempt = 1; outerAttempt <= 2; outerAttempt++) {
      for (const kw of searchKeywords) {
        await waitForOdooRpcSettled(200);
        input = findDeliverInput();
        if (!input) break;
        dismissOdooModals();

        input.click();
        await sleep(100);
        setInputValueSafely(input, kw, true);

        let matched = null;
        const pollStart = Date.now();
        for (let wait = 0; wait < 22 || (isConnectionLostState() && Date.now() - pollStart < 35000); wait++) {
          throwIfAbortedOrNavigated();
          await sleep(250);
          const opts = getCleanDropdownOptions();
          matched = findJatengOption(opts);
          if (matched) break;
        }

        if (matched) {
          const ok = await selectDropdownOption(matched, input);
          if (ok) {
            clickTab('Products');
            await sleep(350);
            await waitForOdooRpcSettled(300);
            return true;
          }
        }
      }
      if (outerAttempt < 2) {
        logMessage('⏳ Deliver To belum terkunci, mencoba ulang...');
        await waitForOdooRpcSettled(400);
      }
    }

    // 3. Strategy B: Clear input & open full dropdown via empty search / caret button (NEVER fallback to Surabaya)
    input = findDeliverInput();
    if (input) {
      input.focus();
      input.select();
      document.execCommand('selectAll', false, null);
      document.execCommand('delete', false, null);
      input.value = '';
      input.dispatchEvent(new Event('input', { bubbles: true }));

      const dropBtn = container?.querySelector('.o_dropdown_button, button, .fa-caret-down');
      if (dropBtn) {
        dropBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
        dropBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
        dropBtn.click();
      }
      try {
        if (window.jQuery) {
          window.jQuery(input).autocomplete('search', '');
        }
      } catch (_) {}

      let matched = null;
      for (let wait = 0; wait < 12; wait++) {
        await sleep(200);
        const opts = getCleanDropdownOptions();
        if (wait === 4 && opts.length > 0) {
          logMessage(`ℹ️ Pilihan Deliver To: [${opts.map(o => o.innerText.trim()).join(' | ')}]`);
        }
        matched = findJatengOption(opts);
        if (matched) break;
      }

      if (matched) {
        const ok = await selectDropdownOption(matched, input);
        if (ok) {
          clickTab('Products');
          await sleep(350);
          await waitForOdooRpcSettled(300);
          return true;
        }
      }

      // Prevent unwanted Odoo create modal on blur
      input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
      if (document.activeElement && typeof document.activeElement.blur === 'function') {
        document.activeElement.blur();
      }
      await sleep(150);
      dismissOdooModals();
    }

    logMessage('⚠️ Pilihan "Jawa Tengah: Receipts" tidak ditemukan di Deliver To.');
    clickTab('Products');
    await sleep(350);
    return false;
  }

  // Helper: Parse Odoo numeric text (supports Rp 25,712.262, 24.048, 33,055, etc.)
  function parseOdooNumber(raw) {
    if (raw === undefined || raw === null) return NaN;
    const str = String(raw).trim();
    if (!str) return NaN;
    const numPart = str.replace(/[^0-9.,\-]/g, '');
    if (!numPart) return NaN;

    const commaCount = (numPart.match(/,/g) || []).length;
    const dotCount = (numPart.match(/\./g) || []).length;

    if (commaCount > 0 && dotCount > 0) {
      // Both exist: whichever comes last is the decimal separator
      if (numPart.lastIndexOf('.') > numPart.lastIndexOf(',')) {
        return parseFloat(numPart.replace(/,/g, ''));
      }
      return parseFloat(numPart.replace(/\./g, '').replace(',', '.'));
    }
    if (commaCount > 1) {
      return parseFloat(numPart.replace(/,/g, ''));
    }
    if (dotCount > 1) {
      return parseFloat(numPart.replace(/\./g, ''));
    }
    if (commaCount === 1) {
      const decPart = numPart.split(',')[1] || '';
      return decPart.length === 3 ? parseFloat(numPart.replace(/,/g, '')) : parseFloat(numPart.replace(',', '.'));
    }
    if (dotCount === 1) {
      const decPart = numPart.split('.')[1] || '';
      return decPart.length === 3 ? parseFloat(numPart.replace(/\./g, '')) : parseFloat(numPart);
    }
    return parseFloat(numPart);
  }

  // Helper: Ensure header + Other Info fields match expected values.
  // Separates CRITICAL fields (Vendor / Customer / CV Delivery Address) from SECONDARY fields (Deliver To / Currency / Tags / Analytic)
  // so temporary lag on Other Info doesn't block filling Products (secondary fields get auto-repaired during end-of-fill Scan!).
  async function ensureHeaderFields(mode, p, maxPasses = 2) {
    const criticalErrors = [];
    const secondaryErrors = [];
    if (mode === 'PT_PO') {
      const expectedRef = p.vendorRef || `${p.customerAlias || p.customerName} ${p.city}`;
      for (let pass = 1; pass <= maxPasses; pass++) {
        criticalErrors.length = 0;
        secondaryErrors.length = 0;
        const vOk = await setMany2OneField('partner_id', 'CV Fivafood and Meat Supply', ['vendor', 'rekanan'], false, null, 2);
        if (!vOk || !isMany2OneValid('partner_id', ['vendor', 'rekanan'], ['fivafood'])) {
          criticalErrors.push('Vendor (CV Fivafood) gagal/kosong');
        }
        setTextField('partner_ref', expectedRef);
        await setMany2OneField('currency_id', 'IDP', ['currency', 'mata uang'], false, null, 2);
        if (!isMany2OneValid('currency_id', ['currency', 'mata uang'], ['idp'])) {
          secondaryErrors.push('Currency (IDP)');
        }
        const delivOk = await setDeliverToField();
        if (!delivOk) {
          secondaryErrors.push('Deliver To (Jawa Tengah)');
        }
        if (!isMany2OneValid('currency_id', ['currency', 'mata uang'], ['idp'])) {
          await setMany2OneField('currency_id', 'IDP', ['currency', 'mata uang'], false, null, 2);
        }
        if (criticalErrors.length === 0 && secondaryErrors.length === 0) {
          return { ok: true, criticalOk: true, criticalErrors: [], secondaryErrors: [] };
        }
        if (criticalErrors.length === 0 && pass === maxPasses) {
          return { ok: false, criticalOk: true, criticalErrors: [], secondaryErrors };
        }
        logMessage(`⏳ Header PT PO belum lengkap (putaran ${pass}/${maxPasses})...`);
      }
      return { ok: false, criticalOk: criticalErrors.length === 0, criticalErrors, secondaryErrors };
    }

    if (mode === 'PT_SO') {
      const targetCust = p.ptSoCustomer || `${p.customerAlias} (${p.customerName})`;
      const cOk = await setMany2OneField('partner_id', targetCust, ['customer', 'pelanggan'], false, null, 3);
      await waitForOdooRpcSettled(500);
      if (!cOk || !isMany2OneValid('partner_id', ['customer', 'pelanggan'])) {
        criticalErrors.push(`Customer PT SO ("${targetCust}") gagal/kosong`);
      }

      if (criticalErrors.length === 0) {
        clickTab('Other Info');
        await sleep(300);
        await waitForOdooRpcSettled(300);

        const tagOk = await setTagsField('tag_ids', 'Joko Setiawan', ['tags', 'tag']);
        if (!tagOk) secondaryErrors.push('Tag "Joko Setiawan"');

        const anaOk = await setMany2OneField('analytic_account_id', 'PFS-Jateng', ['analytic account', 'akun analitis'], false, null, 3);
        if (!anaOk || !isMany2OneValid('analytic_account_id', ['analytic account', 'akun analitis'], ['pfs', 'jateng'])) {
          secondaryErrors.push('Analytic Account (PFS-Jateng)');
        }

        const matchedRef = getMatchingPtPoRef();
        if (matchedRef) {
          setTextField('client_order_ref', matchedRef);
          logMessage(`🔗 Customer Reference diisi otomatis: ${matchedRef}`);
        } else {
          logMessage('⏳ Customer Ref menunggu PT PO di-Save...');
        }

        clickTab('Order Lines');
        await sleep(300);
        await waitForOdooRpcSettled(300);
      }
      return {
        ok: criticalErrors.length === 0 && secondaryErrors.length === 0,
        criticalOk: criticalErrors.length === 0,
        criticalErrors,
        secondaryErrors
      };
    }

    if (mode === 'CV_SO') {
      const cOk = await setMany2OneField('partner_id', 'PT Putra Fiva Sejahtera ( JAWA TENGAH )', ['customer', 'pelanggan'], false, null, 3);
      await waitForOdooRpcSettled(500);
      if (!cOk || !isMany2OneValid('partner_id', ['customer', 'pelanggan'], ['putra', 'fiva'])) {
        criticalErrors.push('Customer (PT Putra Fiva) gagal/kosong');
      }

      const deliveryTarget = p.cvSoDelivery || p.customerAlias || p.customerName;
      if (deliveryTarget && criticalErrors.length === 0) {
        const dOk = await setMany2OneField('partner_shipping_id', deliveryTarget, ['delivery address', 'alamat pengiriman'], false, null, 3);
        if (!dOk || !isMany2OneValid('partner_shipping_id', ['delivery address', 'alamat pengiriman'])) {
          criticalErrors.push(`Delivery Address ("${deliveryTarget}") gagal/kosong`);
        }
      }

      if (criticalErrors.length === 0) {
        clickTab('Other Info');
        await sleep(300);
        await waitForOdooRpcSettled(300);

        const tagOk = await setTagsField('tag_ids', 'Joko Setiawan', ['tags', 'tag']);
        if (!tagOk) secondaryErrors.push('Tag "Joko Setiawan"');

        const anaOk = await setMany2OneField('analytic_account_id', 'Jateng', ['analytic account', 'akun analitis'], false, null, 3);
        if (!anaOk || !isMany2OneValid('analytic_account_id', ['analytic account', 'akun analitis'], ['jateng'])) {
          secondaryErrors.push('Analytic Account (Jateng)');
        }

        const matchedRef = getMatchingPtPoRef();
        if (matchedRef) {
          setTextField('client_order_ref', matchedRef);
          logMessage(`🔗 Customer Reference diisi otomatis: ${matchedRef}`);
        } else {
          logMessage('⏳ Customer Ref menunggu PT PO di-Save...');
        }

        clickTab('Order Lines');
        await sleep(300);
        await waitForOdooRpcSettled(300);
      }
      return {
        ok: criticalErrors.length === 0 && secondaryErrors.length === 0,
        criticalOk: criticalErrors.length === 0,
        criticalErrors,
        secondaryErrors
      };
    }

    return { ok: false, criticalOk: false, criticalErrors: ['Mode tidak dikenal'], secondaryErrors: [] };
  }

  // MAIN AUTO-FILL FUNCTION
  async function runAutoFill(mode) {
    if (isAutoFillRunning) {
      logMessage('⚠️ Proses pengisian sedang berjalan, mohon tunggu hingga selesai...', false, true);
      return;
    }

    await pasteFromClipboard(false);

    if (!currentPayload || !currentPayload.items || currentPayload.items.length === 0) {
      const pasted = prompt('Data invoice belum terhubung.\nSilakan tekan Ctrl+V (Paste) di bawah ini lalu klik OK:');
      if (pasted && applyPayloadText(pasted, true)) {
        // Berhasil dimuat
      } else {
        logMessage('Peringatan: Belum ada data invoice yang siap!', false, true);
        return;
      }
    }

    activeFormUrlSnapshot = getOdooFormSignature();
    cancelRequested = false;
    setButtonsRunningState(true, mode);
    const p = currentPayload;
    logMessage(`Memulai Auto-Fill ${mode} untuk Invoice #${p.invoiceNo}...`);

    const effectiveItems = (p.items || []).filter(it => {
      const isBonus = it.isBonus === true ||
                      (it.productName && it.productName.toUpperCase().includes('(BONUS)')) ||
                      (it.priceUnit === 0 && (it.pricePoSo === 0 || !it.pricePoSo) && it.subtotal === 0);
      return !isBonus;
    });

    const bonusCount = (p.items || []).length - effectiveItems.length;
    if (bonusCount > 0) {
      logMessage(`ℹ️ Terdeteksi ${bonusCount} barang BONUS (otomatis dilewati, tidak diinput ke Odoo).`);
    }

    try {
      const fatalErr = hasFatalOdooErrorDialog();
      if (fatalErr) {
        logMessage(`🛑 ${fatalErr}`, false, true);
        return;
      }

      logMessage(`1. Mengunci Header ${mode}...`);
      const headerStatus = await ensureHeaderFields(mode, p, 2);
      if (!headerStatus.criticalOk) {
        logMessage(`🛑 STOP: ${headerStatus.criticalErrors.join('; ')}. Pastikan koneksi & data master Odoo tersedia lalu klik Auto-Fill lagi!`, false, true);
        return;
      }
      if (headerStatus.secondaryErrors.length > 0) {
        logMessage(`⚠️ ${headerStatus.secondaryErrors.join(', ')} tertunda saat lag — lanjut isi barang dulu, nanti Auto-Scan susulkan di akhir.`);
      }

      if (mode === 'PT_PO') {
        logMessage('3. Membuka tab Products...');
        clickTab('Products');
        await sleep(300);
        await waitForOdooRpcSettled(250);
      }

      // Fill Order Lines (with per-column RPC verification)
      await fillOrderLines(effectiveItems, mode);

      // Full Otomatis Delta-Only Auto-Scan & Repair at end (always verify Other Info on PT SO / CV SO to catch late Follow Up tags or Customer Ref!)
      logMessage('🔍 Menjalankan Audit & Auto-Perbaiki otomatis...');
      const auditResult = await scanAndRepairOrder(mode, {
        maxRepairPasses: 2,
        checkOtherInfo: mode === 'PT_SO' || mode === 'CV_SO' || headerStatus.secondaryErrors.length > 0
      });
      if (auditResult.ok) {
        if (mode === 'PT_PO') {
          const autoSaveChecked = document.getElementById('lucifax-autosave-ptpo')?.checked ?? autoSavePtPoEnabled;
          if (autoSaveChecked) {
            // Release form URL snapshot check right before Save changes URL from #id= to #id=12345
            activeFormUrlSnapshot = '';
            const savedRef = await tryAutoSavePtPoAndCaptureRef();
            if (savedRef) {
              logMessage(`✅ PT PO SAVED (${savedRef.fullReference})! Customer Reference siap otomatis di PT SO & CV SO.`, true);
            } else {
              logMessage(`✅ AUDIT 100% COCOK (${auditResult.verifiedCount}/${effectiveItems.length} Baris), tapi nomor PO belum terbaca setelah Save — cek manual sebentar.`, false, true);
            }
          } else {
            logMessage(`✅ AUDIT 100% COCOK (${auditResult.verifiedCount}/${effectiveItems.length} Baris). Klik SAVE untuk menerbitkan Ref PO!`, true);
          }
        } else {
          const refVal = getMatchingPtPoRef();
          const refNote = refVal
            ? `Ref PO: ${refVal}`
            : 'Customer Ref akan ikut terisi otomatis setelah PT PO di-Save';
          logMessage(`✅ AUDIT 100% COCOK (${auditResult.verifiedCount}/${effectiveItems.length} Baris) | ${refNote} — Aman Klik SAVE!`, true);
        }
      } else {
        const preview = auditResult.issues.slice(0, 3).join(' | ');
        logMessage(`⚠️ AUDIT DITEMUKAN MASALAH: ${preview}. Klik ulang tombol Auto-Fill untuk melengkapi sisanya.`, false, true);
      }
    } catch (err) {
      console.error('[Lucifax-Odoo] Error during auto-fill:', err);
      logMessage(`⚠️ ${err.message}`, false, true);
    } finally {
      activeFormUrlSnapshot = '';
      setButtonsRunningState(false);
    }
  }

  // Timing settings based on user-selected speed in widget
  function getTimingSettings() {
    const speed = document.getElementById('lucifax-speed-select')?.value || 'safe';
    if (speed === 'ultra_safe') {
      return {
        name: 'Sangat Santai',
        delayAfterRow: 2000,
        delayAfterProduct: 2800,
        delayCellInput: 1100,
        delayAfterRowCommit: 1800,
        retries: 5,
      };
    } else if (speed === 'fast') {
      return {
        name: 'Cepat',
        delayAfterRow: 800,
        delayAfterProduct: 1400,
        delayCellInput: 500,
        delayAfterRowCommit: 800,
        retries: 3,
      };
    } else {
      // Default: 'safe' (Mode Aman / Jaringan Lambat)
      return {
        name: 'Aman (Rekomendasi)',
        delayAfterRow: 1400,
        delayAfterProduct: 2200,
        delayCellInput: 800,
        delayAfterRowCommit: 1400,
        retries: 4,
      };
    }
  }

  // Find cell by column header name or data-name in table
  function findCellByColumnHeader(row, headerKeywords, fieldName) {
    if (!row) return null;
    const table = row.closest('table') || document.querySelector('table.o_section_and_note_list_view, table.o_list_table, .o_field_x2many_list table');
    if (!table) return null;
    const headers = Array.from(table.querySelectorAll('thead th'));
    let colIndex = -1;
    if (fieldName) {
      colIndex = headers.findIndex(th => 
        th.getAttribute('data-name') === fieldName || 
        th.getAttribute('name') === fieldName ||
        th.classList.contains(fieldName)
      );
    }
    if (colIndex === -1 && headerKeywords) {
      colIndex = headers.findIndex(th => {
        const text = th.innerText.toLowerCase();
        return headerKeywords.some(kw => text.includes(kw.toLowerCase()));
      });
    }
    if (colIndex !== -1) {
      const cells = row.querySelectorAll('td');
      return cells[colIndex] || null;
    }
    return null;
  }

  // Helper: Query all order line rows (both view mode and edit mode)
  function getOrderLineRows() {
    return Array.from(document.querySelectorAll('table.o_section_and_note_list_view tbody tr, tbody tr'))
      .filter(r => {
        if (r.classList.contains('o_field_x2many_list_row_add')) return false;
        if (r.classList.contains('o_data_row') || r.classList.contains('o_selected_row')) return true;
        if (r.querySelector('td[name="product_id"], td[data-name="product_id"], td.o_data_cell')) return true;
        return false;
      });
  }

  // Helper: Add new row and VERIFY it appears before proceeding
  async function addNewRowWithVerification(targetIndex, timing) {
    for (let attempt = 1; attempt <= timing.retries; attempt++) {
      throwIfAbortedOrNavigated();
      dismissDiscardModal();
      // Wait for any pending Odoo loading / tax RPC to finish first!
      await waitForOdooRpcSettled(300);

      let currentRows = getOrderLineRows();
      if (currentRows.length > targetIndex) {
        return currentRows[targetIndex];
      }

      // Blur previous element so Odoo commits previous cell
      if (document.activeElement && typeof document.activeElement.blur === 'function') {
        document.activeElement.blur();
      }
      await sleep(200);
      await waitForOdooRpcSettled(300);

      const addBtns = Array.from(document.querySelectorAll('.o_field_x2many_list_row_add a, button.o_field_x2many_list_row_add, .o_field_widget a, a.o_field_x2many_list_row_add'));
      const addBtn = addBtns.find(b => b.innerText.toLowerCase().includes('add a product') || b.innerText.toLowerCase().includes('tambah produk'));
      if (!addBtn) {
        logMessage('⚠️ Tombol "Add a product" tidak ditemukan!');
        return null;
      }

      // Click cleanly without URL hash navigation
      addBtn.focus();
      addBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
      addBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true }));
      addBtn.click();

      // Poll up to 16 times (4s) for new row to appear
      for (let wait = 0; wait < 16; wait++) {
        await sleep(250);
        dismissDiscardModal();
        currentRows = getOrderLineRows();
        if (currentRows.length > targetIndex) {
          await sleep(timing.delayAfterRow);
          return currentRows[targetIndex];
        }
      }

      logMessage(`⏳ Menunggu Odoo menyiapkan baris #${targetIndex + 1} (percobaan ${attempt}/${timing.retries})...`);
    }
    return null;
  }

  // Helper: Wait for Odoo's onchange_product_id network RPC to finish and populate the row
  async function waitForProductOnchange(rowIndex, expectedTokens, timing) {
    const startTime = Date.now();
    const maxWaitMs = 6000;
    while (Date.now() - startTime < maxWaitMs) {
      dismissDiscardModal();
      const rows = getOrderLineRows();
      const row = rows[rowIndex];
      if (row) {
        const descCell = row.querySelector('td[name="name"]') || findCellByColumnHeader(row, ['description', 'deskripsi']);
        const uomCell = row.querySelector('td[name="product_uom"], td[name="product_uom_id"]') || findCellByColumnHeader(row, ['uom', 'satuan']);
        const descText = (descCell?.innerText || '').toLowerCase();
        const uomText = (uomCell?.innerText || '').toLowerCase();

        // Odoo onchange is done when Description or UoM has content
        const hasContent = descText.length > 2 || uomText.length > 0;
        const isLoading = document.querySelector('.o_loading:not(.d-none), .o_blockUI');

        if (hasContent && !isLoading) {
          await sleep(timing.delayAfterProduct);
          return true;
        }
      }
      await sleep(250);
    }
    // Fallback safe buffer
    await sleep(timing.delayAfterProduct);
    return false;
  }

  // Helper: Safely set cell input and VERIFY that the value is stored before proceeding
  async function setAndVerifyCell(rowIndex, cellSelector, headerKeywords, value, colName, timing) {
    if (value === undefined || value === null) return false;

    const formattedVal = typeof value === 'number'
      ? (value % 1 === 0 ? Math.round(value).toString() : Number(value.toFixed(2)).toString())
      : value.toString();
    const cleanTarget = formattedVal.replace(/[.,\s%]/g, '');
    const targetNum = typeof value === 'number' ? value : parseFloat(formattedVal.replace(',', '.'));
    const isNumeric = !isNaN(targetNum);

    function checkCellMatches(raw) {
      if (!raw) return false;
      const clean = raw.trim().replace(/[.,\s%]/g, '');
      if (clean === cleanTarget) return true;
      if (isNumeric) {
        const parsed = parseOdooNumber(raw);
        if (!isNaN(parsed)) {
          const tol = colName.toLowerCase().includes('price') ? Math.max(2, Math.abs(targetNum) * 0.0005) : 0.05;
          if (Math.abs(parsed - targetNum) <= tol) return true;
        }
        return false;
      }
      return clean.includes(cleanTarget);
    }

    for (let attempt = 1; attempt <= timing.retries; attempt++) {
      throwIfAbortedOrNavigated();
      dismissDiscardModal();

      // ALWAYS query fresh row from DOM to prevent detached node reference
      const rows = getOrderLineRows();
      const row = rows[rowIndex];
      if (!row) {
        await sleep(300);
        continue;
      }

      const fieldMatch = cellSelector.match(/name="([^"]+)"/);
      const fieldName = fieldMatch ? fieldMatch[1] : null;
      let cell = row.querySelector(cellSelector) || findCellByColumnHeader(row, headerKeywords, fieldName);
      if (!cell) {
        await sleep(300);
        continue;
      }

      // Check if already contains the target value (and not red invalid)
      const currentRaw = (cell.querySelector('input')?.value || cell.innerText || '').trim();
      const isCellInvalid = cell.classList.contains('o_field_invalid') || !!cell.querySelector('.o_field_invalid');
      if (!isCellInvalid && checkCellMatches(currentRaw)) {
        logMessage(`✓ Kolom ${colName} [${formattedVal}] terverifikasi`);
        return true;
      }

      // Activate cell
      cell.click();
      await sleep(200);

      let input = cell.querySelector('input');
      if (!input) {
        cell.dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
        await sleep(200);
        input = cell.querySelector('input');
      }

      if (input && (input.tagName === 'INPUT' || input.tagName === 'TEXTAREA')) {
        setInputValueSafely(input, formattedVal, false);
        input.dispatchEvent(new Event('change', { bubbles: true }));
        input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Tab', code: 'Tab', keyCode: 9, bubbles: true }));
        input.dispatchEvent(new Event('blur', { bubbles: true }));
      }

      // Wait for Odoo's onchange RPC (e.g. pricelist recompute on qty change) to finish BEFORE reading back!
      await waitForOdooRpcSettled(Math.min(timing.delayCellInput || 500, 600));
      dismissDiscardModal();

      // Read back from live DOM to VERIFY
      const freshRows = getOrderLineRows();
      const freshRow = freshRows[rowIndex];
      const freshCell = freshRow ? (freshRow.querySelector(cellSelector) || findCellByColumnHeader(freshRow, headerKeywords, fieldName)) : null;
      const verifiedRaw = (freshCell?.querySelector('input')?.value || freshCell?.innerText || '').trim();
      const verifiedInvalid = freshCell && (freshCell.classList.contains('o_field_invalid') || !!freshCell.querySelector('.o_field_invalid'));

      if (!verifiedInvalid && checkCellMatches(verifiedRaw)) {
        logMessage(`✓ Kolom ${colName} [${formattedVal}] tersimpan`);
        return true;
      }

      logMessage(`⏳ Verifikasi ${colName} [${formattedVal}] belum terbaca ("${verifiedRaw}", coba lagi ${attempt}/${timing.retries})...`);
      await sleep(350);
    }

    logMessage(`⚠️ Gagal mengunci kolom ${colName} ke ${formattedVal} (Odoo tidak menyimpan / lambat)`, false, true);
    return false;
  }

  // Helper: Set Taxes field (in PT PO & PT SO, Taxes always = 11%)
  async function setTaxesField(rowIndex, timing, taxTarget = '11%') {
    // 1. First check if cell already has 11% tag BEFORE doing any click
    const initialRows = getOrderLineRows();
    const initialRow = initialRows[rowIndex];
    if (initialRow) {
      const initialCell = initialRow.querySelector('td[name="tax_id"], td[name="taxes_id"], td[data-name="tax_id"], td[data-name="taxes_id"]') 
        || findCellByColumnHeader(initialRow, ['taxes', 'pajak'], 'tax_id')
        || findCellByColumnHeader(initialRow, ['taxes', 'pajak'], 'taxes_id');
      const hasTax = initialCell && (
        initialCell.innerText.includes(taxTarget) || 
        Array.from(initialCell.querySelectorAll('.badge, .o_tag, .badge-pill, .o_badge')).some(b => b.innerText.includes(taxTarget))
      );
      if (hasTax) {
        logMessage(`✓ Taxes sudah ${taxTarget}`);
        return true;
      }
    }

    for (let attempt = 1; attempt <= timing.retries; attempt++) {
      throwIfAbortedOrNavigated();
      dismissDiscardModal();
      await waitForOdooRpcSettled(200);

      const rows = getOrderLineRows();
      const row = rows[rowIndex];
      if (!row) {
        await sleep(250);
        continue;
      }

      // Find Taxes cell
      let cell = row.querySelector('td[name="tax_id"], td[name="taxes_id"], td[data-name="tax_id"], td[data-name="taxes_id"]') 
        || findCellByColumnHeader(row, ['taxes', 'pajak'], 'tax_id')
        || findCellByColumnHeader(row, ['taxes', 'pajak'], 'taxes_id');
      if (!cell) {
        await sleep(250);
        continue;
      }

      // Check again if tag was already added
      const existingTags = Array.from(cell.querySelectorAll('.badge, .o_tag, .badge-pill, .o_badge'));
      if (cell.innerText.includes(taxTarget) || existingTags.some(b => b.innerText.includes(taxTarget))) {
        logMessage(`✓ Taxes terverifikasi: ${taxTarget}`);
        return true;
      }

      // 2. Click cell to open input / tag editor
      cell.click();
      await sleep(200);

      let input = cell.querySelector('input');
      if (!input) {
        cell.dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
        await sleep(200);
        input = cell.querySelector('input');
      }

      if (input && (input.tagName === 'INPUT' || input.tagName === 'TEXTAREA')) {
        input.focus();
        document.execCommand('selectAll', false, null);
        document.execCommand('delete', false, null);
        document.execCommand('insertText', false, taxTarget);
        input.value = taxTarget;
        input.dispatchEvent(new Event('input', { bubbles: true }));
        input.dispatchEvent(new KeyboardEvent('keyup', { bubbles: true }));

        // Check dropdown options with polling
        let taxOption = null;
        for (let wait = 0; wait < 10; wait++) {
          await sleep(200);
          dismissDiscardModal();
          const dropdownOptions = Array.from(document.querySelectorAll('.ui-autocomplete .ui-menu-item, .o-autocomplete--dropdown-menu .dropdown-item'));
          taxOption = dropdownOptions.find(opt => {
            const rect = opt.getBoundingClientRect();
            if (rect.width === 0 && rect.height === 0) return false;
            return opt.innerText.trim().includes(taxTarget) || opt.innerText.trim().includes('11');
          });
          if (taxOption) break;
        }

        if (taxOption) {
          const link = taxOption.querySelector('a') || taxOption;
          link.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
          link.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
          link.click();

          // Close tag editor dropdown & wait for Odoo's onchange_taxes RPC cleanly
          logMessage(`⏳ Menunggu perhitungan PPN 11% Odoo selesai...`);
          await sleep(200);
          input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
          if (document.activeElement && typeof document.activeElement.blur === 'function') {
            document.activeElement.blur();
          }
          await waitForOdooRpcSettled(timing.delayAfterProduct);
          return true;
        } else {
          input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
          if (document.activeElement && typeof document.activeElement.blur === 'function') {
            document.activeElement.blur();
          }
          await sleep(200);
        }
      }

      // Verify cell content
      const freshRows = getOrderLineRows();
      const freshRow = freshRows[rowIndex];
      const freshCell = freshRow ? (freshRow.querySelector('td[name="tax_id"], td[name="taxes_id"], td[data-name="tax_id"], td[data-name="taxes_id"]') || findCellByColumnHeader(freshRow, ['taxes', 'pajak'], 'tax_id') || findCellByColumnHeader(freshRow, ['taxes', 'pajak'], 'taxes_id')) : null;
      if (freshCell && (freshCell.innerText.includes(taxTarget) || Array.from(freshCell.querySelectorAll('.badge, .o_tag')).some(b => b.innerText.includes(taxTarget)))) {
        logMessage(`✓ Taxes terverifikasi: ${taxTarget}`);
        return true;
      }

      await sleep(300);
    }
    return false;
  }

  // Helper: Clear Taxes field (in PT SO & CV SO, Taxes must be empty!)
  async function clearTaxesField(rowIndex, timing) {
    for (let attempt = 1; attempt <= timing.retries; attempt++) {
      throwIfAbortedOrNavigated();
      dismissDiscardModal();
      await waitForOdooRpcSettled(200);

      const rows = getOrderLineRows();
      const row = rows[rowIndex];
      if (!row) {
        await sleep(250);
        continue;
      }

      // Find Taxes cell (in Sales it is name="tax_id", in Purchase it is name="taxes_id")
      let cell = row.querySelector('td[name="tax_id"], td[name="taxes_id"], td[data-name="tax_id"], td[data-name="taxes_id"]') 
        || findCellByColumnHeader(row, ['taxes', 'pajak'], 'tax_id')
        || findCellByColumnHeader(row, ['taxes', 'pajak'], 'taxes_id');
      if (!cell) {
        await sleep(250);
        continue;
      }

      // 1. Check if already empty
      const badges = Array.from(cell.querySelectorAll('.badge, .o_tag, .badge-pill, .o_badge'));
      const textHasTax = cell.innerText.includes('%') || cell.innerText.toLowerCase().includes('tax');
      if (badges.length === 0 && !textHasTax) {
        logMessage(`✓ Taxes baris ${rowIndex + 1} sudah kosong`);
        return true;
      }

      // 2. Click all delete buttons (x) on badges
      let clickedAny = false;
      for (const b of badges) {
        const delBtn = b.querySelector('.o_delete, .fa-times, .close, a, i') || b;
        delBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
        delBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
        delBtn.click();
        clickedAny = true;
        await sleep(150);
      }

      // 3. If badges still remain, activate cell to open tag editor
      const remainingBeforeEdit = Array.from(cell.querySelectorAll('.badge, .o_tag'));
      if (remainingBeforeEdit.length > 0) {
        cell.click();
        await sleep(200);

        // Click delete buttons inside activated cell
        const editDelBtns = Array.from(cell.querySelectorAll('.o_delete, .fa-times, .close, a, i'));
        for (const db of editDelBtns) {
          db.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
          db.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
          db.click();
          await sleep(150);
        }

        // If input field is present, select and clear / backspace
        const input = cell.querySelector('input');
        if (input) {
          input.focus();
          input.value = '';
          input.dispatchEvent(new Event('input', { bubbles: true }));
          input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Backspace', code: 'Backspace', keyCode: 8, bubbles: true }));
          await sleep(100);
          input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
          if (document.activeElement && typeof document.activeElement.blur === 'function') {
            document.activeElement.blur();
          }
        }
      }

      // Wait for Odoo onchange
      await waitForOdooRpcSettled(timing.delayCellInput || 500);
      dismissDiscardModal();

      // Read back to verify
      const freshRows = getOrderLineRows();
      const freshRow = freshRows[rowIndex];
      const freshCell = freshRow ? (freshRow.querySelector('td[name="tax_id"], td[name="taxes_id"]') || findCellByColumnHeader(freshRow, ['taxes', 'pajak'])) : null;
      const freshBadges = freshCell ? Array.from(freshCell.querySelectorAll('.badge, .o_tag')) : [];
      if (freshBadges.length === 0 && (!freshCell || !freshCell.innerText.includes('%'))) {
        logMessage(`✓ Taxes baris ${rowIndex + 1} bersih (tanpa PPN)`);
        return true;
      }

      await sleep(300);
    }
    return false;
  }

  // Fill product order lines in Odoo table with strict step-by-step verification
  async function fillOrderLines(items, mode) {
    const timing = getTimingSettings();
    const isPtPo = (mode === 'PT_PO');
    const isCvSo = (mode === 'CV_SO');
    let successfulRows = 0;
    logMessage(`⚙️ Menggunakan ${timing.name} (Verifikasi ketat per kolom)...`);

    for (let i = 0; i < items.length; i++) {
      dismissOdooModals();

      const item = items[i];
      if (item.isBonus === true || (item.productName && item.productName.toUpperCase().includes('(BONUS)'))) {
        logMessage(`ℹ️ Melewati baris (${item.productName}) karena berstatus BONUS.`);
        continue;
      }
      // Full registered name from Master Barang (e.g. [PRODUK LK] BRS 13 PCS 500 g LK)
      const registeredOdooName = (item.odooProductName && item.odooProductName.trim().length > 0)
        ? item.odooProductName.trim()
        : '';
      const fallbackName = (item.productName && item.productName.trim().length > 0)
        ? item.productName.trim()
        : '';
      const exactOdooName = registeredOdooName || fallbackName;

      // Quantity in Odoo is always QTY (Packs/Pieces), NOT Karton!
      const qty = (item.quantityPack !== undefined && item.quantityPack !== null)
        ? item.quantityPack
        : ((item.qty !== undefined && item.qty !== null) ? item.qty : item.quantityCarton);
      
      // Determine unit price based on mode
      let price = item.pricePoSo || item.priceUnit;
      if (mode === 'PT_SO') {
        price = item.priceSalePrePpn || (item.priceUnit / 1.11);
      }

      // Clean name to type: strip leading [bracket] prefix (e.g. "[PRODUK LK] BRS Merah 24 PCS @ 500 g LK" -> "BRS Merah 24 PCS @ 500 g LK")
      const exactCleanName = exactOdooName.replace(/^\[.*?\]\s*/, '').replace(/\s+/g, ' ').trim();

      // Extract core query tokens for intelligent fallback (e.g. "BRS Merah 24", "BRS 13", "BRS ORI 7", "Rolade Ayam")
      const rawWords = exactCleanName.split(/\s+/);
      const cutIndex = rawWords.findIndex(w => ['pcs', '@', 'pack', '500g', '1000g', '250g', '500', '1000', '250'].includes(w.toLowerCase()));
      const coreTokens = (cutIndex > 0) ? rawWords.slice(0, cutIndex) : rawWords.slice(0, 3);
      const coreQuery = coreTokens.join(' ');

      const targetLower = exactOdooName.toLowerCase().trim();
      const registeredLower = registeredOdooName.toLowerCase().trim();
      const fallbackLower = fallbackName.toLowerCase().trim();
      const isExplicitJadi = targetLower.includes('[produk jadi]');
      // In PT PO, PT SO, and CV SO: ALWAYS prioritize [PRODUK LK] and strictly forbid [PRODUK JADI]
      const preferLk = !isExplicitJadi;

      // Distinguishing keywords that MUST be in the product
      const noiseWords = ['pcs', 'pack', 'g', 'gram', 'kg', 'dan', 'yang', 'atau', '@', 'mbg', 'coklat'];
      const keyTokens = exactOdooName
        .replace(/^\[.*?\]\s*/, '')
        .toLowerCase()
        .split(/[\s@()\-]+/)
        .filter(t => t.length > 0 && !noiseWords.includes(t));

      const cleanTarget = targetLower.replace(/[\(\)@\-\[\]]/g, ' ').replace(/\s+/g, ' ').trim();
      const cleanRegistered = registeredLower ? registeredLower.replace(/[\(\)@\-\[\]]/g, ' ').replace(/\s+/g, ' ').trim() : '';
      const targetCore = targetLower.replace(/^\[.*?\]\s*/, '').replace(/\s+/g, ' ').trim();
      const registeredCore = registeredLower ? registeredLower.replace(/^\[.*?\]\s*/, '').replace(/\s+/g, ' ').trim() : '';

      // Helper function to score dropdown candidates with strict product identity constraints
      function scoreCandidate(optText) {
        if (!optText) return -1;
        let score = 0;
        const txt = optText.toLowerCase().trim();

        // 1. NEVER pick create or search more options
        if (txt.startsWith('create ') || txt.startsWith('buat ') || txt.includes('search more') || txt.includes('cari lebih banyak')) {
          return -1;
        }

        // 2. STRICT RULE: In PT PO and CV SO, STRICTLY FORBID [PRODUK JADI] and REQUIRE [PRODUK LK]
        if (preferLk) {
          if (txt.includes('[produk jadi]')) return -1;
          if (!txt.includes('[produk lk]')) return -1;
        }

        // 3. HIGHEST PRIORITY: Exact match with registered name from Master Barang
        if (registeredLower && txt === registeredLower) {
          return 10000;
        }
        if (targetLower && txt === targetLower) {
          return 9000;
        }

        // 4. Normalized exact match (ignoring brackets, punctuation, and extra whitespace)
        const cleanOpt = txt.replace(/[\(\)@\-\[\]]/g, ' ').replace(/\s+/g, ' ').trim();
        if (cleanRegistered && cleanOpt === cleanRegistered) {
          return 8000;
        }
        if (cleanTarget && cleanOpt === cleanTarget) {
          return 7500;
        }

        // 5. Compare core name (without bracket prefix)
        const optCore = txt.replace(/^\[.*?\]\s*/, '').replace(/\s+/g, ' ').trim();
        if (registeredCore && optCore === registeredCore) {
          return 7000;
        }
        if (targetCore && optCore === targetCore) {
          return 6500;
        }

        // 6. Substring match of clean core
        if (registeredCore && optCore.includes(registeredCore)) {
          return 6000;
        }
        if (targetCore && optCore.includes(targetCore)) {
          return 5500;
        }

        // 7. PRODUCT IDENTITY & ATTRIBUTE CONSTRAINTS:
        // A. Primary Product Category Constraint
        const primaryCategories = [
          { key: 'rolade', aliases: ['rolade', 'rollade'] },
          { key: 'brs', aliases: ['brs'] },
          { key: 'bakso', aliases: ['bakso', 'baso'] },
          { key: 'sosis', aliases: ['sosis'] },
          { key: 'kornet', aliases: ['kornet', 'corned'] },
          { key: 'nugget', aliases: ['nugget'] },
          { key: 'jari', aliases: ['jari'] },
          { key: 'miniku', aliases: ['miniku'] },
        ];

        for (const cat of primaryCategories) {
          const targetHasCat = cat.aliases.some(a => targetLower.includes(a) || fallbackLower.includes(a));
          const optHasCat = cat.aliases.some(a => txt.includes(a));
          if (targetHasCat && !optHasCat) return -1; // Target is Rolade, candidate is not!
          if (!targetHasCat && optHasCat) return -1; // Target is NOT Jari-Jari, candidate is Jari-Jari!
        }

        // B. Meat Type & Flavor Variant Constraint (Ayam vs Sapi vs Ori/Coklat vs Merah)
        const targetHasSapi = targetLower.includes('sapi') || fallbackLower.includes('sapi');
        const targetHasAyam = targetLower.includes('ayam') || fallbackLower.includes('ayam');
        const targetHasOriOrCoklat = targetLower.includes('ori') || targetLower.includes('coklat') || fallbackLower.includes('ori') || fallbackLower.includes('coklat');
        const targetHasMerah = targetLower.includes('merah') || fallbackLower.includes('merah');

        const optHasSapi = txt.includes('sapi');
        const optHasAyam = txt.includes('ayam');
        const optHasOri = txt.includes('ori');
        const optHasMerah = txt.includes('merah');

        // If target specifies Sapi, candidate MUST have Sapi and CANNOT have Ayam
        if (targetHasSapi && (!optHasSapi || optHasAyam)) return -1;

        // If target specifies Ayam, candidate MUST have Ayam and CANNOT have Sapi
        if (targetHasAyam && (!optHasAyam || optHasSapi)) return -1;

        // CRITICAL: If target does NOT specify Ayam, candidate MUST NOT have Ayam!
        // This strictly prevents BRS Coklat / BRS Ori from ever selecting BRS Ayam!
        if (!targetHasAyam && optHasAyam) return -1;

        // CRITICAL: Merah constraint!
        // If target specifies Merah, candidate MUST have Merah and CANNOT have Ayam/Sapi
        if (targetHasMerah && (!optHasMerah || optHasAyam || optHasSapi)) return -1;
        // If target does NOT specify Merah, candidate MUST NOT have Merah!
        // This strictly prevents BRS Coklat / BRS Ori from ever selecting BRS Merah!
        if (!targetHasMerah && optHasMerah) return -1;
        if (targetHasMerah && optHasMerah) score += 3000;

        // If target specifies Ori or Coklat, strictly forbid Ayam/Merah and give Ori a massive bonus
        if (targetHasOriOrCoklat) {
          if (optHasAyam || optHasMerah) return -1;
          if (optHasOri) score += 3000;
        }

        // C. Variant Number Constraint (7 vs 13 vs 24 vs 30 vs 6)
        const variantNumbers = ['7', '13', '24', '30', '6'];
        for (const num of variantNumbers) {
          const numRegex = new RegExp(`(?:^|\\D)${num}(?:s|pcs|pack)?(?:\\D|$)`, 'i');
          const targetHasNum = numRegex.test(targetLower) || numRegex.test(fallbackLower);
          const optHasNum = numRegex.test(txt);
          if (targetHasNum && !optHasNum) return -1;
          if (!targetHasNum && optHasNum) {
            if (variantNumbers.some(n => {
              const r = new RegExp(`(?:^|\\D)${n}(?:s|pcs|pack)?(?:\\D|$)`, 'i');
              return r.test(targetLower) || r.test(fallbackLower);
            })) {
              return -1;
            }
          }
        }

        // D. Weight / Gram Variant Constraint (250 vs 500 vs 1000)
        // E.g. Rolade Ayam 250 g vs Rolade Ayam 1000 g
        const weightVariants = ['250', '500', '1000'];
        for (const w of weightVariants) {
          const wRegex = new RegExp(`(?:^|\\D)${w}\\s*(?:g|gram|kg)?(?:\\D|$)`, 'i');
          const targetHasWeight = wRegex.test(targetLower) || wRegex.test(fallbackLower);
          const optHasWeight = wRegex.test(txt);
          if (targetHasWeight && !optHasWeight) return -1;
          if (!targetHasWeight && optHasWeight) {
            if (weightVariants.some(otherW => {
              if (otherW === w) return false;
              const r = new RegExp(`(?:^|\\D)${otherW}\\s*(?:g|gram|kg)?(?:\\D|$)`, 'i');
              return r.test(targetLower) || r.test(fallbackLower);
            })) {
              return -1;
            }
          }
        }

        // D. Calculate Score based on matching distinctive tokens
        let matchedTokens = 0;

        for (const tok of keyTokens) {
          if (['lk', 'produk', 'pcs', 'g', 'gram', '500', '250', '1000'].includes(tok)) continue;
          if (txt.includes(tok)) {
            score += 25;
            matchedTokens++;
          } else if (tok.endsWith('s') && txt.includes(tok.slice(0, -1))) {
            score += 20;
            matchedTokens++;
          }
        }

        // CRITICAL: Must have at least 1 matched distinctive product token!
        if (matchedTokens === 0) {
          return -1;
        }

        // Extra bonus for [PRODUK LK] if preferLk
        if (preferLk && txt.includes('[produk lk]')) {
          score += 500;
        }

        return score;
      }

      // Neutralize active row/cell edit mode safely before checking or editing
      function releaseRowFocus() {
        const ae = document.activeElement;
        if (ae && (ae.tagName === 'INPUT' || ae.tagName === 'TEXTAREA')) {
          ae.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
          if (typeof ae.blur === 'function') ae.blur();
        }
      }

      // Inspect current row DOM values vs target item (no RPC wait, instant read!)
      function inspectRowState(row) {
        if (!row) {
          return { exists: false, productOk: false, qtyOk: false, priceOk: false, discOk: false, taxOk: false, hasInvalid: true, allOk: false };
        }
        const prodCell = row.querySelector('td[name="product_id"], td[data-name="product_id"]') || findCellByColumnHeader(row, ['product', 'produk', 'barang']);
        const qtyCell = row.querySelector('td[name="product_qty"], td[data-name="product_qty"], td[name="product_uom_qty"], td[data-name="product_uom_qty"]') || findCellByColumnHeader(row, ['quantity', 'qty', 'kuantitas', 'jumlah']);
        const priceCell = row.querySelector('td[name="price_unit"], td[data-name="price_unit"]') || findCellByColumnHeader(row, ['unit price', 'harga', 'price']);
        const discCell = row.querySelector('td[name="discount"], td[data-name="discount"]') || findCellByColumnHeader(row, ['disc', 'discount', 'diskon']);
        const taxCell = row.querySelector('td[name="tax_id"], td[name="taxes_id"], td[data-name="tax_id"], td[data-name="taxes_id"]') || findCellByColumnHeader(row, ['taxes', 'pajak']);

        const prodText = (prodCell?.querySelector('input')?.value || prodCell?.innerText || '').trim();
        const productOk = prodText.length > 3 && !prodText.toLowerCase().includes('add a product') && scoreCandidate(prodText) > 0;

        const qtyRaw = (qtyCell?.querySelector('input')?.value || qtyCell?.innerText || '').trim();
        const qtyNum = parseOdooNumber(qtyRaw);
        const qtyOk = !isNaN(qtyNum) && Math.abs(qtyNum - qty) <= 0.05;

        const priceRaw = (priceCell?.querySelector('input')?.value || priceCell?.innerText || '').trim();
        const priceNum = parseOdooNumber(priceRaw);
        const targetRoundedPrice = Math.round(price);
        const priceTol = Math.max(2, Math.abs(targetRoundedPrice) * 0.0005);
        const priceOk = !isNaN(priceNum) && Math.abs(priceNum - targetRoundedPrice) <= priceTol;

        let discOk = true;
        if (mode === 'PT_SO') {
          const targetDisc = Number(item.discountPercent !== undefined && item.discountPercent !== null ? item.discountPercent : (item.discount || 0));
          const discRaw = (discCell?.querySelector('input')?.value || discCell?.innerText || '0').trim();
          const discNum = parseOdooNumber(discRaw || '0');
          discOk = !isNaN(discNum) && Math.abs(discNum - targetDisc) <= 0.1;
        }

        const taxText = (taxCell?.innerText || '').trim();
        const taxBadges = taxCell ? Array.from(taxCell.querySelectorAll('.badge, .o_tag, .badge-pill, .o_badge')) : [];
        const taxOk = !taxCell || taxText.includes('11') || taxBadges.some(b => b.innerText.includes('11'));
        const hasInvalid = !!row.querySelector('.o_field_invalid');

        return {
          exists: true,
          prodText,
          qtyNum,
          priceNum,
          productOk,
          qtyOk,
          priceOk,
          discOk,
          taxOk,
          hasInvalid,
          allOk: productOk && qtyOk && priceOk && discOk && taxOk && !hasInvalid
        };
      }

      // SMART RESUME GUARD: Skip ONLY if Product, Qty, Price, Disc, AND Tax ALL match & row is valid!
      const currentTableRows = getOrderLineRows();
      let skipProductPick = false;
      if (currentTableRows.length > i) {
        const st = inspectRowState(currentTableRows[i]);
        if (st.allOk) {
          logMessage(`✓ Baris ${i + 1}/${items.length} sudah 100% sesuai ("${st.prodText}").`);
          successfulRows++;
          continue;
        }
        if (st.productOk) {
          skipProductPick = true;
          logMessage(`🔧 Baris ${i + 1}/${items.length} produk cocok ("${st.prodText}"), memperbaiki kolom yg belum sesuai...`);
        } else if (st.prodText && !st.prodText.toLowerCase().includes('add a product')) {
          logMessage(`⚠️ Baris ${i + 1} saat ini "${st.prodText}" (tidak cocok). Mengganti ke produk yang sesuai...`);
        }
      }

      if (!skipProductPick) {
        logMessage(`📦 Baris ${i + 1}/${items.length}: Membuka baris untuk "${exactOdooName}"...`);

        // 1. ADD / VERIFY ROW
        const activeRow = await addNewRowWithVerification(i, timing);
        if (!activeRow) {
          logMessage(`❌ Gagal membuka baris ke-${i + 1}. Menghentikan proses.`, false, true);
          return successfulRows;
        }

        // 2. FILL PRODUCT
        let prodCell = activeRow.querySelector('td[name="product_id"], td[data-name="product_id"]')
          || findCellByColumnHeader(activeRow, ['product', 'produk', 'barang']);

        if (prodCell) {
          prodCell.click();
          await sleep(250);
        }

        let prodInput = activeRow.querySelector('td[name="product_id"] input, td[data-name="product_id"] input')
          || activeRow.querySelector('input')
          || document.activeElement;

        const searchQueries = [];
        function addQuery(q) {
          if (!q) return;
          const trimmed = q.replace(/\s+/g, ' ').trim();
          if (trimmed.length > 0 && !searchQueries.includes(trimmed)) {
            searchQueries.push(trimmed);
          }
        }

        if (registeredOdooName) {
          addQuery(registeredOdooName);
          const cleanReg = registeredOdooName.replace(/^\[.*?\]\s*/, '').trim();
          addQuery(cleanReg);
          const regWords = cleanReg.split(/\s+/);
          const cut = regWords.findIndex(w => ['pcs', '@', 'pack', '500g', '250g', '1000g', '500', '250', '1000'].includes(w.toLowerCase()));
          const coreReg = (cut > 0) ? regWords.slice(0, cut).join(' ') : regWords.slice(0, 3).join(' ');
          if (coreReg) {
            addQuery(coreReg);
            if (preferLk) addQuery(`[PRODUK LK] ${coreReg}`);
          }
        }

        if (fallbackLower.includes('brs') || targetLower.includes('brs')) {
          if (targetLower.includes('7') || fallbackLower.includes('7')) {
            addQuery('[PRODUK LK] BRS ORI 7 PCS 500 g LK');
            addQuery('BRS ORI 7 PCS 500 g LK');
            addQuery('BRS ORI 7');
            if (preferLk) addQuery('[PRODUK LK] BRS ORI 7');
            addQuery('BRS 7');
            if (preferLk) addQuery('[PRODUK LK] BRS 7');
          } else if (targetLower.includes('13') || fallbackLower.includes('13')) {
            addQuery('BRS 13');
            if (preferLk) addQuery('[PRODUK LK] BRS 13');
          } else if (targetLower.includes('24') || fallbackLower.includes('24')) {
            const isMerah = targetLower.includes('merah') || fallbackLower.includes('merah');
            if (isMerah) {
              addQuery('[PRODUK LK] BRS Merah 24 PCS @ 500 g LK');
              addQuery('[PRODUK LK] BRS Merah 24');
              addQuery('BRS Merah 24');
              addQuery('BRS Merah');
            } else {
              addQuery('[PRODUK LK] BRS 24 PCS @ 500 g LK');
              addQuery('[PRODUK LK] BRS 24');
              addQuery('BRS 24');
            }
          } else if (targetLower.includes('30') || fallbackLower.includes('30')) {
            addQuery('BRS 30');
            if (preferLk) addQuery('[PRODUK LK] BRS 30');
          } else if (targetLower.includes('6') || fallbackLower.includes('6')) {
            addQuery('BRS 6');
            if (preferLk) addQuery('[PRODUK LK] BRS 6');
          }
        }

        if (fallbackLower.includes('rolade') || fallbackLower.includes('rollade') || targetLower.includes('rolade') || targetLower.includes('rollade')) {
          const isAyam = targetLower.includes('ayam') || fallbackLower.includes('ayam');
          const isSapi = targetLower.includes('sapi') || fallbackLower.includes('sapi');
          const meat = isAyam ? 'Ayam' : (isSapi ? 'Sapi' : '');
          const has250 = targetLower.includes('250') || fallbackLower.includes('250');
          const has1000 = targetLower.includes('1000') || fallbackLower.includes('1000');
          const weight = has250 ? '250' : (has1000 ? '1000' : '');

          if (meat) {
            if (weight) {
              addQuery(`[PRODUK LK] Rolade ${meat} ${weight} g LK`);
              addQuery(`[PRODUK LK] Rolade ${meat} ${weight}`);
              addQuery(`Rolade ${meat} ${weight}`);
            }
            addQuery(`[PRODUK LK] Rolade ${meat}`);
            addQuery(`Rolade ${meat}`);
          }
        }

        const normalizedExact = exactCleanName.replace(/rollade/gi, 'Rolade').replace(/\(.*?\)/g, '').trim();
        addQuery(normalizedExact);
        const normalizedCore = coreQuery.replace(/rollade/gi, 'Rolade').replace(/\(.*?\)/g, '').trim();
        if (normalizedCore) {
          addQuery(normalizedCore);
          if (preferLk) addQuery(`[PRODUK LK] ${normalizedCore}`);
        }

        let matchedItem = null;

        if (prodInput && prodInput.tagName === 'INPUT') {
          for (const query of searchQueries) {
            if (matchedItem) break;
            throwIfAbortedOrNavigated();
            logMessage(`🔍 Mencari produk: "${query}"...`);

            setInputValueSafely(prodInput, query, true);

            const pollStart = Date.now();
            for (let attempt = 0; attempt < 16 || (isConnectionLostState() && Date.now() - pollStart < 35000); attempt++) {
              throwIfAbortedOrNavigated();
              await sleep(250);
              dismissDiscardModal();

              const dropdownOptions = Array.from(document.querySelectorAll('.ui-autocomplete .ui-menu-item:not(.o_m2o_dropdown_option), .o-autocomplete--dropdown-menu .dropdown-item, ul.ui-autocomplete li.ui-menu-item'))
                .filter(opt => {
                  const rect = opt.getBoundingClientRect();
                  return rect.width > 0 && rect.height > 0 && opt.style.display !== 'none';
                });

              if (dropdownOptions.length > 0) {
                const scored = dropdownOptions.map(opt => ({
                  opt,
                  text: opt.innerText.trim(),
                  score: scoreCandidate(opt.innerText)
                })).filter(x => x.score > 0);

                scored.sort((a, b) => b.score - a.score);
                if (scored.length > 0) {
                  if (prodInput.classList.contains('ui-autocomplete-loading') && attempt < 3) {
                    await sleep(250);
                    continue;
                  }
                  matchedItem = scored[0].opt;
                  logMessage(`🎯 Menemukan kecocokan: "${scored[0].text}" (Skor: ${scored[0].score})`);
                  break;
                }
              }
            }
          }

          if (matchedItem) {
            logMessage(`✓ Memilih: ${matchedItem.innerText.trim().substring(0, 35)}...`);
            const link = matchedItem.querySelector('a') || matchedItem;
            link.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true, view: window }));
            link.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
            link.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
            link.click();
            matchedItem.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window }));
            matchedItem.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window }));
            matchedItem.click();

            try {
              if (window.jQuery && window.jQuery(matchedItem).data('ui-autocomplete-item')) {
                const itemData = window.jQuery(matchedItem).data('ui-autocomplete-item');
                window.jQuery(prodInput).trigger(window.jQuery.Event('autocompleteselect', { item: itemData }));
              }
            } catch (_) {}

            logMessage(`⏳ Menunggu Odoo memuat data produk #${i + 1}...`);
            await waitForProductOnchange(i, keyTokens, timing);
            await waitForOdooRpcSettled(250);
            dismissDiscardModal();
          } else {
            logMessage(`❌ Opsi [PRODUK LK] "${exactOdooName}" tidak muncul di dropdown. Proses berhenti di baris ${i + 1}.`, false, true);
            const trashBtn = activeRow.querySelector('.o_list_record_delete, .fa-trash-o, .fa-trash, button[name="delete"]');
            if (trashBtn) {
              trashBtn.click();
              await sleep(300);
              await waitForOdooRpcSettled(300);
            } else {
              releaseRowFocus();
            }
            return successfulRows;
          }
        } else {
          logMessage(`⚠️ Input produk baris ke-${i + 1} tidak ditemukan. Proses berhenti.`, false, true);
          return successfulRows;
        }
      }

      // Helper to fill & verify Qty, Price, Disc, and passive Tax check for row i
      async function fillAndVerifyColumnsForRow() {
        releaseRowFocus();
        // 3. SET QUANTITY & WAIT FOR ODOO PRICELIST RPC BEFORE TOUCHING PRICE!
        logMessage(`✏️ Mengisi Qty: ${qty} Units...`);
        const qtyOk = await setAndVerifyCell(
          i,
          'td[name="product_qty"], td[data-name="product_qty"], td[name="product_uom_qty"], td[data-name="product_uom_qty"]',
          ['quantity', 'qty', 'kuantitas', 'jumlah'],
          qty,
          'Quantity',
          timing
        );
        // Critical: wait for Odoo's product_uom_qty onchange RPC so pricelist default doesn't overwrite Unit Price right after!
        await waitForOdooRpcSettled(Math.min(timing.delayCellInput || 500, 500));

        // 4. SET UNIT PRICE & VERIFY
        logMessage(`✏️ Mengisi Harga: Rp ${Math.round(price).toLocaleString('id-ID')}...`);
        const priceOk = await setAndVerifyCell(
          i,
          'td[name="price_unit"], td[data-name="price_unit"]',
          ['unit price', 'harga', 'price'],
          Math.round(price),
          'Unit Price',
          timing
        );

        // 5. DISCOUNT (%): In PT SO, follow invoice discount; in PT PO & CV SO, no discount
        let discOk = true;
        if (mode === 'PT_SO') {
          const discVal = Number(item.discountPercent !== undefined && item.discountPercent !== null ? item.discountPercent : (item.discount || 0));
          if (discVal > 0) {
            logMessage(`✏️ Mengisi Diskon: ${discVal}%...`);
            discOk = await setAndVerifyCell(
              i,
              'td[name="discount"], td[data-name="discount"]',
              ['disc', 'discount', 'diskon'],
              discVal,
              'Discount (%)',
              timing
            );
            await waitForOdooRpcSettled(300);
          } else {
            logMessage(`✓ Diskon baris ${i + 1}: 0%`);
          }
        }

        // 6. TAXES: Otomatis dari Odoo Fiva (PT PO, PT SO, CV SO) -> HANYA cek, isi cadangan hanya bila benar-benar kosong setelah RPC selesai
        await waitForOdooRpcSettled(350);
        const rowsBeforeTax = getOrderLineRows();
        const stTax = inspectRowState(rowsBeforeTax[i]);
        if (!stTax.taxOk && (isPtPo || mode === 'PT_SO')) {
          logMessage(`✏️ Taxes 11% belum muncul otomatis di baris ${i + 1}, mengisi cadangan...`);
          await setTaxesField(i, timing, '11%');
          await waitForOdooRpcSettled(350);
        }

        releaseRowFocus();
        await waitForOdooRpcSettled(timing.delayAfterRowCommit);
        dismissOdooModals();
        return qtyOk && priceOk && discOk;
      }

      let colsOk = await fillAndVerifyColumnsForRow();
      let postState = inspectRowState(getOrderLineRows()[i]);

      // Instant micro-repair on same row if late Odoo RPC reverted Qty/Price/Disc!
      if (!colsOk || !postState.allOk) {
        logMessage(`🔄 Baris ${i + 1} belum terkunci penuh, memperbaiki ulang kolom yg meleset...`);
        await fillAndVerifyColumnsForRow();
        postState = inspectRowState(getOrderLineRows()[i]);
      }

      if (postState.allOk) {
        successfulRows++;
        logMessage(`✅ Baris ${i + 1}/${items.length} selesai & tervalidasi.`);
      } else {
        const failParts = [];
        if (!postState.productOk) failParts.push('Produk');
        if (!postState.qtyOk) failParts.push(`Qty (${postState.qtyNum} ≠ ${qty})`);
        if (!postState.priceOk) failParts.push(`Harga (${postState.priceNum} ≠ ${Math.round(price)})`);
        if (!postState.discOk) failParts.push('Diskon');
        if (!postState.taxOk) failParts.push('Tax 11%');
        if (postState.hasInvalid) failParts.push('Kotak Merah');
        logMessage(`⚠️ Baris ${i + 1} masih bermasalah [${failParts.join(', ')}].`, false, true);
      }
    }
    return successfulRows;
  }

  // Fast DOM Audit + Delta-Only Repair (checks header + every item qty/price/disc/tax vs "Siapkan ke Odoo" payload)
  async function scanAndRepairOrder(mode, options = {}) {
    const { maxRepairPasses = 2, checkOtherInfo = true } = options;
    const p = currentPayload;
    if (!p || !Array.isArray(p.items)) {
      return { ok: false, issues: ['Payload tidak ditemukan'], verifiedCount: 0 };
    }

    const effectiveItems = p.items.filter(it => {
      const isBonus = it.isBonus === true ||
        (it.productName && it.productName.toUpperCase().includes('(BONUS)')) ||
        (it.priceUnit === 0 && (it.pricePoSo === 0 || !it.pricePoSo) && it.subtotal === 0);
      return !isBonus;
    });

    function checkVisibleOrderLines() {
      const rows = getOrderLineRows();
      const rowIssues = [];
      let validCount = 0;

      for (let i = 0; i < effectiveItems.length; i++) {
        const item = effectiveItems[i];
        const qty = (item.quantityPack !== undefined && item.quantityPack !== null)
          ? item.quantityPack
          : ((item.qty !== undefined && item.qty !== null) ? item.qty : item.quantityCarton);
        let price = item.pricePoSo || item.priceUnit;
        if (mode === 'PT_SO') {
          price = item.priceSalePrePpn || (item.priceUnit / 1.11);
        }
        const targetRoundedPrice = Math.round(price);

        const row = rows[i];
        if (!row) {
          rowIssues.push({ index: i, label: `Baris ${i + 1} kosong/belum dibuat`, type: 'missing_row' });
          continue;
        }
        const prodCell = row.querySelector('td[name="product_id"], td[data-name="product_id"]') || findCellByColumnHeader(row, ['product', 'produk', 'barang']);
        const qtyCell = row.querySelector('td[name="product_qty"], td[data-name="product_qty"], td[name="product_uom_qty"], td[data-name="product_uom_qty"]') || findCellByColumnHeader(row, ['quantity', 'qty', 'kuantitas', 'jumlah']);
        const priceCell = row.querySelector('td[name="price_unit"], td[data-name="price_unit"]') || findCellByColumnHeader(row, ['unit price', 'harga', 'price']);
        const discCell = row.querySelector('td[name="discount"], td[data-name="discount"]') || findCellByColumnHeader(row, ['disc', 'discount', 'diskon']);
        const taxCell = row.querySelector('td[name="tax_id"], td[name="taxes_id"], td[data-name="tax_id"], td[data-name="taxes_id"]') || findCellByColumnHeader(row, ['taxes', 'pajak']);

        const prodText = (prodCell?.querySelector('input')?.value || prodCell?.innerText || '').trim();
        const qtyNum = parseOdooNumber(qtyCell?.querySelector('input')?.value || qtyCell?.innerText || '');
        const priceNum = parseOdooNumber(priceCell?.querySelector('input')?.value || priceCell?.innerText || '');
        const targetDisc = mode === 'PT_SO' ? Number(item.discountPercent !== undefined && item.discountPercent !== null ? item.discountPercent : (item.discount || 0)) : 0;
        const discNum = mode === 'PT_SO' ? parseOdooNumber(discCell?.querySelector('input')?.value || discCell?.innerText || '0') : 0;
        const taxText = (taxCell?.innerText || '').trim();
        const taxBadges = taxCell ? Array.from(taxCell.querySelectorAll('.badge, .o_tag, .badge-pill, .o_badge')) : [];

        const missingFields = [];
        if (prodText.length <= 3 || prodText.toLowerCase().includes('add a product') || (prodText.toLowerCase().includes('[produk jadi]') && !(item.odooProductName || '').toLowerCase().includes('[produk jadi]'))) {
          missingFields.push('product');
        }
        if (isNaN(qtyNum) || Math.abs(qtyNum - qty) > 0.05) {
          missingFields.push(`qty(${qtyNum}≠${qty})`);
        }
        const priceTol = Math.max(2, Math.abs(targetRoundedPrice) * 0.0005);
        if (isNaN(priceNum) || Math.abs(priceNum - targetRoundedPrice) > priceTol) {
          missingFields.push(`harga(${priceNum}≠${targetRoundedPrice})`);
        }
        if (mode === 'PT_SO' && (isNaN(discNum) || Math.abs(discNum - targetDisc) > 0.1)) {
          missingFields.push(`disc(${discNum}≠${targetDisc})`);
        }
        if (taxCell && !taxText.includes('11') && !taxBadges.some(b => b.innerText.includes('11'))) {
          missingFields.push('tax11%');
        }
        if (row.querySelector('.o_field_invalid')) {
          missingFields.push('invalid');
        }

        if (missingFields.length > 0) {
          rowIssues.push({ index: i, missingFields, label: `Baris ${i + 1}: ${missingFields.join(', ')}` });
        } else {
          validCount++;
        }
      }

      return { rowIssues, validCount };
    }

    let finalIssues = [];
    let finalVerifiedCount = 0;

    for (let pass = 0; pass <= maxRepairPasses; pass++) {
      await waitForOdooRpcSettled(250);
      finalIssues = [];

      // Clear any lingering open inline input/dropdown focus
      if (document.activeElement && typeof document.activeElement.blur === 'function') {
        document.activeElement.blur();
      }
      dismissOdooModals();

      // 1. Check Header fields (always fast DOM check)
      const headerMissing = [];
      if (mode === 'PT_PO') {
        if (!isMany2OneValid('partner_id', ['vendor', 'rekanan'], ['fivafood'])) headerMissing.push('Vendor');
        const refInput = findFieldInput('partner_ref');
        if (!refInput || !(refInput.value || '').trim()) headerMissing.push('Vendor Ref');
        if (!isMany2OneValid('currency_id', ['currency', 'mata uang'], ['idp'])) headerMissing.push('Currency IDP');
      } else if (mode === 'PT_SO') {
        if (!isMany2OneValid('partner_id', ['customer', 'pelanggan'])) headerMissing.push('Customer');
      } else if (mode === 'CV_SO') {
        if (!isMany2OneValid('partner_id', ['customer', 'pelanggan'], ['putra', 'fiva'])) headerMissing.push('Customer PT PFS');
        if (!isMany2OneValid('partner_shipping_id', ['delivery address', 'alamat pengiriman'])) headerMissing.push('Delivery Address');
      }

      // Check Other Info tab if requested (manual scan or after header issue)
      if (checkOtherInfo || headerMissing.length > 0) {
        if (mode === 'PT_PO') {
          clickTab('Other Information');
          await sleep(250);
          if (!isMany2OneValid('picking_type_id', ['deliver to', 'kirim ke'], ['jawa', 'jateng'])) {
            headerMissing.push('Deliver To (Jateng)');
          }
          clickTab('Products');
          await sleep(250);
        } else if (mode === 'PT_SO' || mode === 'CV_SO') {
          clickTab('Other Info');
          await sleep(250);
          const tagContainer = getTagFieldContainer('tag_ids');
          const tagBadges = getDistinctTagBadges(tagContainer);
          const jokoTags = tagBadges.filter(b => isExactTargetTagText(b.innerText, 'Joko Setiawan'));
          if (jokoTags.length !== 1 || tagBadges.length !== 1) {
            headerMissing.push(jokoTags.length > 1 ? 'Tag Joko Setiawan ganda' : 'Tag Joko Setiawan');
          }
          const expectedAna = mode === 'PT_SO' ? ['pfs', 'jateng'] : ['jateng'];
          if (!isMany2OneValid('analytic_account_id', ['analytic account', 'akun analitis'], expectedAna)) {
            headerMissing.push('Analytic Account');
          }
          const matchedRef = getMatchingPtPoRef();
          if (matchedRef) {
            const curCustRef = (findFieldInput('client_order_ref')?.value || '').trim();
            if (curCustRef !== matchedRef) {
              headerMissing.push('Customer Reference');
            }
          }
          clickTab('Order Lines');
          await sleep(250);
        }
      }

      if (headerMissing.length > 0) {
        headerMissing.forEach(h => finalIssues.push(`Header: ${h}`));
      }

      // Clean up any trailing empty phantom rows leftover after reconnect/retry
      const allRowsNow = getOrderLineRows();
      if (allRowsNow.length > effectiveItems.length) {
        for (let rIdx = allRowsNow.length - 1; rIdx >= effectiveItems.length; rIdx--) {
          const extraRow = allRowsNow[rIdx];
          const extraProd = (extraRow.querySelector('td[name="product_id"], td[data-name="product_id"]')?.innerText || '').trim();
          if (!extraProd || extraProd.toLowerCase().includes('add a product')) {
            const trashBtn = extraRow.querySelector('.o_list_record_delete, .fa-trash-o, .fa-trash, button[name="delete"]');
            if (trashBtn) {
              trashBtn.click();
              await sleep(200);
            }
          }
        }
        await waitForOdooRpcSettled(250);
      }

      // 2. Check Order Lines (Delta-Only!)
      const { rowIssues, validCount } = checkVisibleOrderLines();
      finalVerifiedCount = validCount;
      rowIssues.forEach(ri => finalIssues.push(ri.label));

      // All clean -> return immediately (zero extra delay!)
      if (finalIssues.length === 0) {
        return { ok: true, issues: [], verifiedCount: finalVerifiedCount };
      }

      if (pass === maxRepairPasses) {
        return { ok: false, issues: finalIssues, verifiedCount: finalVerifiedCount };
      }

      // 3. Delta-Only Repair: touch ONLY missing header or mismatched rows!
      logMessage(`🛠️ Auto-Perbaiki (${pass + 1}/${maxRepairPasses}): ${finalIssues.slice(0, 3).join(', ')}...`);
      if (headerMissing.length > 0) {
        await ensureHeaderFields(mode, p, 1);
        if (mode === 'PT_PO') {
          clickTab('Products');
          await sleep(250);
          await waitForOdooRpcSettled(250);
        }
        // Re-check Order Lines on next loop if Deliver To / header changed
      }
      if (rowIssues.length > 0) {
        // fillOrderLines skips every row whose Product+Qty+Price+Disc+Tax already passes!
        await fillOrderLines(effectiveItems, mode);
      }
    }

    return { ok: finalIssues.length === 0, issues: finalIssues, verifiedCount: finalVerifiedCount };
  }

  function maybeAutoCaptureSavedPtPoOnLoad() {
    if (isAutoFillRunning || !currentPayload || !currentPayload.invoiceNo) return;
    if (getMatchingPtPoRef()) return;
    if (!isPurchaseOrderPage()) return;
    const captured = extractSavedPtPoReference();
    if (!captured || !captured.poNumber) return;

    const expectedRef = (currentPayload.vendorRef || `${currentPayload.customerAlias || currentPayload.customerName || ''} ${currentPayload.city || ''}`)
      .toLowerCase().replace(/\s+/g, ' ').trim();
    const capturedRef = (captured.vendorRef || captured.fullReference || '').toLowerCase().replace(/\s+/g, ' ').trim();
    const aliasTok = (currentPayload.customerAlias || currentPayload.customerName || '').toLowerCase().trim();
    const matchesCurrentInvoice = (expectedRef && capturedRef.includes(expectedRef)) || (aliasTok && capturedRef.includes(aliasTok));
    if (!matchesCurrentInvoice) return;

    captured.invoiceNo = String(currentPayload.invoiceNo);
    storePtPoRef(captured);
    logMessage(`🔗 Ref PT PO tersinkron otomatis: ${captured.fullReference}`, true);
  }

  let isSyncingCustomerRef = false;
  async function handlePendingSalesRefSync() {
    if (isAutoFillRunning || isSyncingCustomerRef) return;
    const refText = pendingCustomerRefToApply || getMatchingPtPoRef();
    if (!refText || !isSalesEditableDraftPage()) return;
    // Only auto-apply to a Sales Draft that already has a Customer selected (already filled by L.O.R.A!)
    if (!isMany2OneValid('partner_id', ['customer', 'pelanggan'])) return;
    isSyncingCustomerRef = true;
    try {
      const applied = await applyCustomerReferenceToSalesForm(refText);
      if (applied) {
        pendingCustomerRefToApply = null;
        logMessage(`🔗 Customer Reference otomatis terisi dari PT PO: ${refText} — Aman Klik SAVE!`, true);
      }
    } finally {
      isSyncingCustomerRef = false;
    }
  }

  // Initialize
  setTimeout(() => {
    createFloatingWidget();
    loadStoredPayload();
  }, 1000);

  // Passive capture when user manually clicks Odoo's Save button on PT PO
  document.addEventListener('click', (e) => {
    const saveBtn = e.target && e.target.closest ? e.target.closest('button.o_form_button_save') : null;
    if (!saveBtn || isAutoFillRunning || !isPurchaseOrderPage()) return;
    setTimeout(async () => {
      try {
        await waitForOdooRpcSettled(400, 15000);
        for (let w = 0; w < 16; w++) {
          await sleep(250);
          if (isOdooLoading()) continue;
          const captured = extractSavedPtPoReference();
          if (captured) {
            if (!captured.invoiceNo && currentPayload?.invoiceNo) {
              captured.invoiceNo = String(currentPayload.invoiceNo);
            }
            storePtPoRef(captured);
            logMessage(`🔗 Ref PT PO tertangkap: ${captured.fullReference}`, true);
            break;
          }
        }
      } catch (_) {}
    }, 500);
  }, true);

  // Auto-sync clipboard & pending Customer Reference when switching back to tab/window
  window.addEventListener('focus', () => {
    pasteFromClipboard(false);
    maybeAutoCaptureSavedPtPoOnLoad();
    handlePendingSalesRefSync();
  });
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') {
      pasteFromClipboard(false);
      maybeAutoCaptureSavedPtPoOnLoad();
      handlePendingSalesRefSync();
    }
  });

  // Real-time synchronization across Odoo tabs (new invoice payload, PT PO ref, & auto-save toggle)
  try {
    if (typeof chrome !== 'undefined' && chrome.storage && chrome.storage.onChanged) {
      chrome.storage.onChanged.addListener((changes, areaName) => {
        if (areaName !== 'local') return;
        if (changes.autoSavePtPo && typeof changes.autoSavePtPo.newValue === 'boolean') {
          autoSavePtPoEnabled = changes.autoSavePtPo.newValue;
          const cb = document.getElementById('lucifax-autosave-ptpo');
          if (cb) cb.checked = autoSavePtPoEnabled;
          updateModeLabel();
        }
        if (changes.latestPtPoRef) {
          currentPtPoRef = changes.latestPtPoRef.newValue || null;
          updateInvoiceBox(currentPayload, !!currentPtPoRef);
          const matchedRef = getMatchingPtPoRef();
          if (matchedRef && isSalesEditableDraftPage() && !isAutoFillRunning) {
            pendingCustomerRefToApply = matchedRef;
            if (document.visibilityState === 'visible') {
              handlePendingSalesRefSync();
            }
          }
        }
        if (changes.latestInvoicePayload && changes.latestInvoicePayload.newValue) {
          updateInvoiceBox(changes.latestInvoicePayload.newValue, true);
        }
      });
    }
  } catch (_) {}

  // Listen for direct Ctrl+V paste on the page
  document.addEventListener('paste', (e) => {
    const text = (e.clipboardData || window.clipboardData)?.getData('text');
    if (text && text.includes('LUCIFAX_ODOO_PAYLOAD:')) {
      e.preventDefault();
      applyPayloadText(text, true);
    }
  });

})();
