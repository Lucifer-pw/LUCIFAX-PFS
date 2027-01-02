/**
 * WAVIS NATIVE PDF GENERATOR
 * L-W.A.V.I.S: Lucifax-Whatsapp Assistant Vision Interactive System
 * 
 * Modul pembuat file dokumen PDF faktur resmi (100% Persis Format Cetakan Kasir Fiva Gambar 4)
 * dan kartu piutang murni native Node.js tanpa dependensi eksternal (Zero-Dependency).
 * Kompatibel 100% dengan Windows, Linux, dan Termux Android.
 */

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');

let JimpLib = null;
try {
  JimpLib = require('jimp');
} catch (_) {}

function escapePdf(str) {
  return String(str || '')
    .replace(/\\/g, '\\\\')
    .replace(/\(/g, '\\(')
    .replace(/\)/g, '\\)')
    .replace(/[^\x20-\x7E]/g, ' '); // Standard ASCII safe
}

// Load official circular Fiva logo binary objects if available
let fivaLogoStream = null;
let fivaMaskStream = null;
try {
  const logoPath = path.join(__dirname, 'fiva-logo.bin');
  if (fs.existsSync(logoPath)) {
    const raw = fs.readFileSync(logoPath);
    if (raw.length > 8) {
      const len11 = raw.readUInt32BE(0);
      const len12 = raw.readUInt32BE(4);
      const o11 = raw.slice(8, 8 + len11);
      const o12 = raw.slice(8 + len11, 8 + len11 + len12);

      function extractPureStream(buf) {
        const str = buf.toString('latin1');
        const sIdx = str.indexOf('stream');
        const eIdx = str.lastIndexOf('endstream');
        if (sIdx === -1 || eIdx === -1) return null;
        let start = sIdx + 6;
        if (buf[start] === 13) start++;
        if (buf[start] === 10) start++;
        let end = eIdx;
        if (buf[end - 1] === 10) end--;
        if (buf[end - 1] === 13) end--;
        return buf.slice(start, end);
      }

      fivaLogoStream = extractPureStream(o11);
      fivaMaskStream = extractPureStream(o12);
    }
  }
} catch (_) {}

class WavisPdfGenerator {
  /**
   * Helper pembuat nama file PDF resmi sesuai standar kasir:
   * Pattern: {no_invoice}_{AliasToko}_{Kota}_{Diskon% if present}_{tanggalkirim YYYYMMDD}.pdf
   * Contoh: 700_AW_FF_SEMARANG_20261117.pdf
   */
  static generateInvoiceFilename(inv) {
    const invNo = String(inv.invoiceNo || inv.id || '000').replace(/\D/g, '') || '000';
    let alias = String(inv.aliasName || inv.customerName || 'PELANGGAN').trim();
    alias = alias.toUpperCase().replace(/[^A-Z0-9]+/g, '_').replace(/_+/g, '_').replace(/^_|_$/g, '') || 'PELANGGAN';

    let city = String(inv.city || 'SEMARANG').trim().toUpperCase().replace(/[^A-Z0-9]+/g, '_').replace(/_+/g, '_').replace(/^_|_$/g, '') || 'SEMARANG';

    // Cek diskon terbesar
    const items = Array.isArray(inv.items) ? inv.items : [];
    let maxDisc = 0;
    for (const it of items) {
      if (!it.isBonus && it.discountPercent > maxDisc) {
        maxDisc = it.discountPercent;
      }
    }
    let discPart = '';
    if (maxDisc > 0) {
      const formattedDisc = (maxDisc % 1 === 0 ? maxDisc.toFixed(0) : maxDisc.toFixed(2)).replace('.', ',');
      discPart = `_${formattedDisc}%`;
    }

    let dateStr = '20261117';
    try {
      const targetDate = inv.deliveryDate ? (inv.deliveryDate.toDate ? inv.deliveryDate.toDate() : new Date(inv.deliveryDate)) : (inv.date ? (inv.date.toDate ? inv.date.toDate() : new Date(inv.date)) : new Date());
      const yyyy = targetDate.getFullYear();
      const mm = String(targetDate.getMonth() + 1).padStart(2, '0');
      const dd = String(targetDate.getDate()).padStart(2, '0');
      dateStr = `${yyyy}${mm}${dd}`;
    } catch (_) {}

    return `${invNo}_${alias}_${city}${discPart}_${dateStr}.pdf`;
  }

  /**
   * Bangun File PDF Faktur Penjualan (100% Identik dengan Cetakan Kasir Fiva Gambar 4)
   * Menggunakan format Letter Portrait (612 x 792 pt, Margin 20 pt, Grid Tabel 14 Baris Kotak)
   * @param {Object} inv Data faktur dari database transaksi
   * @returns {Buffer} Buffer binary PDF 1.4
   */
  static generateInvoicePdf(inv) {
    const hasLogo = !!(fivaLogoStream && fivaMaskStream);
    const objects = [];
    function addObj(c) {
      objects.push(c);
      return objects.length;
    }

    // 1: Catalog
    addObj('<< /Type /Catalog /Pages 2 0 R >>');
    // 2: Pages
    addObj('<< /Type /Pages /Kids [3 0 R] /Count 1 >>');

    // 3: Page (Letter Size: 612 x 792 pt, Printable Width: 572 pt)
    const resourceDict = hasLogo
      ? '<< /Font << /F1 5 0 R /F2 6 0 R /F3 7 0 R >> /XObject << /I11 8 0 R >> >>'
      : '<< /Font << /F1 5 0 R /F2 6 0 R /F3 7 0 R >> >>';
    addObj(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources ${resourceDict} >>`);

    let stream = '';
    function drawRect(x, y, w, h, lw = 1, r = 0, g = 0, b = 0) {
      stream += `${lw} w ${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} RG ${x.toFixed(2)} ${y.toFixed(2)} ${w.toFixed(2)} ${h.toFixed(2)} re S\n`;
    }
    function drawLine(x1, y1, x2, y2, lw = 0.5, r = 0, g = 0, b = 0) {
      stream += `${lw} w ${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} RG ${x1.toFixed(2)} ${y1.toFixed(2)} m ${x2.toFixed(2)} ${y2.toFixed(2)} l S\n`;
    }
    function drawText(font, size, x, y, text, r = 0, g = 0, b = 0) {
      stream += `BT /${font} ${size} Tf ${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} rg ${x.toFixed(2)} ${y.toFixed(2)} Td (${escapePdf(text)}) Tj ET\n`;
    }

    const invoiceNo = String(inv.invoiceNo || inv.id || '000').replace(/^#/, '').trim();
    // Helper estimasi lebar teks Helvetica (1000 units per em)
    const charWidths = {
      ' ': 278, '.': 278, ',': 278, '-': 333, ':': 278, '(': 333, ')': 333, '/': 278,
      'A': 667, 'B': 667, 'C': 722, 'D': 722, 'E': 667, 'F': 611, 'G': 778, 'H': 722,
      'I': 278, 'J': 500, 'K': 667, 'L': 556, 'M': 833, 'N': 722, 'O': 778, 'P': 667,
      'Q': 778, 'R': 722, 'S': 667, 'T': 611, 'U': 722, 'V': 667, 'W': 944, 'X': 667,
      'Y': 667, 'Z': 611, '0': 556, '1': 556, '2': 556, '3': 556, '4': 556, '5': 556,
      '6': 556, '7': 556, '8': 556, '9': 556
    };
    function getTextWidth(str, size = 10.5) {
      let total = 0;
      for (const c of String(str || '').toUpperCase()) {
        total += (charWidths[c] || 550);
      }
      return (total * size) / 1000;
    }

    // Helper wrap teks ke baris-baris jika melebihi batas lebar (maxWidthPt)
    function wrapText(text, maxWidthPt = 106, size = 10.5) {
      const words = String(text || '').trim().split(/\s+/);
      if (words.length === 0 || words[0] === '') return ['-'];
      const lines = [];
      let currentLine = '';
      for (const word of words) {
        const testLine = currentLine ? `${currentLine} ${word}` : word;
        if (getTextWidth(testLine, size) <= maxWidthPt) {
          currentLine = testLine;
        } else {
          if (currentLine) {
            lines.push(currentLine);
            currentLine = word;
          } else {
            lines.push(word);
            currentLine = '';
          }
        }
      }
      if (currentLine) lines.push(currentLine);
      return lines;
    }

    // Kepada: Hanya nama alias toko (atau customer name)
    const custAlias = String(inv.aliasName || inv.customerName || 'Pelanggan').trim();
    const cleanCity = inv.city || 'SEMARANG';
    const cleanProv = inv.province || 'JAWA TENGAH';
    const fullAddr = `${cleanCity}, ${cleanProv}`.trim();

    let delivDateStr = '-';
    if (inv.deliveryDate) {
      try {
        const d = inv.deliveryDate.toDate ? inv.deliveryDate.toDate() : new Date(inv.deliveryDate);
        delivDateStr = `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
      } catch (_) {}
    }

    // Wrap Kepada dan Alamat secara otomatis jika nama/alamat terlalu panjang
    const kepadaLines = wrapText(custAlias, 106, 10.5);
    const alamatLines = wrapText(fullAddr, 106, 10.5);

    // Hitung total baris metadata di kolom kanan (minimal 4 baris)
    const totalRightLines = 1 + kepadaLines.length + 1 + alamatLines.length;
    const lineStep = 13.5;

