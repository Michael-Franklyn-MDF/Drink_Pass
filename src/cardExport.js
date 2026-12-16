// Builds the bulk card download: one printable card PNG per guest plus a CSV for data merge.

export const CARD_COLUMNS = ["Staff ID", "Full name", "Department", "Guest type", "Card colour", "Card image", "QR text"];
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
  return `drink-pass-cards-${safePart(eventName, "event").toLowerCase()}.zip`;
}

const BATCH = 8;

// The browser draws each card (design 2) with its QR; tests can pass their own renderer.
async function browserRenderer() {
  const [{ default: QRCode }, { renderCardPng }] = await Promise.all([import("qrcode"), import("./cardImage.js")]);
  return (card, event) => renderCardPng(QRCode, card, event);
}

// Renders every card and zips them. event is { name, date } for the card's footer line.
// onProgress(done, total) lets the dialog show progress.
export async function buildCardZip({ cards, skipped = [] }, { event = {}, onProgress = () => {}, renderCard } = {}) {
  const [{ zipSync, strToU8 }, render] = await Promise.all([import("fflate"), renderCard ?? browserRenderer()]);
  const names = cardFileNames(cards);
  const files = {};
  for (let start = 0; start < cards.length; start += BATCH) {
    const batch = cards.slice(start, start + BATCH);
    const images = await Promise.all(batch.map((card) => render(card, event)));
    // PNGs are already compressed, so store them without recompressing.
    images.forEach((png, offset) => { files[`cards/${names[start + offset]}`] = [png, { level: 0 }]; });
    onProgress(start + batch.length, cards.length);
  }
  files["cards.csv"] = strToU8(toCsv(cardRows(cards, names)));
  if (skipped.length) {
    files["skipped-guests.csv"] = strToU8(toCsv([SKIPPED_COLUMNS,
      ...skipped.map(({ staffId, fullName, reason }) => [staffId, fullName, reason])]));
  }
  return zipSync(files);
}
