// Run with: node --test tests/unit/
import assert from "node:assert/strict";
import { test } from "node:test";
import { unzipSync, strFromU8 } from "fflate";
import { ellipsize, wrapLines } from "../../src/cardWrap.js";
import {
  buildCardZip, cardFileNames, exportFileName, safePart, toCsv,
} from "../../src/cardExport.js";

// Card drawing needs a browser canvas (covered by the Playwright tests); here a stand-in records the QR.
const fakePng = (text) => new TextEncoder().encode(text);

const card = (overrides) => ({
  staffId: "STF-042", fullName: "Alex Kamau", department: "Operations", role: "staff",
  cardType: "blue", qr: "v1.00000000-0000-4000-8000-000000000001.sig", ...overrides,
});

test("file names are safe, readable and unique", () => {
  assert.equal(safePart("Zoë O'Neil / Ops"), "Zoe-O-Neil-Ops");
  assert.equal(safePart("../../etc"), "etc");
  assert.equal(safePart("   "), "guest");
  assert.deepEqual(cardFileNames([
    card(), card({ fullName: "Sam Kato", staffId: "MGR-001", cardType: "gold" }), card(), card({ staffId: "stf-042" }),
  ]), [
    "STF-042_Alex-Kamau_blue.png", "MGR-001_Sam-Kato_gold.png",
    "STF-042_Alex-Kamau_blue-2.png", "stf-042_Alex-Kamau_blue-3.png",
  ]);
  assert.equal(exportFileName("Staff Party 2026"), "drink-pass-cards-staff-party-2026.zip");
});

test("CSV escapes quotes, commas and formula-like cells", () => {
  const csv = toCsv([["Name", "ID"], ['Ann "AJ", Jr', "=1+1"], ["-5", "@x"]]);
  assert.equal(csv, '﻿Name,ID\r\n"Ann ""AJ"", Jr",\'=1+1\r\n\'-5,\'@x\r\n');
});

test("the ZIP holds one card image per guest, the CSV and skipped guests", async () => {
  const cards = [card(), card({ staffId: "MGR-001", fullName: "Sam Kato", role: "manager", cardType: "gold",
    qr: "v1.00000000-0000-4000-8000-000000000002.sig" })];
  const progress = [];
  const rendered = [];
  const zip = unzipSync(await buildCardZip({
    cards, skipped: [{ staffId: "X-1", fullName: "Old Guest", reason: "QR has expired." }],
  }, {
    event: { name: "Staff Party", date: "12 Dec 2026" },
    onProgress: (done, total) => progress.push([done, total]),
    renderCard: async (item, event) => { rendered.push([item.staffId, event.name]); return fakePng(item.qr); },
  }));

  assert.deepEqual(Object.keys(zip).sort(), [
    "cards.csv", "cards/MGR-001_Sam-Kato_gold.png", "cards/STF-042_Alex-Kamau_blue.png", "skipped-guests.csv",
  ]);
  assert.deepEqual(progress.at(-1), [2, 2]);
  assert.deepEqual(rendered, [["STF-042", "Staff Party"], ["MGR-001", "Staff Party"]]);
  assert.equal(strFromU8(zip["cards/STF-042_Alex-Kamau_blue.png"]), cards[0].qr);
  const rows = strFromU8(zip["cards.csv"]).replace(/^﻿/, "").trim().split("\r\n");
  assert.equal(rows[0], "Staff ID,Full name,Department,Guest type,Card colour,Card image,QR text");
  assert.equal(rows[2], `MGR-001,Sam Kato,Operations,Manager,Gold,MGR-001_Sam-Kato_gold.png,${cards[1].qr}`);
  assert.match(strFromU8(zip["skipped-guests.csv"]), /X-1,Old Guest,QR has expired\./);
});

test("no skipped file when every card exported", async () => {
  const zip = unzipSync(await buildCardZip({ cards: [card()] }, { renderCard: async (item) => fakePng(item.qr) }));
  assert.equal(zip["skipped-guests.csv"], undefined);
});

// Each character is 1 unit wide, so widths are easy to reason about.
const measure = (text) => [...text].length;

test("long names wrap to two lines and are ellipsized only when they still don't fit", () => {
  assert.deepEqual(wrapLines(measure, "Ann Kamau", 12, 2), { lines: ["Ann Kamau"], fits: true });
  assert.deepEqual(wrapLines(measure, "Christopher Wanjiru Mwangi", 12, 2),
    { lines: ["Christopher", "Wanjiru Mwa…"], fits: false });
  assert.deepEqual(wrapLines(measure, "Christopher Wanjiru Mwangi", 20, 2),
    { lines: ["Christopher Wanjiru", "Mwangi"], fits: true });
  assert.equal(ellipsize(measure, "Operations and Logistics", 10), "Operation…");
  assert.equal(ellipsize(measure, "Ops", 10), "Ops");
});