    // Tinggi kotak header dinamis menyesuaikan isi (minimal 82 pt)
    const headerBoxH = Math.max(82, 28 + (totalRightLines * lineStep));
    const boxTop = 775;
    const boxBottom = boxTop - headerBoxH;

    // 1. TOP HEADER BOX (Kotak Border Hitam Solid 2px: Lebar 572 pt, Tinggi dinamis)
    // x = 20, y = boxBottom, w = 572, h = headerBoxH
    drawRect(20, boxBottom, 572, headerBoxH, 2);

    // Kiri: Logo Bulat Fiva + Identitas Perusahaan
    const logoY = boxTop - 64;
    if (hasLogo) {
      // Gambar image object /I11 berukuran 54 x 54 pt pada koordinat x = 26
      stream += `q 54 0 0 54 26 ${logoY} cm /I11 Do Q\n`;
    } else {
      // Vector circle fallback
      drawRect(26, logoY, 54, 54, 1.5, 0.8, 0.1, 0.1);
      drawText('F2', 12, 36, logoY + 22, 'Fiva', 0.8, 0.1, 0.1);
    }

    // Teks Nama & Alamat Perusahaan di Kiri (Font 8.2pt agar ada margin aman dengan kolom kanan)
    drawText('F2', 12, 86, boxTop - 20, 'FIVA SOLO FOOD & MEAT SUPPLY', 0, 0, 0);
    drawText('F1', 8.2, 86, boxTop - 34, 'JL. Pembangunan II No. 27 Jatibening I, Pondok Gede, Bekasi 17412,', 0, 0, 0);
    drawText('F1', 8.2, 86, boxTop - 46, 'Tel: 021-8484308', 0, 0, 0);
    drawText('F1', 8.2, 86, boxTop - 58, 'Fax: 021-84972237', 0, 0, 0);

    // Kanan: Metadata Faktur (No Invoice, Kepada, Tanggal Pengiriman, Alamat)
    // labelX = 362 (ada jarak aman 24 pt dari Bekasi 17412 yang berakhir di x=338)
    const labelX = 362;
    const colonX = 468;
    const valX = 475;

    let rightY = boxTop - 20;

    // 1. No Invoice
    drawText('F2', 10.5, labelX, rightY, 'No Invoice');
    drawText('F2', 10.5, colonX, rightY, ':');
    drawText('F1', 10.5, valX, rightY, invoiceNo);
    rightY -= lineStep;

    // 2. Kepada (Wrap otomatis jika panjang)
    drawText('F2', 10.5, labelX, rightY, 'Kepada');
    drawText('F2', 10.5, colonX, rightY, ':');
    for (let i = 0; i < kepadaLines.length; i++) {
      drawText('F1', 10.5, valX, rightY, kepadaLines[i]);
      if (i < kepadaLines.length - 1) {
        rightY -= lineStep;
      }
    }
    rightY -= lineStep;

    // 3. Tanggal Pengiriman
    drawText('F2', 10.5, labelX, rightY, 'Tanggal Pengiriman');
    drawText('F2', 10.5, colonX, rightY, ':');
    drawText('F1', 10.5, valX, rightY, delivDateStr);
    rightY -= lineStep;

    // 4. Alamat (Wrap otomatis jika panjang)
    drawText('F2', 10.5, labelX, rightY, 'Alamat');
    drawText('F2', 10.5, colonX, rightY, ':');
    for (let i = 0; i < alamatLines.length; i++) {
      drawText('F1', 10.5, valX, rightY, alamatLines[i]);
      if (i < alamatLines.length - 1) {
        rightY -= lineStep;
      }
    }

    // 2. SECTION TITLE BAR: INVOICE (Kotak Border Hitam 2px, Teks Bold Tengah Kapital)
    const invoiceBarTop = boxBottom;
    const invoiceBarH = 24;
    const invoiceBarBottom = invoiceBarTop - invoiceBarH;
    drawRect(20, invoiceBarBottom, 572, invoiceBarH, 2);
    const titleText = String(invoiceNo).toUpperCase().startsWith('LA') ? 'INVOICE LAMPIRAN' : 'INVOICE';
    drawText('F2', 14, 268, invoiceBarBottom + 8, titleText, 0, 0, 0);

    // 3. TABLE GRID (FULL SOLID BLACK BORDER DENGAN 5 KOLOM PRESISI & 14 BARIS KOTAK)
    // x = 20, lebar total = 572 pt.
    // Kolom 0 (NAMA BARANG): 255 pt -> x: 20 s/d 275
    // Kolom 1 (QTY): 55 pt         -> x: 275 s/d 330
    // Kolom 2 (HARGA): 85 pt       -> x: 330 s/d 415
    // Kolom 3 (DISKON): 75 pt      -> x: 415 s/d 490
    // Kolom 4 (SUB TOTAL): 102 pt  -> x: 490 s/d 592
    const tableTop = invoiceBarBottom;
    const headerH = 18;
    const rowH = 17.5;
    const totalGridRows = 14;
    const tableH = headerH + (totalGridRows * rowH); // 18 + 245 = 263 pt
    const tableBottom = tableTop - tableH;

    // Border Luar Tabel 2px
    drawRect(20, tableBottom, 572, tableH, 2);

    // Garis Pemisah Vertikal Kolom (Garis Solid 0.5px tembus dari atas sampai bawah)
    drawLine(275, tableBottom, 275, tableTop, 0.5);
    drawLine(330, tableBottom, 330, tableTop, 0.5);
    drawLine(415, tableBottom, 415, tableTop, 0.5);
    drawLine(490, tableBottom, 490, tableTop, 0.5);

    // Garis Bawah Header Tabel (2px)
    const headerBottomY = tableTop - headerH;
    drawLine(20, headerBottomY, 592, headerBottomY, 2);

    // Teks Header Tabel (Bold Kapital di Tengah Kolom)
    drawText('F2', 9, 100, headerBottomY + 5.5, 'NAMA BARANG');
    drawText('F2', 9, 294, headerBottomY + 5.5, 'QTY');
    drawText('F2', 9, 356, headerBottomY + 5.5, 'HARGA');
    drawText('F2', 9, 434, headerBottomY + 5.5, 'DISKON');
    drawText('F2', 9, 520, headerBottomY + 5.5, 'SUB TOTAL');

    // Render Data Barang & Garis Baris
    const items = Array.isArray(inv.items) ? inv.items : [];
    let currentY = headerBottomY;

    for (let r = 0; r < totalGridRows; r++) {
      const nextY = currentY - rowH;
      // Gambar garis horizontal pemisah baris (kecuali baris terakhir yang sudah ada border tabel)
      if (r < totalGridRows - 1) {
        drawLine(20, nextY, 592, nextY, 0.5);
      }

      if (r < items.length) {
        const it = items[r];
        const pName = it.displayNameWithBonus || it.productName || 'PRODUK';
        const qtyPcs = it.qty || 0;
        const price = Math.round(it.price || 0);
        const subtotal = Math.round(it.subtotal || 0);

        let discStr = '0,00%';
        if (it.isBonus) {
          discStr = '-';
        } else if (it.discountPercent && it.discountPercent > 0) {
          discStr = `${it.discountPercent.toFixed(2).replace('.', ',')}%`;
        }

        const priceStr = it.isBonus ? 'Rp 0' : `Rp ${price.toLocaleString('id-ID')}`;
        const subtotalStr = it.isBonus ? 'Rp 0' : `Rp ${subtotal.toLocaleString('id-ID')}`;

        // Text Y baseline
        const textY = nextY + 5.5;

        // Col 0: Nama Barang (Left aligned)
        drawText('F1', 9, 24, textY, pName.substring(0, 38));

        // Col 1: Qty (Centered in 275..330)
        const qtyStr = String(qtyPcs);
        const qtyOffset = 302 - (qtyStr.length * 2.5);
        drawText('F1', 9, qtyOffset, textY, qtyStr);

        // Col 2: Harga (Right aligned at 410)
        const prOffset = 410 - (priceStr.length * 5.2);
        drawText('F1', 9, prOffset, textY, priceStr);

        // Col 3: Diskon (Centered in 415..490)
        const discOffset = 452 - (discStr.length * 2.6);
        drawText('F1', 9, discOffset, textY, discStr);

        // Col 4: Sub Total (Right aligned at 587)
        const subOffset = 587 - (subtotalStr.length * 5.2);
        drawText('F1', 9, subOffset, textY, subtotalStr);
      }

      currentY = nextY;
    }

    // 4. BOTTOM SECTION: Catatan Merah & Diterima Oleh (Kiri) | Box Grand Total & Tanda Tangan (Kanan)
    const bottomTop = tableBottom - 6;

    // Kiri: Catatan (HANYA catatan asli pelanggan, LOG REVISI BOT DIKOSONGKAN sesuai Gambar 2 & 3)
    if (inv.note && String(inv.note).trim().length > 0) {
      const fullNote = String(inv.note).trim();
      if (!fullNote.toLowerCase().includes('revisi wa l-w.a.v.i.s')) {
        const maxChars = 75;
        let noteY = bottomTop - 6;
        for (let i = 0; i < fullNote.length && i < 225; i += maxChars) {
          const line = fullNote.substring(i, i + maxChars);
          drawText('F3', 8.5, 20, noteY, line, 0.85, 0.1, 0.1);
          noteY -= 11;
        }
      }
    }

