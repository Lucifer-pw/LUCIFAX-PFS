// Background Service Worker for Lucifax PFS - Odoo Bridge

chrome.runtime.onInstalled.addListener(() => {
  console.log('[Lucifax-Odoo] Extension Installed & Ready');
});

// Listen for messages from content scripts
chrome.runtime.onMessage.addListener((request, sender, sendResponse) => {
  if (request.action === 'STORE_INVOICE_PAYLOAD') {
    chrome.storage.local.get(['latestInvoicePayload', 'latestPtPoRef'], (prev) => {
      const prevInv = prev.latestInvoicePayload?.invoiceNo;
      const newInv = request.payload?.invoiceNo;
      const dataToSet = {
        latestInvoicePayload: request.payload,
        lastUpdated: Date.now()
      };
      // Reset old PT PO Ref when switching to a different Invoice!
      if (prevInv && newInv && String(prevInv) !== String(newInv)) {
        dataToSet.latestPtPoRef = null;
      } else if (prev.latestPtPoRef && newInv && String(prev.latestPtPoRef.invoiceNo) !== String(newInv)) {
        dataToSet.latestPtPoRef = null;
      }
      chrome.storage.local.set(dataToSet, () => {
        console.log('[Lucifax-Odoo] Invoice payload stored:', request.payload.invoiceNo);
        sendResponse({ status: 'OK' });
      });
    });
    return true; // Keep message channel open for async response
  }

  if (request.action === 'GET_INVOICE_PAYLOAD') {
    chrome.storage.local.get(['latestInvoicePayload', 'latestPtPoRef', 'lastUpdated', 'autoSavePtPo'], (result) => {
      sendResponse({
        payload: result.latestInvoicePayload || null,
        ptPoRef: result.latestPtPoRef || null,
        lastUpdated: result.lastUpdated || null,
        autoSavePtPo: result.autoSavePtPo !== false
      });
    });
    return true;
  }

  if (request.action === 'STORE_PT_PO_REF') {
    chrome.storage.local.set({
      latestPtPoRef: request.poRef || null
    }, () => {
      console.log('[Lucifax-Odoo] PT PO Ref stored:', request.poRef?.fullReference || '-');
      sendResponse({ status: 'OK' });
    });
    return true;
  }

  if (request.action === 'SET_AUTO_SAVE_PT_PO') {
    chrome.storage.local.set({ autoSavePtPo: !!request.enabled }, () => {
      sendResponse({ status: 'OK' });
    });
    return true;
  }
});
