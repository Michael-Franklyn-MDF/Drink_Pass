// Draws a printable Drink Pass card (design 2, "Clean white": a white card with a thin colour
// stripe) with the guest's real QR, and returns it as PNG bytes. Browser only.
import { ellipsize, wrapLines } from "./cardWrap.js";

// Layout is in CSS px of the 324 x 204 design (a CR80 card, 85.6 x 54 mm). SCALE 4 gives
// 1296 x 816 px, about 384 dpi at true size.
export const CARD_WIDTH = 324;
export const CARD_HEIGHT = 204;
const SCALE = 4;

const FONT = '"Inter Variable", Inter, system-ui, sans-serif';
const INK = "#1c1c1e";
const MUTED = "#57575c";

// Gold cards are managers' and blue cards staff's, matching the scanner's colours.
export const CARD_THEMES = {
  blue: { accent: "#1f5fbf", tint: "#eaf2ff", ink: "#173d72", label: "Staff" },
  gold: { accent: "#d4a22a", tint: "#fff4d6", ink: "#6b4a00", label: "Manager" },
};

const PAD = { top: 16, right: 16, bottom: 16, left: 14 };
const STRIPE = 12;
const QR_IMAGE = 100;
const QR_BOX = QR_IMAGE + 16 + 3; // padding 8 each side plus the 1.5 px border
const COLUMN_GAP = 14;
const LEFT_X = STRIPE + PAD.left;
const LEFT_WIDTH = CARD_WIDTH - LEFT_X - PAD.right - QR_BOX - COLUMN_GAP;
const NAME_SIZES = [18, 17, 16, 15, 14];

function font(weight, size) {
  return `${weight} ${size}px ${FONT}`;
}

// Width of text drawn with extra tracking between characters (canvas letterSpacing is not
// supported everywhere, so tracked labels are drawn a character at a time).
function trackedWidth(ctx, text, tracking) {
  return ctx.measureText(text).width + Math.max(0, [...text].length - 1) * tracking;
}

function drawTracked(ctx, text, x, y, tracking) {
  if (!tracking) {
    ctx.fillText(text, x, y);
    return;
  }
  let cursor = x;
  for (const char of text) {
    ctx.fillText(char, cursor, y);
    cursor += ctx.measureText(char).width + tracking;
  }
}

function roundRect(ctx, x, y, width, height, radius) {
  ctx.beginPath();
  ctx.roundRect(x, y, width, height, radius);
}

function loadImage(src) {
  return new Promise((resolve, reject) => {
    const image = new Image();
    image.onload = () => resolve(image);
    image.onerror = () => reject(new Error("Couldn’t load the Drink Pass logo."));
    image.src = src;
  });
}

let assets;
// Fonts and the dark logo are loaded once, then reused for every card.
function loadAssets() {
  assets ??= Promise.all([
    ...[500, 600, 700, 800].map((weight) => document.fonts.load(font(weight, 16))),
    // The lockup is drawn for dark backgrounds; recolour its light parts to ink for the white card.
    fetch("/assets/brand/lockup-horizontal.svg").then((response) => {
      if (!response.ok) throw new Error("Couldn’t load the Drink Pass logo.");
      return response.text();
    }).then((svg) => loadImage(`data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg.replaceAll("#FFFFFF", "#1C1C1E").replaceAll("#F7F3E8", "#0F1A2B"))}`)),
  ]).then((loaded) => ({ logo: loaded.at(-1) })).catch((error) => {
    assets = undefined;
    throw error;
  });
  return assets;
}