    // Tanda Tangan Kiri: Diterima Oleh,
    drawText('F2', 10.5, 20, bottomTop - 42, 'Diterima Oleh,', 0, 0, 0);

    // Kanan: Box GRAND TOTAL (Border 2px, Divided Column 110 pt | 102 pt)
    // x = 380, y = bottomTop - 24, w = 212, h = 24
    const totalBoxY = bottomTop - 24;
    drawRect(380, totalBoxY, 212, 24, 2);
    drawLine(490, totalBoxY, 490, totalBoxY + 24, 0.5);

    drawText('F2', 11, 396, totalBoxY + 7, 'GRAND TOTAL', 0, 0, 0);
    const grandStr = `Rp ${Math.round(inv.grandTotal || 0).toLocaleString('id-ID')}`;
    const grandOffset = 587 - (grandStr.length * 6);
    drawText('F2', 11, grandOffset, totalBoxY + 7, grandStr, 0, 0, 0);

    // Tanda Tangan Kanan: Pengirim & Hormat Kami, (dengan nama Setiawan di bawahnya)
    const sigY = totalBoxY - 18;
    drawText('F2', 10.5, 430, sigY, 'Pengirim', 0, 0, 0);
    drawText('F2', 10.5, 526, sigY, 'Hormat Kami,', 0, 0, 0);

    drawText('F2', 10.5, 430, sigY - 45, 'Setiawan', 0, 0, 0);
    drawText('F2', 10.5, 526, sigY - 45, 'Setiawan', 0, 0, 0);

    // 4: Content Stream Object
    addObj(`<< /Length ${Buffer.byteLength(stream)} >>\nstream\n${stream}\nendstream`);

    // 5: Fonts
    addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
    addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>');
    addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-BoldOblique >>');

    // 8: XObject Images (Fiva Logo & SMask) jika file fiva-logo.bin ada
    if (hasLogo) {
      const obj8Body = Buffer.concat([
        Buffer.from(`<</Type/XObject/Subtype/Image/Width 300/Height 300/BitsPerComponent 8/Name/I11/ColorSpace/DeviceRGB/SMask 9 0 R/Filter/FlateDecode/Length ${fivaLogoStream.length}>>\nstream\n`),
        fivaLogoStream,
        Buffer.from('\nendstream')
      ]);
      const obj9Body = Buffer.concat([
        Buffer.from(`<</Type/XObject/Subtype/Image/Width 300/Height 300/BitsPerComponent 8/Name/I12/ColorSpace/DeviceGray/Filter/FlateDecode/Length ${fivaMaskStream.length}>>\nstream\n`),
        fivaMaskStream,
        Buffer.from('\nendstream')
      ]);
      addObj(obj8Body); // 8 0 R: Image /I11
      addObj(obj9Body); // 9 0 R: SMask
    }

    let header = Buffer.from('%PDF-1.4\n');
    const parts = [header];
    let currentOffset = header.length;
    const offsets = [];

    objects.forEach((obj, idx) => {
      offsets.push(currentOffset);
      const objHeader = Buffer.from(`${idx + 1} 0 obj\n`);
      const objBody = Buffer.isBuffer(obj) ? obj : Buffer.from(obj, 'utf8');
      const objTrailer = Buffer.from('\nendobj\n');
      parts.push(objHeader, objBody, objTrailer);
      currentOffset += objHeader.length + objBody.length + objTrailer.length;
    });

    const startxref = currentOffset;
    let xrefStr = `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
    offsets.forEach(off => {
      xrefStr += `${String(off).padStart(10, '0')} 00000 n \n`;
    });
    xrefStr += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${startxref}\n%%EOF\n`;
    parts.push(Buffer.from(xrefStr, 'utf8'));

