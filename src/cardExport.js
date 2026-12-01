// Builds the bulk QR download: one PNG per card plus a CSV for design-tool data merge.

export const CARD_COLUMNS = ["Staff ID", "Full name", "Department", "Guest type", "Card colour", "QR image", "QR text"];
export const SKIPPED_COLUMNS = ["Staff ID", "Full name", "Reason"];

// Letters, digits, dot, underscore and hyphen only, so names work on every OS and in data merge.
export function safePart(value, fallback = "guest") {
  const cleaned = String(value ?? "").normalize("NFKD").replace(/[̀-ͯ]/g, "")
    .replace(/[^A-Za-z0-9._-]+/g, "-").replace(/-+/g, "-").replace(/^[-.]+|[-.]+$/g, "");
  return cleaned.slice(0, 60) || fallback;
}

// Unique, readable image names: STF-042_Alex-Kamau_blue.png (a numeric suffix only on collisions).
export function cardFileNames(cards) {
  const used = new Set();
  return cards.map((card) => {
    const base = `${safePart(card.staffId, "no-id")}_${safePart(card.fullName)}_${card.cardType}`;
    let name = `${base}.png`;
    for (let n = 2; used.has(name.toLowerCase()); n += 1) name = `${base}-${n}.png`;
    used.add(name.toLowerCase());
    return name;
  });
}

// Spreadsheet apps treat a leading = + - @ as a formula. Prefix those cells so they stay text.
function csvCell(value) {
  let text = String(value ?? "");
  if (/^[=+\-@\t\r]/.test(text)) text = `'${text}`;
  return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

export function toCsv(rows) {
  // The byte-order mark lets Excel open names with accents correctly.
  return "﻿" + rows.map((row) => row.map(csvCell).join(",")).join("\r\n") + "\r\n";
}

export function cardRows(cards, fileNames) {
  return [CARD_COLUMNS, ...cards.map((card, index) => [
    card.staffId, card.fullName, card.department, card.role === "manager" ? "Manager" : "Staff",
    card.cardType === "gold" ? "Gold" : "Blue", fileNames[index], card.qr,
  ])];
}

export function exportFileName(eventName) {
  return `drink-pass-qr-codes-${safePart(eventName, "event").toLowerCase()}.zip`;
}

function dataUrlBytes(dataUrl) {
  const binary = atob(dataUrl.slice(dataUrl.indexOf(",") + 1));
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

// 1024 px with the standard quiet zone prints sharply on passes up to about 8 cm wide.
const QR_OPTIONS = { width: 1024, margin: 4 };
const BATCH = 8;

async function renderPng(QRCode, text) {
  if (typeof document === "undefined") return dataUrlBytes(await QRCode.toDataURL(text, QR_OPTIONS));
  // In the browser, draw each module as a filled square at a whole-pixel scale (crisp edges, and far
  // faster than per-pixel drawing), then let toBlob encode off the main thread.
  const { modules } = QRCode.create(text);
  const span = modules.size + QR_OPTIONS.margin * 2;
  const scale = Math.max(1, Math.round(QR_OPTIONS.width / span));
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = span * scale;
  const context = canvas.getContext("2d");
  context.fillStyle = "#fff";
  context.fillRect(0, 0, canvas.width, canvas.height);
  context.fillStyle = "#000";
  for (let row = 0; row < modules.size; row += 1) {
    for (let column = 0; column < modules.size; column += 1) {
      if (modules.get(row, column)) {
        context.fillRect((column + QR_OPTIONS.margin) * scale, (row + QR_OPTIONS.margin) * scale, scale, scale);
      }
    }
  }
  const blob = await new Promise((resolve, reject) => canvas.toBlob(
    (result) => (result ? resolve(result) : reject(new Error("Couldn’t create a QR image."))), "image/png"));
  return new Uint8Array(await blob.arrayBuffer());
}

// Renders every QR and zips them. onProgress(done, total) lets the dialog show progress.
export async function buildCardZip({ cards, skipped = [] }, onProgress = () => {}) {
  const [{ default: QRCode }, { zipSync, strToU8 }] = await Promise.all([import("qrcode"), import("fflate")]);
  const names = cardFileNames(cards);
  const files = {};
  for (let start = 0; start < cards.length; start += BATCH) {
    const batch = cards.slice(start, start + BATCH);
    const images = await Promise.all(batch.map((card) => renderPng(QRCode, card.qr)));
    // PNGs are already compressed, so store them without recompressing.
    images.forEach((png, offset) => { files[`qr-codes/${names[start + offset]}`] = [png, { level: 0 }]; });
    onProgress(start + batch.length, cards.length);
  }
  files["cards.csv"] = strToU8(toCsv(cardRows(cards, names)));
  if (skipped.length) {
    files["skipped-guests.csv"] = strToU8(toCsv([SKIPPED_COLUMNS,
      ...skipped.map(({ staffId, fullName, reason }) => [staffId, fullName, reason])]));
  }
  return zipSync(files);
}