function drawQr(ctx, QRCode, text, x, y) {
  const { modules } = QRCode.create(text);
  // A 2-module margin inside the 8 px white padding gives the scanner a full quiet zone.
  const span = modules.size + 4;
  // Whole device pixels per module keep the edges crisp.
  const module = Math.floor((QR_IMAGE * SCALE) / span) / SCALE;
  const offset = (QR_IMAGE - module * modules.size) / 2;
  ctx.fillStyle = "#000";
  for (let row = 0; row < modules.size; row += 1) {
    for (let column = 0; column < modules.size; column += 1) {
      if (modules.get(row, column)) {
        ctx.fillRect(x + offset + column * module, y + offset + row * module, module, module);
      }
    }
  }
}

function drawPill(ctx, theme, x, y) {
  ctx.font = font(800, 9.5);
  const text = theme.label.toUpperCase();
  const tracking = 9.5 * 0.12;
  const width = 8 + 7 + 6 + trackedWidth(ctx, text, tracking) + 10;
  const height = 17.5;
  ctx.fillStyle = theme.tint;
  roundRect(ctx, x, y, width, height, height / 2);
  ctx.fill();
  ctx.fillStyle = theme.accent;
  ctx.beginPath();
  ctx.arc(x + 8 + 3.5, y + height / 2, 3.5, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = theme.ink;
  ctx.textBaseline = "middle";
  drawTracked(ctx, text, x + 8 + 7 + 6, y + height / 2 + 0.5, tracking);
  ctx.textBaseline = "alphabetic";
  return height;
}

// The largest name size that fits in two lines and within maxHeight; the smallest otherwise.
function nameLayout(ctx, name, maxHeight) {
  for (const size of NAME_SIZES) {
    ctx.font = font(700, size);
    const result = wrapLines((value) => ctx.measureText(value).width, name, LEFT_WIDTH, 2);
    const lineHeight = size * 1.15;
    if ((result.fits && result.lines.length * lineHeight <= maxHeight) || size === NAME_SIZES.at(-1)) {
      return { size, lines: result.lines, lineHeight };
    }
  }
  return null;
}

const FIELD_HEIGHT = 10.5 + 2 + 14.5;
const VALUE_SIZES = [12, 11, 10];

// Draws a small uppercase label over its value; the value shrinks, then is ellipsized, to fit.
function drawField(ctx, label, value, x, y, maxWidth) {
  ctx.fillStyle = MUTED;
  ctx.font = font(600, 8.5);
  ctx.textBaseline = "top";
  drawTracked(ctx, label.toUpperCase(), x, y, 8.5 * 0.08);
  ctx.fillStyle = INK;
  const text = value || "—";
  const size = VALUE_SIZES.find((option) => {
    ctx.font = font(600, option);
    return ctx.measureText(text).width <= maxWidth;
  }) ?? VALUE_SIZES.at(-1);
  ctx.font = font(600, size);
  const shown = ellipsize((part) => ctx.measureText(part).width, text, maxWidth);
  ctx.fillText(shown, x, y + 10.5 + 2 + (12 - size) / 2);
  ctx.textBaseline = "alphabetic";
}

function fieldWidth(ctx, label, value) {
  ctx.font = font(600, 8.5);
  const labelWidth = trackedWidth(ctx, label.toUpperCase(), 8.5 * 0.08);
  ctx.font = font(600, 12);
  return Math.max(labelWidth, ctx.measureText(value || "—").width);
}

// Staff ID and Department sit side by side, or stack when the department is too long.
function fieldsLayout(ctx, card) {
  const idWidth = Math.min(fieldWidth(ctx, "Staff ID", card.staffId), LEFT_WIDTH * 0.5);
  const sideBySide = idWidth + 16 + fieldWidth(ctx, "Department", card.department) <= LEFT_WIDTH;
  return { idWidth, sideBySide, height: sideBySide ? FIELD_HEIGHT : FIELD_HEIGHT * 2 + 6 };
}

// card: { fullName, staffId, department, cardType, qr }; event: { name, date } (date already formatted).
export async function drawCard(canvas, QRCode, card, event = {}) {
  const { logo } = await loadAssets();
  const theme = CARD_THEMES[card.cardType] ?? CARD_THEMES.blue;
  canvas.width = CARD_WIDTH * SCALE;
  canvas.height = CARD_HEIGHT * SCALE;
  const ctx = canvas.getContext("2d");
  ctx.setTransform(SCALE, 0, 0, SCALE, 0, 0);
  ctx.fillStyle = "#fff";
  ctx.fillRect(0, 0, CARD_WIDTH, CARD_HEIGHT);
  ctx.fillStyle = theme.accent;
  ctx.fillRect(0, 0, STRIPE, CARD_HEIGHT);

  // QR panel, vertically centred on the right.
  const qrX = CARD_WIDTH - PAD.right - QR_BOX;
  const qrY = PAD.top + (CARD_HEIGHT - PAD.top - PAD.bottom - QR_BOX) / 2;
  ctx.strokeStyle = "#e5e5ea";
  ctx.lineWidth = 1.5;
  roundRect(ctx, qrX + 0.75, qrY + 0.75, QR_BOX - 1.5, QR_BOX - 1.5, 11.25);
  ctx.stroke();
  drawQr(ctx, QRCode, card.qr, qrX + 1.5 + 8, qrY + 1.5 + 8);

  // Left column: logo at the top, event line at the bottom, guest details spaced between.
  const top = PAD.top;
  const bottom = CARD_HEIGHT - PAD.bottom;
  const logoHeight = 24;
  ctx.drawImage(logo, LEFT_X, top, (logo.width / logo.height) * logoHeight, logoHeight);

  const fields = fieldsLayout(ctx, card);
  const footerHeight = 11;
  const minGap = 8;
  const nameRoom = bottom - top - logoHeight - footerHeight - 2 * minGap - (17.5 + 8 + 8 + fields.height);
  const name = nameLayout(ctx, String(card.fullName ?? "").trim() || "Guest", nameRoom);
  const middleHeight = 17.5 + 8 + name.lines.length * name.lineHeight + 8 + fields.height;
  const gap = (bottom - top - logoHeight - middleHeight - footerHeight) / 2;
  let y = top + logoHeight + gap;

  y += drawPill(ctx, theme, LEFT_X, y) + 8;
  ctx.fillStyle = INK;
  ctx.font = font(700, name.size);
  ctx.textBaseline = "top";
  name.lines.forEach((line, index) => {
    ctx.fillText(line, LEFT_X, y + index * name.lineHeight + (name.lineHeight - name.size) / 2);
  });
  ctx.textBaseline = "alphabetic";
  y += name.lines.length * name.lineHeight + 8;

  if (fields.sideBySide) {
    drawField(ctx, "Staff ID", card.staffId, LEFT_X, y, fields.idWidth);
    drawField(ctx, "Department", card.department, LEFT_X + fields.idWidth + 16, y, LEFT_WIDTH - fields.idWidth - 16);
  } else {
    drawField(ctx, "Staff ID", card.staffId, LEFT_X, y, LEFT_WIDTH);
    drawField(ctx, "Department", card.department, LEFT_X, y + FIELD_HEIGHT + 6, LEFT_WIDTH);
  }

  const footer = [event.name, event.date].filter(Boolean).join(" · ");
  if (footer) {
    ctx.fillStyle = MUTED;
    ctx.font = font(500, 9);
    ctx.textBaseline = "bottom";
    ctx.fillText(ellipsize((text) => ctx.measureText(text).width, footer, LEFT_WIDTH), LEFT_X, bottom);
    ctx.textBaseline = "alphabetic";
  }
  return canvas;
}

export async function renderCardPng(QRCode, card, event) {
  const canvas = await drawCard(document.createElement("canvas"), QRCode, card, event);
  const blob = await new Promise((resolve, reject) => canvas.toBlob(
    (result) => (result ? resolve(result) : reject(new Error("Couldn’t create the card image."))), "image/png"));
  return new Uint8Array(await blob.arrayBuffer());
}
