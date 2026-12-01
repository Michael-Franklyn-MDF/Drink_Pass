// Run with: node --test tests/unit/
import assert from "node:assert/strict";
import { test } from "node:test";
import { unzipSync, strFromU8 } from "fflate";
import jsQR from "jsqr";
import { PNG } from "pngjs";
import {
  buildCardZip, cardFileNames, exportFileName, safePart, toCsv,
} from "../../src/cardExport.js";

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
  assert.equal(exportFileName("Staff Party 2026"), "drink-pass-qr-codes-staff-party-2026.zip");
});

test("CSV escapes quotes, commas and formula-like cells", () => {
  const csv = toCsv([["Name", "ID"], ['Ann "AJ", Jr', "=1+1"], ["-5", "@x"]]);
  assert.equal(csv, '﻿Name,ID\r\n"Ann ""AJ"", Jr",\'=1+1\r\n\'-5,\'@x\r\n');
});

test("the ZIP holds one scannable PNG per card, the CSV and skipped guests", async () => {
  const cards = [card(), card({ staffId: "MGR-001", fullName: "Sam Kato", role: "manager", cardType: "gold",
    qr: "v1.00000000-0000-4000-8000-000000000002.sig" })];
  const progress = [];
  const zip = unzipSync(await buildCardZip({
    cards, skipped: [{ staffId: "X-1", fullName: "Old Guest", reason: "QR has expired." }],
  }, (done, total) => progress.push([done, total])));

  assert.deepEqual(Object.keys(zip).sort(), [
    "cards.csv", "qr-codes/MGR-001_Sam-Kato_gold.png", "qr-codes/STF-042_Alex-Kamau_blue.png", "skipped-guests.csv",
  ]);
  assert.deepEqual(progress.at(-1), [2, 2]);
  const rows = strFromU8(zip["cards.csv"]).replace(/^﻿/, "").trim().split("\r\n");
  assert.equal(rows[0], "Staff ID,Full name,Department,Guest type,Card colour,QR image,QR text");
  assert.equal(rows[2], `MGR-001,Sam Kato,Operations,Manager,Gold,MGR-001_Sam-Kato_gold.png,${cards[1].qr}`);
  assert.match(strFromU8(zip["skipped-guests.csv"]), /X-1,Old Guest,QR has expired\./);

  const png = PNG.sync.read(Buffer.from(zip["qr-codes/STF-042_Alex-Kamau_blue.png"]));
  assert.equal(png.width, 1024);
  assert.equal(jsQR(new Uint8ClampedArray(png.data), png.width, png.height)?.data, cards[0].qr);
});

test("no skipped file when every card exported", async () => {
  const zip = unzipSync(await buildCardZip({ cards: [card()] }));
  assert.equal(zip["skipped-guests.csv"], undefined);
});