    return Buffer.concat(parts);
  }

  /**
   * Bangun File PDF Kartu Piutang (Receivables Summary)
   * @param {Object} data Rangkuman kartu piutang pelanggan
   * @returns {Buffer} Buffer binary PDF 1.4
   */
  static generateReceivablesPdf(data) {
    const objects = [];
    function addObj(c) {
      objects.push(c);
      return objects.length;
    }

    addObj('<< /Type /Catalog /Pages 2 0 R >>');
    addObj('<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
    addObj('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Contents 4 0 R /Resources << /Font << /F1 5 0 R /F2 6 0 R /F3 7 0 R >> >> >>');

    let stream = '';
    function drawRect(x, y, w, h, r, g, b) {
      stream += `${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} rg ${x.toFixed(2)} ${y.toFixed(2)} ${w.toFixed(2)} ${h.toFixed(2)} re f\n`;
    }
    function drawLine(x1, y1, x2, y2, r, g, b, lw = 1) {
      stream += `${lw} w ${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} RG ${x1.toFixed(2)} ${y1.toFixed(2)} m ${x2.toFixed(2)} ${y2.toFixed(2)} l S\n`;
    }
    function drawText(font, size, x, y, text, r = 0, g = 0, b = 0) {
      stream += `BT /${font} ${size} Tf ${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} rg ${x.toFixed(2)} ${y.toFixed(2)} Td (${escapePdf(text)}) Tj ET\n`;
    }

    const cust = data.customer || {};
    const custName = cust.customerName || 'PELANGGAN';
    const alias = cust.aliasName ? ` (${cust.aliasName})` : '';
    const cleanCity = cust.city || 'SEMARANG';
    const cleanProv = cust.province || 'JAWA TENGAH';
    const totalDebt = Math.round(data.totalDebt || 0);

    let tglStr = 'Hari ini';
    try {
      const d = new Date();
      tglStr = `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
    } catch (_) {}

    // 1. Header Banner
    drawRect(40, 765, 515, 50, 0.008, 0.518, 0.780);
    drawText('F2', 13.5, 55, 796, 'PT PUTRA FIVA SEJAHTERA (CABANG JAWA TENGAH)', 1, 1, 1);
    drawText('F1', 8.2, 55, 782, 'JL. Pembangunan II No. 27 Jatibening I, Pondok Gede, Bekasi, Indonesia 17412, Tel: 021-8484308', 0.9, 0.95, 1);
    drawText('F3', 7.5, 55, 771, 'Sistem Penjualan & Distribusi Terpadu L-W.A.V.I.S (L-Whatsapp Assistant Vision Interactive System)', 0.85, 0.92, 0.98);

    // 2. Judul Dokumen
    drawText('F2', 13, 40, 742, 'KARTU PIUTANG PELANGGAN', 0.06, 0.09, 0.16);
    drawLine(40, 735, 555, 735, 0.008, 0.518, 0.780, 1.5);

    // 3. Info Box Pelanggan
    drawRect(40, 665, 515, 62, 0.96, 0.97, 0.98);
    drawLine(40, 665, 555, 665, 0.85, 0.9, 0.95, 1);
    drawLine(40, 727, 555, 727, 0.85, 0.9, 0.95, 1);
    drawLine(40, 665, 40, 727, 0.85, 0.9, 0.95, 1);
    drawLine(555, 665, 555, 727, 0.85, 0.9, 0.95, 1);

    drawText('F2', 9, 52, 708, 'Nama Pelanggan:', 0.3, 0.35, 0.4);
    drawText('F2', 9, 145, 708, `${custName}${alias}`, 0.06, 0.09, 0.16);
    drawText('F2', 9, 52, 690, 'Kota / Wilayah:', 0.3, 0.35, 0.4);
    drawText('F1', 9, 145, 690, `${cleanCity}, ${cleanProv}`, 0.06, 0.09, 0.16);
    drawText('F2', 9, 52, 672, 'Tanggal Cetak:', 0.3, 0.35, 0.4);
    drawText('F1', 9, 145, 672, tglStr, 0.06, 0.09, 0.16);

    drawText('F2', 10, 345, 695, 'TOTAL SISA PIUTANG:', 0.7, 0.1, 0.1);
    drawText('F2', 13, 345, 675, `Rp ${totalDebt.toLocaleString('id-ID')}`, 0.85, 0.1, 0.1);

    // 4. Tabel Faktur Belum Lunas
    let tableY = 635;
    drawRect(40, tableY, 515, 22, 0.12, 0.16, 0.23);
    drawText('F2', 8.5, 46, tableY + 7, 'No', 1, 1, 1);
    drawText('F2', 8.5, 80, tableY + 7, 'No. Invoice', 1, 1, 1);
    drawText('F2', 8.5, 175, tableY + 7, 'Tgl Dikirim', 1, 1, 1);
    drawText('F2', 8.5, 275, tableY + 7, 'Grand Total (Rp)', 1, 1, 1);
    drawText('F2', 8.5, 385, tableY + 7, 'Terbayar (Rp)', 1, 1, 1);
    drawText('F2', 8.5, 475, tableY + 7, 'Sisa Piutang (Rp)', 1, 1, 1);

    tableY -= 20;
    const unpaid = Array.isArray(data.unpaidInvoices) ? data.unpaidInvoices : [];

    if (unpaid.length === 0) {
      drawText('F2', 10, 180, tableY - 10, 'STATUS LUNAS: Tidak ada faktur tertunggak! ✅', 0.05, 0.5, 0.2);
      tableY -= 30;
    } else {
      unpaid.forEach((inv, idx) => {
        const isEven = (idx % 2 === 1);
        if (isEven) {
          drawRect(40, tableY - 2, 515, 20, 0.97, 0.98, 0.99);
        }
        drawLine(40, tableY - 2, 555, tableY - 2, 0.88, 0.9, 0.92, 0.5);

        let invDateStr = '-';
        const rawDate = inv.deliveryDate || inv.date;
        if (rawDate) {
          try {
            let d;
            if (typeof rawDate.toDate === 'function') {
              d = rawDate.toDate();
            } else if (rawDate._seconds) {
              d = new Date(rawDate._seconds * 1000);
            } else {
              d = new Date(rawDate);
            }
            if (d && !isNaN(d.getTime())) {
              invDateStr = `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
            }
          } catch (_) {}
        }

        const grand = Math.max(0, (Number(inv.grandTotal) || 0) - (Number(inv.returnAmount) || 0));
        const stTrans = String(inv.statusTransfer || '').toUpperCase();
        const paid = inv._resolvedPaid !== undefined
          ? Number(inv._resolvedPaid) || 0
          : (stTrans === 'PARTIAL' || stTrans === 'PAID'
              ? Number(inv.transferBankDetails?.totalPaid || inv.transferBankDetails?.amount || inv.paidAmount || 0)
              : Number(inv.paidAmount || 0));
        const rem = inv._resolvedRemaining !== undefined
          ? Number(inv._resolvedRemaining) || 0
          : Math.max(0, grand - paid);

        drawText('F1', 8, 48, tableY + 4, String(idx + 1), 0.2, 0.2, 0.2);
        drawText('F2', 8, 80, tableY + 4, `#${inv.invoiceNo || inv.id}`, 0.06, 0.09, 0.16);
        drawText('F1', 8, 175, tableY + 4, invDateStr, 0.2, 0.2, 0.2);
        drawText('F1', 8, 275, tableY + 4, Math.round(grand).toLocaleString('id-ID'), 0.2, 0.2, 0.2);
        drawText('F1', 8, 385, tableY + 4, Math.round(paid).toLocaleString('id-ID'), 0.2, 0.2, 0.2);
        drawText('F2', 8, 475, tableY + 4, Math.round(rem).toLocaleString('id-ID'), 0.75, 0.15, 0.15);

        tableY -= 20;
      });
    }

    drawLine(40, tableY, 555, tableY, 0.12, 0.16, 0.23, 1.2);

    // 5. Info Pembayaran Terakhir
    if (data.lastPayment && data.lastPayment.amount > 0) {
      tableY -= 25;
      drawRect(40, tableY - 10, 515, 26, 0.94, 0.98, 0.94);
      drawLine(40, tableY - 10, 555, tableY - 10, 0.75, 0.88, 0.75, 1);
      drawLine(40, tableY + 16, 555, tableY + 16, 0.75, 0.88, 0.75, 1);
      drawText('F2', 8.5, 52, tableY, 'Pembayaran / Cicilan Terakhir:', 0.05, 0.45, 0.2);
      const bStr = data.lastPayment.bank ? ` via ${data.lastPayment.bank}` : '';
      drawText('F1', 8.5, 210, tableY, `Rp ${Math.round(data.lastPayment.amount).toLocaleString('id-ID')} (Tgl: ${data.lastPayment.date || '-'})${bStr}`, 0.06, 0.09, 0.16);
    }

    // 6. Footer Dokumen
    drawText('F3', 7.2, 40, 40, 'Dicetak otomatis oleh L-W.A.V.I.S (L-Whatsapp Assistant Vision Interactive System) - PT PUTRA FIVA SEJAHTERA (Jawa Tengah)', 0.5, 0.55, 0.6);
    drawText('F1', 7.2, 485, 40, `Tgl Cetak: ${tglStr}`, 0.5, 0.55, 0.6);

    addObj(`<< /Length ${Buffer.byteLength(stream)} >>\nstream\n${stream}\nendstream`);
    addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
    addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>');
    addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Oblique >>');

    let pdf = '%PDF-1.4\n';
    const offsets = [];
    objects.forEach((obj, idx) => {
      offsets.push(Buffer.byteLength(pdf));
      pdf += `${idx + 1} 0 obj\n${obj}\nendobj\n`;
    });

    const startxref = Buffer.byteLength(pdf);
    pdf += `xref\n0 ${objects.length + 1}\n`;
    pdf += '0000000000 65535 f \n';
    offsets.forEach(off => {
      pdf += `${String(off).padStart(10, '0')} 00000 n \n`;
    });
    pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n`;
    pdf += `startxref\n${startxref}\n%%EOF`;

    return Buffer.from(pdf, 'binary');
  }

  static _prepareStockProducts(products = []) {
    const seenKodeInduk = new Set();
    const list = [];
    for (const p of products) {
      const k = (p.kodeInduk || p.kode_induk || p.id || '').trim().toUpperCase();
      if (!k) continue;
      if (!seenKodeInduk.has(k)) {
        seenKodeInduk.add(k);
        list.push(p);
      }
    }
    list.sort((a, b) => {
      const ka = (a.kodeInduk || a.kode_induk || a.id || '').toUpperCase();
      const kb = (b.kodeInduk || b.kode_induk || b.id || '').toUpperCase();
      return ka.localeCompare(kb);
    });
    return list;
  }

  /**
   * Bangun File PDF Master Data Stok Barang (100% Persis Format Gambar 1)
   * Dilengkapi Keterangan L-W.A.V.I.S (Lucifax-Whatsapp Assistant Vision Interactive System)
   * @param {Array} products Daftar produk dari Firestore
   * @returns {Buffer} Buffer binary PDF 1.4
   */
  static generateStockPdf(products = []) {
    // 1. Deduplikasi produk berdasarkan kodeInduk (sama seperti tampilan di web app Gambar 1)
    const pdfProducts = this._prepareStockProducts(products);

    // 34 item per halaman muat rapi di kertas A4 (841.89 pt)
    const itemsPerPage = 34;
    const totalPages = Math.max(1, Math.ceil(pdfProducts.length / itemsPerPage));

    let dateStr = 'Hari ini';
    try {
      const d = new Date();
      const dd = String(d.getDate()).padStart(2, '0');
      const mm = String(d.getMonth() + 1).padStart(2, '0');
      const yyyy = d.getFullYear();
      const hh = String(d.getHours()).padStart(2, '0');
      const min = String(d.getMinutes()).padStart(2, '0');
      dateStr = `${dd}/${mm}/${yyyy} ${hh}:${min}`;
    } catch (_) {}

    const objects = [];
    function addObj(c) {
      objects.push(c);
      return objects.length;
    }

    // 1: Catalog
    addObj('<< /Type /Catalog /Pages 2 0 R >>');

    // 2: Pages (placeholder, akan diisi array kids)
    const pagesObjIdx = addObj('');

    // Font objects: 3 (F1), 4 (F2), 5 (F3)
    const f1Idx = addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
    const f2Idx = addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>');
    const f3Idx = addObj('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Oblique >>');

    const pageKids = [];

    for (let pIdx = 0; pIdx < totalPages; pIdx++) {
      const pageItems = pdfProducts.slice(pIdx * itemsPerPage, (pIdx + 1) * itemsPerPage);

      let stream = '';
      function drawRect(x, y, w, h, lw = 1, r = 0, g = 0, b = 0) {
        stream += `${lw} w ${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} RG ${x.toFixed(2)} ${y.toFixed(2)} ${w.toFixed(2)} ${h.toFixed(2)} re S\n`;
      }
      function fillRect(x, y, w, h, r, g, b) {
        stream += `${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} rg ${x.toFixed(2)} ${y.toFixed(2)} ${w.toFixed(2)} ${h.toFixed(2)} re f\n`;
      }
      function drawLine(x1, y1, x2, y2, lw = 0.5, r = 0, g = 0, b = 0) {
        stream += `${lw} w ${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} RG ${x1.toFixed(2)} ${y1.toFixed(2)} m ${x2.toFixed(2)} ${y2.toFixed(2)} l S\n`;
      }
      function drawText(font, size, x, y, text, r = 0, g = 0, b = 0) {
        stream += `BT /${font} ${size} Tf ${r.toFixed(3)} ${g.toFixed(3)} ${b.toFixed(3)} rg ${x.toFixed(2)} ${y.toFixed(2)} Td (${escapePdf(text)}) Tj ET\n`;
      }

      // Header Dokumen (Sesuai Format Gambar 1)
      drawText('F2', 13.5, 24, 808, 'DATA MASTER BARANG CABANG JAWA TENGAH', 0.05, 0.22, 0.55);
      drawText('F2', 10.5, 24, 794, 'PT PUTRA FIVA SEJAHTERA', 0.12, 0.14, 0.18);
      drawText('F1', 8.5, 24, 781, `Tanggal Cetak: ${dateStr}`, 0.35, 0.38, 0.42);
      drawText('F2', 8, 24, 770, 'L-W.A.V.I.S (Lucifax-Whatsapp Assistant Vision Interactive System)', 0.28, 0.38, 0.48);

      // Header Kanan
      drawText('F2', 12, 475, 808, 'LUCIFAX PFS', 0.05, 0.22, 0.55);
      const totalText = totalPages > 1
        ? `Total Items: ${pdfProducts.length} (Hal. ${pIdx + 1}/${totalPages})`
        : `Total Items: ${pdfProducts.length}`;
      drawText('F1', 8.5, 475, 794, totalText, 0.35, 0.38, 0.42);

      // Garis pemisah header
      drawLine(24, 760, 571, 760, 0.8, 0.7, 0.72, 0.75);

      // Header Tabel (Background gelap seperti Gambar 1)
      const tableTopY = 752;
      const headerH = 20;
      const headerBottomY = tableTopY - headerH; // 732

      fillRect(24, headerBottomY, 547, headerH, 0.18, 0.24, 0.28);
      drawRect(24, headerBottomY, 547, headerH, 0.8, 0.15, 0.18, 0.22);

      // Kolom pembatas vertikal header
      drawLine(88, headerBottomY, 88, tableTopY, 0.5, 0.35, 0.4, 0.45);
      drawLine(275, headerBottomY, 275, tableTopY, 0.5, 0.35, 0.4, 0.45);
      drawLine(348, headerBottomY, 348, tableTopY, 0.5, 0.35, 0.4, 0.45);
      drawLine(392, headerBottomY, 392, tableTopY, 0.5, 0.35, 0.4, 0.45);
      drawLine(448, headerBottomY, 448, tableTopY, 0.5, 0.35, 0.4, 0.45);
      drawLine(512, headerBottomY, 512, tableTopY, 0.5, 0.35, 0.4, 0.45);

      // Teks Header Tabel (Putih Bold)
      drawText('F2', 8.5, 34, headerBottomY + 6, 'Kode Induk', 1, 1, 1);
      drawText('F2', 8.5, 94, headerBottomY + 6, 'Nama Barang', 1, 1, 1);
      drawText('F2', 8.5, 286, headerBottomY + 6, 'Harga Unit', 1, 1, 1);
      drawText('F2', 8.5, 358, headerBottomY + 6, 'Stok', 1, 1, 1);
      drawText('F2', 8.5, 400, headerBottomY + 6, 'Isi Karton', 1, 1, 1);
      drawText('F2', 8.5, 454, headerBottomY + 6, 'Total Karton', 1, 1, 1);
      drawText('F2', 8.5, 527, headerBottomY + 6, 'Berat', 1, 1, 1);

      // Render Baris-Baris Data Produk
      const rowH = 18;
      let currentTop = headerBottomY;

      for (let r = 0; r < pageItems.length; r++) {
        const item = pageItems[r];
        const nextBottom = currentTop - rowH;
        const textY = nextBottom + 5.5;

        // Border baris
        drawRect(24, nextBottom, 547, rowH, 0.5, 0.15, 0.18, 0.22);

        // Garis vertikal pemisah kolom
        drawLine(88, nextBottom, 88, currentTop, 0.5, 0.15, 0.18, 0.22);
        drawLine(275, nextBottom, 275, currentTop, 0.5, 0.15, 0.18, 0.22);
        drawLine(348, nextBottom, 348, currentTop, 0.5, 0.15, 0.18, 0.22);
        drawLine(392, nextBottom, 392, currentTop, 0.5, 0.15, 0.18, 0.22);
        drawLine(448, nextBottom, 448, currentTop, 0.5, 0.15, 0.18, 0.22);
        drawLine(512, nextBottom, 512, currentTop, 0.5, 0.15, 0.18, 0.22);

        const kode = (item.kodeInduk || item.id || '-').trim();
        const nama = (item.name || item.productName || 'PRODUK').trim().substring(0, 34);
        const harga = `Rp ${Math.round(item.price || 0).toLocaleString('id-ID')}`;
        const stok = Math.round(item.stock || 0).toString();
        const isi = `${item.isiKarton || 0} Pack`;
        const totalKtn = item.isiKarton > 0 ? (item.stock / item.isiKarton).toFixed(1) : '0.0';
        const berat = `${Math.round(item.sizeGrams || 500)} G`;

        // Render isi sel
        drawText('F1', 8, 30, textY, kode, 0, 0, 0);
        drawText('F1', 8, 94, textY, nama, 0, 0, 0);
        // Harga (right aligned in 275..345)
        const priceOffset = 342 - (harga.length * 4.6);
        drawText('F1', 8, priceOffset, textY, harga, 0, 0, 0);
        // Stok (centered in 348..392)
        const stokOffset = 370 - (stok.length * 2.5);
        drawText('F1', 8, stokOffset, textY, stok, 0, 0, 0);
        // Isi (centered in 392..448)
        const isiOffset = 420 - (isi.length * 2.4);
        drawText('F1', 8, isiOffset, textY, isi, 0, 0, 0);
        // Total Karton (centered in 448..512)
        const ktnOffset = 480 - (totalKtn.length * 2.5);
        drawText('F1', 8, ktnOffset, textY, totalKtn, 0, 0, 0);
        // Berat (centered in 512..571)
        const beratOffset = 541 - (berat.length * 2.5);
        drawText('F1', 8, beratOffset, textY, berat, 0, 0, 0);

        currentTop = nextBottom;
      }

      // Footer Dokumen
      drawText('F3', 7.2, 24, 20, 'Dicetak otomatis oleh L-W.A.V.I.S (Lucifax-Whatsapp Assistant Vision Interactive System) - PT PUTRA FIVA SEJAHTERA', 0.5, 0.55, 0.6);

      // Create content object then page object
      const contentIdx = addObj(`<< /Length ${Buffer.byteLength(stream)} >>\nstream\n${stream}\nendstream`);
      const pageIdx = addObj(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Contents ${contentIdx} 0 R /Resources << /Font << /F1 ${f1Idx} 0 R /F2 ${f2Idx} 0 R /F3 ${f3Idx} 0 R >> >> >>`);

      pageKids.push(`${pageIdx} 0 R`);
    }

    // Update Pages Object (Obj 2)
    objects[pagesObjIdx - 1] = `<< /Type /Pages /Kids [${pageKids.join(' ')}] /Count ${totalPages} >>`;

    // Serialize PDF
    let pdf = '%PDF-1.4\n';
    const offsets = [];
    objects.forEach((obj, idx) => {
      offsets.push(Buffer.byteLength(pdf));
      pdf += `${idx + 1} 0 obj\n${obj}\nendobj\n`;
    });

    const startxref = Buffer.byteLength(pdf);
    pdf += `xref\n0 ${objects.length + 1}\n`;
    pdf += '0000000000 65535 f \n';
    offsets.forEach(off => {
      pdf += `${String(off).padStart(10, '0')} 00000 n \n`;
    });
    pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n`;
    pdf += `startxref\n${startxref}\n%%EOF`;

    return Buffer.from(pdf, 'binary');
  }

  static _getFivaLogoJimp() {
    if (this._cachedFivaLogo) return this._cachedFivaLogo;
    if (!JimpLib || !JimpLib.Jimp || !fivaLogoStream) return null;
    try {
      const rgb = zlib.inflateSync(fivaLogoStream);
      const mask = fivaMaskStream ? zlib.inflateSync(fivaMaskStream) : null;
      const w = 300;
      const h = 300;
      if (rgb.length < w * h * 3) return null;
      const img = new JimpLib.Jimp({ width: w, height: h, color: 0xFFFFFFFF });
      const data = img.bitmap.data;
      for (let i = 0; i < w * h; i++) {
        const sr = rgb[i * 3];
        const sg = rgb[i * 3 + 1];
        const sb = rgb[i * 3 + 2];
        const alpha = mask && i < mask.length ? mask[i] / 255 : 1;
        data[i * 4] = Math.round(sr * alpha + 255 * (1 - alpha));
        data[i * 4 + 1] = Math.round(sg * alpha + 255 * (1 - alpha));
        data[i * 4 + 2] = Math.round(sb * alpha + 255 * (1 - alpha));
        data[i * 4 + 3] = 255;
      }
      this._cachedFivaLogo = img;
      return img;
    } catch (e) {
      console.warn('[PNG LOGO WARN]', e.message);
      return null;
    }
  }

  static async _loadPngFonts() {
    if (this._cachedPngFonts) return this._cachedPngFonts;
    if (!JimpLib || !JimpLib.loadFont) return null;
    let printPkgDir = null;
    try {
      printPkgDir = path.dirname(require.resolve('@jimp/plugin-print/package.json'));
    } catch (_) {
      try {
        printPkgDir = path.join(path.dirname(require.resolve('jimp')), '..', '..', '@jimp', 'plugin-print');
      } catch (_) {}
    }
    if (!printPkgDir) return null;

    const subBase = fs.existsSync(path.join(printPkgDir, 'dist', 'fonts', 'open-sans'))
      ? path.join(printPkgDir, 'dist', 'fonts', 'open-sans')
      : path.join(printPkgDir, 'fonts', 'open-sans');

    const loadSize = async (sz) => {
      const fntPath = path.join(subBase, `open-sans-${sz}-black`, `open-sans-${sz}-black.fnt`);
      return JimpLib.loadFont(fntPath);
    };

    const [f14, f16, f32] = await Promise.all([loadSize(14), loadSize(16), loadSize(32)]);
    this._cachedPngFonts = { f14, f16, f32 };
    return this._cachedPngFonts;
  }

  /**
   * Bangun Foto PNG Kartu Piutang Resmi (Identik dengan cetakan print_service.dart)
   * Kompatibel 100% di Termux Android & Windows menggunakan Jimp + fiva-logo.bin
   * @param {Object} data { customer, unpaidInvoices, totalDebt }
   * @returns {Promise<Buffer|null>}
   */
  static async generateReceivablesPng(data) {
    if (!JimpLib || !JimpLib.Jimp) return null;
    const fonts = await this._loadPngFonts();
    if (!fonts) return null;

    const { Jimp, JimpMime, measureText } = JimpLib;
    const safeAscii = (s) => String(s || '').replace(/[^\x20-\x7E]/g, ' ').trim();
    const formatRp = (val) => `Rp ${Math.round(Number(val) || 0).toLocaleString('id-ID')}`;
    const formatInvDate = (inv) => {
      const rawDate = inv.deliveryDate || inv.tglKirim || inv.date;
      if (rawDate) {
        try {
          let d;
          if (typeof rawDate.toDate === 'function') d = rawDate.toDate();
          else if (rawDate._seconds) d = new Date(rawDate._seconds * 1000);
          else d = new Date(rawDate);
          if (d && !isNaN(d.getTime())) {
            const dd = `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
            return String(inv.status || '').toUpperCase() === 'PENDING' && !inv.deliveryDate && !inv.tglKirim
              ? `PENDING`
              : dd;
          }
        } catch (_) {}
      }
      return String(inv.status || '').toUpperCase() === 'PENDING' ? 'PENDING' : '-';
    };

    const cust = data.customer || {};
    const custAlias = safeAscii(cust.aliasName || cust.customerName || 'PELANGGAN') || 'PELANGGAN';
    const cleanCity = safeAscii(cust.city || '-') || '-';
    const unpaid = Array.isArray(data.unpaidInvoices) ? data.unpaidInvoices : [];

    let tglStr = 'Hari ini';
    try {
      const d = new Date();
      tglStr = `${String(d.getDate()).padStart(2, '0')}-${String(d.getMonth() + 1).padStart(2, '0')}-${d.getFullYear()}`;
    } catch (_) {}

    const rowsMeta = unpaid.map((inv, idx) => {
      const cleanInvNo = safeAscii(inv.invoiceNo || inv.id || '-').replace(/^#/, '');
      const grand = Math.max(0, (Number(inv.grandTotal) || 0) - (Number(inv.returnAmount) || 0));
      const stTrans = String(inv.statusTransfer || '').toUpperCase();
      const paid = inv._resolvedPaid !== undefined
        ? Number(inv._resolvedPaid) || 0
        : (stTrans === 'PARTIAL' || stTrans === 'PAID'
            ? Number(inv.transferBankDetails?.totalPaid || inv.transferBankDetails?.amount || inv.paidAmount || 0)
            : Number(inv.paidAmount || 0));
      const rem = inv._resolvedRemaining !== undefined
        ? Number(inv._resolvedRemaining) || 0
        : Math.max(0, grand - paid);

      let payDateLabel = '';
      if (paid > 0 && Array.isArray(inv._paymentDates) && inv._paymentDates.length > 0) {
        const rawPDate = inv._paymentDates[inv._paymentDates.length - 1];
        if (rawPDate) {
          try {
            let pd;
            if (typeof rawPDate.toDate === 'function') pd = rawPDate.toDate();
            else if (rawPDate._seconds) pd = new Date(rawPDate._seconds * 1000);
            else pd = new Date(rawPDate);
            if (pd && !isNaN(pd.getTime())) {
              payDateLabel = `Tgl: ${String(pd.getDate()).padStart(2, '0')}-${String(pd.getMonth() + 1).padStart(2, '0')}-${pd.getFullYear()}`;
            } else if (typeof rawPDate === 'string' && rawPDate.trim()) {
              payDateLabel = `Tgl: ${safeAscii(rawPDate).slice(0, 12)}`;
            }
          } catch (_) {}
        }
      }

      const tokoStr = safeAscii(inv.aliasName || inv.toko || inv.customerName || custAlias) || custAlias;
      const kotaStr = safeAscii(inv.city || inv.kota || cleanCity) || '-';
      const dateStr = formatInvDate(inv);
      const rowH = payDateLabel ? 56 : 42;
      return { idx: idx + 1, cleanInvNo, tokoStr, kotaStr, dateStr, grand, paid, rem, payDateLabel, rowH };
    });

    const totalTagihan = rowsMeta.reduce((acc, r) => acc + r.grand, 0);
    const totalDebt = Math.round(data.totalDebt !== undefined ? data.totalDebt : rowsMeta.reduce((acc, r) => acc + r.rem, 0));

    // Layout dimensions
    const W = 1240;
    const M = 36;
    const contentW = W - M * 2; // 1168
    const headerY = M;
    const headerH = 144;
    const titleY = headerY + headerH;
    const titleH = 48;
    const tableY = titleY + titleH;
    const tableHeaderH = 42;
    const rowsHeight = rowsMeta.reduce((acc, r) => acc + r.rowH, 0);
    const summaryY = tableY + tableHeaderH + rowsHeight + 20;
    const summaryH = 54;
    const sigY = summaryY + summaryH + 34;
    const sigSpace = 92;
    const minH = 740;
    const H = Math.max(minH, sigY + sigSpace + 48);

    const img = new Jimp({ width: W, height: H, color: 0xFFFFFFFF });

    const fillRect = (x, y, w, h, r, g, b) => {
      const x0 = Math.max(0, Math.round(x));
      const y0 = Math.max(0, Math.round(y));
      const x1 = Math.min(W, Math.round(x + w));
      const y1 = Math.min(H, Math.round(y + h));
      const buf = img.bitmap.data;
      for (let py = y0; py < y1; py++) {
        for (let px = x0; px < x1; px++) {
          const i = (py * W + px) * 4;
          buf[i] = r;
          buf[i + 1] = g;
          buf[i + 2] = b;
          buf[i + 3] = 255;
        }
      }
    };

    const drawBox = (x, y, w, h, thickness, r = 0, g = 0, b = 0) => {
      fillRect(x, y, w, thickness, r, g, b);
      fillRect(x, y + h - thickness, w, thickness, r, g, b);
      fillRect(x, y, thickness, h, r, g, b);
      fillRect(x + w - thickness, y, thickness, h, r, g, b);
    };

    const drawHLine = (x1, x2, y, thickness, r = 0, g = 0, b = 0) => {
      fillRect(x1, y, x2 - x1, thickness, r, g, b);
    };

    const drawVLine = (x, y1, y2, thickness, r = 0, g = 0, b = 0) => {
      fillRect(x, y1, thickness, y2 - y1, r, g, b);
    };

    const drawText = (font, x, y, str, opts = {}) => {
      const t = safeAscii(str);
      if (!t) return;
      const scale = opts.scale || 1;
      const bold = Boolean(opts.bold);
      const color = opts.color || null;

      if (!color && !bold && scale === 1) {
        img.print({ font, x: Math.round(x), y: Math.round(y), text: t });
        return;
      }

      const rawW = Math.max(4, measureText(font, t) + 12);
      const rawH = font === fonts.f32 ? 44 : 26;
      const tmp = new Jimp({ width: rawW, height: rawH, color: 0x00000000 });
      tmp.print({ font, x: 0, y: 0, text: t });

      if (color) {
        const [cr, cg, cb] = color;
        const tb = tmp.bitmap.data;
        for (let i = 0; i < tb.length; i += 4) {
          if (tb[i + 3] > 0) {
            tb[i] = cr;
            tb[i + 1] = cg;
            tb[i + 2] = cb;
          }
        }
      }

      if (scale !== 1) {
        tmp.resize({
          w: Math.max(1, Math.round(rawW * scale)),
          h: Math.max(1, Math.round(rawH * scale)),
        });
      }

      const rx = Math.round(x);
      const ry = Math.round(y);
      img.composite(tmp, rx, ry);
      if (bold) {
        img.composite(tmp, rx + 1, ry);
      }
    };

    const clipToWidth = (font, str, maxPx, scale = 1) => {
      let s = safeAscii(str);
      if (!s) return '';
      while (s.length > 3 && measureText(font, s) * scale > maxPx) {
        s = `${s.slice(0, -4).trim()}...`;
      }
      return s;
    };

    const drawCentered = (font, colX, colW, y, str, opts = {}) => {
      const scale = opts.scale || 1;
      const t = clipToWidth(font, str, colW - 8, scale);
      const tw = measureText(font, t) * scale;
      drawText(font, colX + Math.max(4, (colW - tw) / 2), y, t, opts);
    };

    const drawRight = (font, rightX, y, str, maxPx = 300, opts = {}) => {
      const scale = opts.scale || 1;
      const t = clipToWidth(font, str, maxPx, scale);
      const tw = measureText(font, t) * scale;
      drawText(font, rightX - tw, y, t, opts);
    };

    // 1. TOP HEADER BOX (3px solid black border)
    drawBox(M, headerY, contentW, headerH, 3);
    const logoImg = this._getFivaLogoJimp();
    if (logoImg) {
      const scaledLogo = logoImg.clone();
      scaledLogo.resize({ w: 108, h: 108 });
      img.composite(scaledLogo, M + 18, headerY + 18);
    }

    const compX = logoImg ? M + 144 : M + 22;
    drawText(fonts.f32, compX, headerY + 18, 'FIVA SOLO FOOD & MEAT SUPPLY', { scale: 0.72, bold: true });
    drawText(fonts.f16, compX, headerY + 56, 'JL. Pembangunan II No. 27 Jatibening I, Pondok Gede, Bekasi 17412,');
    drawText(fonts.f16, compX, headerY + 78, 'Tel: 021-8484308');
    drawText(fonts.f16, compX, headerY + 100, 'Fax: 021-84972237');

    // Right info fields inside top box
    const infoLabelX = M + 716;
    const infoColonX = M + 876;
    const infoValX = M + 894;
    const infoRows = [
      ['Customer / Agen', custAlias],
      ['Alamat / Kota', cleanCity],
      ['Tanggal Cetak', tglStr],
      ['Total Invoice', `${unpaid.length} Invoice`],
    ];
    infoRows.forEach(([label, val], idx) => {
      const iy = headerY + 18 + idx * 28;
      drawText(fonts.f16, infoLabelX, iy, label, { bold: true });
      drawText(fonts.f16, infoColonX, iy, ':', { bold: true });
      drawText(fonts.f16, infoValX, iy, clipToWidth(fonts.f16, val, 260), { bold: idx === 0 });
    });

    // 2. TITLE BAR: KARTU PIUTANG
    drawBox(M, titleY - 3, contentW, titleH + 3, 3);
    drawCentered(fonts.f32, M, contentW, titleY + 6, 'K A R T U   P I U T A N G', { scale: 0.82, bold: true });

    // 3. TABLE GRID (8 columns summing to 1168)
    const cols = [
      { label: 'NO', w: 48 },
      { label: 'NO INVOICE', w: 118 },
      { label: 'CUSTOMER / TOKO', w: 236 },
      { label: 'KOTA', w: 134 },
      { label: 'TGL KIRIM', w: 134 },
      { label: 'TAGIHAN', w: 166 },
      { label: 'TERBAYAR', w: 166 },
      { label: 'SISA PIUTANG', w: 166 },
    ];
    let cx = M;
    cols.forEach((c) => {
      c.x = cx;
      cx += c.w;
    });

    const tableTotalH = tableHeaderH + rowsHeight;
    drawBox(M, tableY - 3, contentW, tableTotalH + 3, 3);
    drawHLine(M, M + contentW, tableY + tableHeaderH, 3);

    // Header row text & vertical dividers
    cols.forEach((c, idx) => {
      if (idx > 0) {
        drawVLine(c.x, tableY, tableY + tableTotalH, 1);
      }
      drawCentered(fonts.f16, c.x, c.w, tableY + 11, c.label, { bold: true });
    });

    // Data rows
    let curY = tableY + tableHeaderH;
    rowsMeta.forEach((row, idx) => {
      if (idx > 0) {
        drawHLine(M, M + contentW, curY, 1);
      }
      const midY = curY + Math.round((row.rowH - 18) / 2);

      // Col 0: NO
      drawCentered(fonts.f16, cols[0].x, cols[0].w, midY, String(row.idx));
      // Col 1: NO INVOICE
      drawCentered(fonts.f16, cols[1].x, cols[1].w, midY, row.cleanInvNo, { bold: true });
      // Col 2: CUSTOMER / TOKO
      drawText(fonts.f16, cols[2].x + 10, midY, clipToWidth(fonts.f16, row.tokoStr, cols[2].w - 20));
      // Col 3: KOTA
      drawCentered(fonts.f16, cols[3].x, cols[3].w, midY, row.kotaStr);
      // Col 4: TGL KIRIM
      drawCentered(
        fonts.f16,
        cols[4].x,
        cols[4].w,
        midY,
        row.dateStr,
        row.dateStr === 'PENDING' ? { bold: true, color: [180, 95, 6] } : {}
      );
      // Col 5: TAGIHAN
      drawRight(fonts.f16, cols[5].x + cols[5].w - 10, midY, formatRp(row.grand), cols[5].w - 18);
      // Col 6: TERBAYAR
      if (row.paid > 0) {
        const payY = row.payDateLabel ? curY + 8 : midY;
        drawRight(fonts.f16, cols[6].x + cols[6].w - 10, payY, formatRp(row.paid), cols[6].w - 18, {
          bold: true,
          color: [27, 94, 32],
        });
        if (row.payDateLabel) {
          drawRight(fonts.f14, cols[6].x + cols[6].w - 10, curY + 30, row.payDateLabel, cols[6].w - 18, {
            color: [55, 71, 79],
          });
        }
      } else {
        drawCentered(fonts.f16, cols[6].x, cols[6].w, midY, '-', { color: [97, 97, 97] });
      }
      // Col 7: SISA PIUTANG
      drawRight(fonts.f16, cols[7].x + cols[7].w - 10, midY, formatRp(row.rem), cols[7].w - 18, {
        bold: true,
        color: row.paid > 0 ? [13, 71, 161] : [0, 0, 0],
      });

      curY += row.rowH;
    });

    // 4. SUMMARY BOX (SISA PIUTANG / GRAND TOTAL)
    const sumW = 500;
    const sumX = M + contentW - sumW;
    drawBox(sumX, summaryY, sumW, summaryH, 3);
    drawVLine(sumX + 250, summaryY, summaryY + summaryH, 1);
    const sumLabel = totalDebt < totalTagihan ? 'SISA PIUTANG' : 'GRAND TOTAL';
    drawCentered(fonts.f32, sumX, 250, summaryY + 13, sumLabel, { scale: 0.65, bold: true });
    drawRight(fonts.f32, sumX + sumW - 14, summaryY + 12, formatRp(totalDebt), 226, {
      scale: 0.68,
      bold: true,
      color: totalDebt > 0 ? [13, 71, 161] : [27, 94, 32],
    });

    // 5. SIGNATURE SECTION
    drawText(fonts.f32, M, sigY, 'Diterima Oleh,', { scale: 0.62, bold: true });
    drawRight(fonts.f32, M + contentW, sigY, 'Hormat Kami,', 300, { scale: 0.62, bold: true });
    drawText(fonts.f16, M, sigY + sigSpace, '( .................................... )');
    drawRight(fonts.f32, M + contentW, sigY + sigSpace - 4, '( PT PUTRA FIVA SEJAHTERA )', 420, {
      scale: 0.6,
      bold: true,
    });

    return img.getBuffer(JimpMime.png);
  }

  /**
   * Bangun Foto PNG Data Master Barang / Cek Stok (persis format DATA MASTER BARANG CABANG JAWA TENGAH)
   * Pewarnaan baris otomatis berdasarkan stok karton:
   * - Hijau lembut: >= 5 karton (stok aman)
   * - Kuning lembut: > 0 pcs dan < 5 karton (1-4 karton / eceran menipis)
   * - Merah lembut: qty == 0 pcs (stok kosong)
   * @param {Array} products Daftar produk (keseluruhan atau varian cocok Opsi A)
   * @param {Object} options { subtitle?: string, deduplicate?: boolean }
   * @returns {Promise<Buffer|null>}
   */
  static async generateStockPng(products = [], options = {}) {
    if (!JimpLib || !JimpLib.Jimp) return null;
    const fonts = await this._loadPngFonts();
    if (!fonts) return null;

    const { Jimp, JimpMime, measureText } = JimpLib;
    const safeAscii = (s) => String(s || '').replace(/[^\x20-\x7E]/g, ' ').trim();
    const stockItems = options.deduplicate === false
      ? [...(products || [])].sort((a, b) => {
          const ka = (a.kodeInduk || a.kode_induk || a.id || '').toUpperCase();
          const kb = (b.kodeInduk || b.kode_induk || b.id || '').toUpperCase();
          return ka.localeCompare(kb);
        })
      : this._prepareStockProducts(products);

    let dateStr = 'Hari ini';
    try {
      const d = new Date();
      const dd = String(d.getDate()).padStart(2, '0');
      const mm = String(d.getMonth() + 1).padStart(2, '0');
      const yyyy = d.getFullYear();
      const hh = String(d.getHours()).padStart(2, '0');
      const min = String(d.getMinutes()).padStart(2, '0');
      dateStr = `${dd}/${mm}/${yyyy} ${hh}:${min}`;
    } catch (_) {}

    const rowsMeta = stockItems.map((item) => {
      const kode = safeAscii(item.kodeInduk || item.kode_induk || item.id || '-');
      let nama = safeAscii(item.name || item.productName || 'PRODUK');
      if (nama.includes(' 2 400G')) nama = nama.replace(' 2 400G', ' 400 G');
      if (nama.includes(' 2 500G')) nama = nama.replace(' 2 500G', ' 500 G');
      const price = Math.round(Number(item.price) || 0);
      const harga = `Rp ${price.toLocaleString('id-ID')}`;
      const stock = Math.max(0, Math.round(Number(item.stock) || 0));
      const isiNum = Number(item.isiKarton) || 0;
      const isi = `${isiNum} Pack`;
      const ktn = isiNum > 0 ? stock / isiNum : 0;
      const totalKtn = ktn.toFixed(1);
      const grams = Math.round(Number(item.sizeGrams) || (/\b1000\b/.test(nama) ? 1000 : (/\b400\b/.test(nama) ? 400 : (/\b250\b/.test(nama) ? 250 : (/\b215\b/.test(nama) ? 215 : (/\b115\b/.test(nama) ? 115 : 500))))));
      const berat = `${grams} G`;

      // Warna background sesuai aturan user:
      // Hijau (>= 5 karton), Kuning (> 0 pcs dan < 5 karton / 1-4 karton), Merah (qty == 0)
      let bgRgb;
      if (stock <= 0) {
        bgRgb = [254, 226, 226]; // Merah lembut (#FEE2E2)
      } else if (ktn < 5) {
        bgRgb = [254, 249, 195]; // Kuning lembut (#FEF9C3)
      } else {
        bgRgb = [220, 252, 231]; // Hijau lembut (#DCFCE7)
      }

      return { kode, nama, harga, stok: String(stock), isi, totalKtn, berat, bgRgb };
    });

    const W = 1240;
    const M = 36;
    const contentW = W - M * 2; // 1168
    const headerTopY = 30;
    const dividerY = 148;
    const tableY = 166;
    const tableHeaderH = 44;
    const rowH = 38;
    const rowsHeight = rowsMeta.length * rowH;
    const footerY = tableY + tableHeaderH + rowsHeight + 22;
    const H = Math.max(360, footerY + 42);

    const img = new Jimp({ width: W, height: H, color: 0xFFFFFFFF });

    const fillRect = (x, y, w, h, r, g, b) => {
      const x0 = Math.max(0, Math.round(x));
      const y0 = Math.max(0, Math.round(y));
      const x1 = Math.min(W, Math.round(x + w));
      const y1 = Math.min(H, Math.round(y + h));
      const buf = img.bitmap.data;
      for (let py = y0; py < y1; py++) {
        for (let px = x0; px < x1; px++) {
          const i = (py * W + px) * 4;
          buf[i] = r;
          buf[i + 1] = g;
          buf[i + 2] = b;
          buf[i + 3] = 255;
        }
      }
    };

    const drawBox = (x, y, w, h, thickness, r = 0, g = 0, b = 0) => {
      fillRect(x, y, w, thickness, r, g, b);
      fillRect(x, y + h - thickness, w, thickness, r, g, b);
      fillRect(x, y, thickness, h, r, g, b);
      fillRect(x + w - thickness, y, thickness, h, r, g, b);
    };

    const drawHLine = (x1, x2, y, thickness, r = 0, g = 0, b = 0) => {
      fillRect(x1, y, x2 - x1, thickness, r, g, b);
    };

    const drawVLine = (x, y1, y2, thickness, r = 0, g = 0, b = 0) => {
      fillRect(x, y1, thickness, y2 - y1, r, g, b);
    };

    const drawText = (font, x, y, str, opts = {}) => {
      const t = safeAscii(str);
      if (!t) return;
      const scale = opts.scale || 1;
      const bold = Boolean(opts.bold);
      const color = opts.color || null;

      if (!color && !bold && scale === 1) {
        img.print({ font, x: Math.round(x), y: Math.round(y), text: t });
        return;
      }

      const rawW = Math.max(4, measureText(font, t) + 12);
      const rawH = font === fonts.f32 ? 44 : 26;
      const tmp = new Jimp({ width: rawW, height: rawH, color: 0x00000000 });
      tmp.print({ font, x: 0, y: 0, text: t });

      if (color) {
        const [cr, cg, cb] = color;
        const tb = tmp.bitmap.data;
        for (let i = 0; i < tb.length; i += 4) {
          if (tb[i + 3] > 0) {
            tb[i] = cr;
            tb[i + 1] = cg;
            tb[i + 2] = cb;
          }
        }
      }

      if (scale !== 1) {
        tmp.resize({
          w: Math.max(1, Math.round(rawW * scale)),
          h: Math.max(1, Math.round(rawH * scale)),
        });
      }

      const rx = Math.round(x);
      const ry = Math.round(y);
      img.composite(tmp, rx, ry);
      if (bold) {
        img.composite(tmp, rx + 1, ry);
      }
    };

    const clipToWidth = (font, str, maxPx, scale = 1) => {
      let s = safeAscii(str);
      if (!s) return '';
      while (s.length > 3 && measureText(font, s) * scale > maxPx) {
        s = `${s.slice(0, -4).trim()}...`;
      }
      return s;
    };

    const drawCentered = (font, colX, colW, y, str, opts = {}) => {
      const scale = opts.scale || 1;
      const t = clipToWidth(font, str, colW - 8, scale);
      const tw = measureText(font, t) * scale;
      drawText(font, colX + Math.max(4, (colW - tw) / 2), y, t, opts);
    };

    const drawRight = (font, rightX, y, str, maxPx = 300, opts = {}) => {
      const scale = opts.scale || 1;
      const t = clipToWidth(font, str, maxPx, scale);
      const tw = measureText(font, t) * scale;
      drawText(font, rightX - tw, y, t, opts);
    };

    // 1. HEADER DOKUMEN (Persis Data Master Barang Cabang Jawa Tengah)
    const blueBrand = [13, 56, 140];
    const darkSlate = [30, 36, 46];
    const mutedSlate = [90, 98, 108];
    const wavisMuted = [71, 97, 122];

    drawText(fonts.f32, M, headerTopY, 'DATA MASTER BARANG CABANG JAWA TENGAH', {
      scale: 0.78,
      bold: true,
      color: blueBrand,
    });
    drawText(fonts.f32, M, headerTopY + 34, 'PT PUTRA FIVA SEJAHTERA', {
      scale: 0.58,
      bold: true,
      color: darkSlate,
    });
    drawText(fonts.f16, M, headerTopY + 62, `Tanggal Cetak: ${dateStr}`, { color: mutedSlate });
    drawText(
      fonts.f16,
      M,
      headerTopY + 84,
      options.subtitle
        ? `L-W.A.V.I.S | Filter Pencarian: ${safeAscii(options.subtitle)}`
        : 'L-W.A.V.I.S (Lucifax-Whatsapp Assistant Vision Interactive System)',
      { bold: true, color: wavisMuted }
    );

    // Header Kanan
    drawRight(fonts.f32, M + contentW, headerTopY + 2, 'LUCIFAX PFS', 300, {
      scale: 0.70,
      bold: true,
      color: blueBrand,
    });
    drawRight(fonts.f16, M + contentW, headerTopY + 34, `Total Items: ${rowsMeta.length}`, 300, {
      color: mutedSlate,
    });

    // Garis pemisah tipis + Legenda warna stok
    drawHLine(M, M + contentW, dividerY, 2, 180, 186, 194);

    // 2. TABEL DATA MASTER BARANG (7 Kolom = 1168 px)
    const cols = [
      { label: 'Kode Induk', w: 134 },
      { label: 'Nama Barang', w: 406 },
      { label: 'Harga Unit', w: 156 },
      { label: 'Stok', w: 92 },
      { label: 'Isi Karton', w: 128 },
      { label: 'Total Karton', w: 136 },
      { label: 'Berat', w: 116 },
    ];
    let cx = M;
    cols.forEach((c) => {
      c.x = cx;
      cx += c.w;
    });

    const tableTotalH = tableHeaderH + rowsHeight;

    // Background header gelap (#2E3D47)
    fillRect(M, tableY, contentW, tableHeaderH, 46, 61, 71);

    // Background baris data per status stok (hijau / kuning / merah)
    let curBgY = tableY + tableHeaderH;
    rowsMeta.forEach((row) => {
      fillRect(M, curBgY, contentW, rowH, row.bgRgb[0], row.bgRgb[1], row.bgRgb[2]);
      curBgY += rowH;
    });

    // Border luar tabel + garis pemisah
    drawBox(M, tableY, contentW, tableTotalH, 2, 38, 46, 56);
    drawHLine(M, M + contentW, tableY + tableHeaderH, 2, 38, 46, 56);
    cols.forEach((c, idx) => {
      if (idx > 0) {
        drawVLine(c.x, tableY, tableY + tableHeaderH, 1, 90, 102, 115);
        drawVLine(c.x, tableY + tableHeaderH, tableY + tableTotalH, 1, 46, 56, 68);
      }
      drawCentered(fonts.f16, c.x, c.w, tableY + 12, c.label, { bold: true, color: [255, 255, 255] });
    });

    // Render teks tiap baris
    let curY = tableY + tableHeaderH;
    rowsMeta.forEach((row, idx) => {
      if (idx > 0) {
        drawHLine(M, M + contentW, curY, 1, 46, 56, 68);
      }
      const textY = curY + 10;

      drawCentered(fonts.f16, cols[0].x, cols[0].w, textY, row.kode, { bold: true });
      drawText(fonts.f16, cols[1].x + 12, textY, clipToWidth(fonts.f16, row.nama, cols[1].w - 22));
      drawRight(fonts.f16, cols[2].x + cols[2].w - 12, textY, row.harga, cols[2].w - 20);
      drawCentered(fonts.f16, cols[3].x, cols[3].w, textY, row.stok, { bold: true });
      drawCentered(fonts.f16, cols[4].x, cols[4].w, textY, row.isi);
      drawCentered(fonts.f16, cols[5].x, cols[5].w, textY, row.totalKtn, { bold: true });
      drawCentered(fonts.f16, cols[6].x, cols[6].w, textY, row.berat);

      curY += rowH;
    });

    // 3. FOOTER DOKUMEN + LEGENDA WARNA
    drawText(
      fonts.f14,
      M,
      footerY,
      'Hijau: Aman (>=5 Ktn)  |  Kuning: Menipis (1-4 Ktn)  |  Merah: Habis (0 pcs)  |  L-W.A.V.I.S - PT PUTRA FIVA SEJAHTERA',
      { color: [95, 105, 118] }
    );

    return img.getBuffer(JimpMime.png);
  }
}

module.exports = WavisPdfGenerator;
