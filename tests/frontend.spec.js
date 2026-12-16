import { expect, test } from "@playwright/test";
import { readSheet } from "read-excel-file/node";
import writeWorkbook from "write-excel-file/node";
import QRCode from "qrcode";
import { readFile } from "node:fs/promises";
import { strFromU8, unzipSync, zipSync } from "fflate";
import jsQR from "jsqr";
import { PNG } from "pngjs";

// A downloaded card is a 1296 x 816 PNG (CR80 at about 384 dpi) whose QR still scans.
function readCard(bytes) {
  const png = PNG.sync.read(Buffer.from(bytes));
  expect([png.width, png.height]).toEqual([1296, 816]);
  return jsQR(new Uint8ClampedArray(png.data), png.width, png.height)?.data;
}

async function seedRehearsalVoucher(page) {
  const guest = {
    id: "scan-guest", fullName: "Taylor Demo", identifier: "STF-TEST",
    identifierType: "Staff ID", department: "Operations", role: "staff", allowance: 5, remaining: 5,
  };
  const id = "10000000-1000-4000-8000-000000000001";
  await page.addInitScript(({ guest, id }) => {
    if (localStorage.getItem("drink-pass-event-v1")) return;
    localStorage.setItem("drink-pass-event-v1", JSON.stringify({
      guests: [guest],
      drinks: [{ id: "sparkling-water", name: "Sparkling water", stock: 18 }],
      vouchers: { [id]: { id, guestId: guest.id, drinkId: "sparkling-water", status: "open", expiresAt: Date.now() + 120000 } },
      orders: [],
    }));
  }, { guest, id });
  return "drink-pass:" + id;
}

async function enterCode(page, code) {
  await page.getByLabel("Demo voucher code").fill(code);
  await page.getByRole("button", { name: "Scan code" }).click();
}


const guestCard = (page, text) => page.getByRole("list", { name: "Guests" }).getByRole("listitem").filter({ hasText: text });

test("old guest links show physical-card instructions without loading live data", async ({ page }) => {
  const rpcCalls = [];
  page.on("request", (request) => {
    if (request.url().includes("/rest/v1/rpc/") || request.url().includes("/auth/v1/")) rpcCalls.push(request.url());
  });
  for (const url of [
    "/staff", "/manager?demo=1", "/?role=staff&backend=1",
    "/?role=manager&backend=1&event=00000000-0000-4000-8000-000000000001",
    "/manager?role=admin",
  ]) {
    await page.goto(url);
    await expect(page.getByRole("heading", { name: "Use your physical Drink Pass card" })).toBeVisible();
    await expect(page.getByText("Show your card to the bartender.")).toBeVisible();
    await expect(page.getByRole("button", { name: "Get started" })).toHaveCount(0);
    await expect(page.getByLabel("Invitation code")).toHaveCount(0);
  }
  expect(rpcCalls).toEqual([]);
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto("/");
  await expect(page.getByRole("heading", { name: "Sign in", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Guest list" })).toHaveCount(0);
  await page.setViewportSize({ width: 393, height: 852 });
  await page.goto("/bartender");
  await expect(page.getByRole("heading", { name: "Sign in as Bartender" })).toBeVisible();
});

test("the rehearsal scanner records one order and Admin exports it", async ({ page: bar, context }) => {
  const code = await seedRehearsalVoucher(bar);
  const src = await QRCode.toDataURL(code);
  await bar.addInitScript(({ qr }) => {
    const camera = async () => {
      const canvas = document.createElement("canvas");
      canvas.width = 400;
      canvas.height = 400;
      const image = new Image();
      image.src = qr;
      await image.decode();
      const stream = canvas.captureStream(15);
      const paint = () => canvas.getContext("2d").drawImage(image, 0, 0);
      paint();
      const interval = setInterval(() => {
        if (!stream.active) clearInterval(interval);
        else paint();
      }, 65);
      return stream;
    };
    Object.defineProperty(navigator.mediaDevices, "getUserMedia", { value: camera });
  }, { qr: src });

  await bar.goto("/bartender?demo=1&bar=Bar%202");
  await expect(bar.getByRole("heading", { name: "Scan a voucher" })).toBeVisible();
  await bar.getByRole("button", { name: "Enable camera" }).click();
  await expect(bar.getByRole("heading", { name: "Serve this drink" })).toBeVisible();
  await expect(bar.getByText("Taylor Demo · STF-TEST")).toBeVisible();
  const secondBar = await context.newPage();
  await secondBar.goto("/bartender?demo=1");
  await enterCode(secondBar, code);
  await expect(secondBar.getByRole("heading", { name: "Already redeemed" })).toBeVisible();
  await expect(secondBar.getByText("Taylor Demo · Sparkling water")).toBeVisible();

  const admin = await context.newPage();
  await admin.setViewportSize({ width: 1280, height: 800 });
  await admin.goto("/admin?demo=1");
  await expect(admin.getByText("Demo mode")).toBeVisible();
  await expect(admin.getByRole("button", { name: "Stock" })).toHaveCount(0);
  await admin.getByRole("button", { name: "Orders" }).click();
  await admin.getByLabel("Filter by bartender").selectOption("Bar 2");
  await expect(admin.getByRole("row", { name: /Taylor Demo.*STF-TEST/ })).toBeVisible();
  await expect(admin.getByRole("region", { name: "Standard staff" }).getByText("1 drink", { exact: true })).toBeVisible();
  await expect(admin.getByRole("region", { name: "Order log" }).getByRole("columnheader", { name: "Date" })).toHaveCount(0);
  const downloadPromise = admin.waitForEvent("download");
  await admin.getByRole("button", { name: "Export spreadsheet" }).click();
  const download = await downloadPromise;
  expect(download.suggestedFilename()).toMatch(/^demo-/);
  const rows = await readSheet(await download.path());
  expect(rows[0]).toEqual(["Total drinks", 1, null, null, null]);
  expect(rows).toContainEqual(["Taylor Demo", "STF-TEST", "Bar 2", expect.any(String), expect.any(String)]);

  await admin.evaluate(() => { window.print = () => { document.body.dataset.printed = "yes"; }; });
  await admin.getByRole("button", { name: "Export PDF" }).click();
  await expect(admin.locator("body")).toHaveAttribute("data-printed", "yes");
  await admin.emulateMedia({ media: "print" });
  await expect(admin.getByRole("table").getByText("Taylor Demo")).toHaveCount(2);
  await expect(admin.getByRole("table").getByText("STF-TEST")).toHaveCount(2);
  await expect(admin.getByRole("table").getByText("Operations")).toHaveCount(0);
  await expect(admin.getByRole("table").getByText("Alex Kamau")).toHaveCount(0);
  expect((await admin.pdf()).subarray(0, 5).toString()).toBe("%PDF-");
});

test("Admin still imports and adds Staff and Manager guests", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto("/admin?demo=1");
  await page.getByRole("button", { name: "Guests", exact: true }).click();
  const workbook = await writeWorkbook([
    ["Full name", "Identifier", "Department", "Role", "Vouchers"],
    ["Imported Demo", "STF-IMPORT", "Operations", "staff", 3],
    ["Alex Kamau", "STF-042", "Operations", "staff", 2],
    ["Imported Manager", "MGR-IMPORT", "Operations", "manager", ""],
  ]).toBuffer();
  await page.getByRole("button", { name: "Import" }).click();
  const panel = page.getByRole("dialog");
  await panel.getByLabel("Guest list file").setInputFiles({
    name: "guests.xlsx",
    mimeType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    buffer: workbook,
  });
  await panel.getByRole("button", { name: "Import", exact: true }).click();
  await expect(page.getByText("2 imported. 1 duplicates skipped.")).toBeVisible();
  await page.getByRole("searchbox", { name: "Search guests" }).fill("imported");
  await expect(guestCard(page, /Imported Demo.*3 left/)).toBeVisible();
  await expect(guestCard(page, /Imported Manager.*Manager/)).toBeVisible();
  await expect(page.getByText("Alex Kamau")).toHaveCount(0);

  await page.getByRole("button", { name: "Add guest" }).click();
  await panel.getByLabel("Full name").fill("Added Demo");
  await panel.getByLabel("Staff ID", { exact: true }).fill("STF-ADD");
  await panel.getByLabel("Department").fill("Operations");
  await panel.getByRole("button", { name: "Save" }).click();
  await expect(panel).toBeHidden();
  await page.getByRole("searchbox", { name: "Search guests" }).fill("added");
  await expect(guestCard(page, /Added Demo.*5 left/)).toBeVisible();

  await expect(page.getByRole("button", { name: "Stock" })).toHaveCount(0);
  await expect(page.getByRole("button", { name: /copy invitation/i })).toHaveCount(0);
});

test("Admin imports guest CSVs with text IDs and reports malformed files", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto("/admin?demo=1");
  await page.getByRole("button", { name: "Guests", exact: true }).click();
  await page.getByRole("button", { name: "Import" }).click();
  const panel = page.getByRole("dialog", { name: "Import guests" });
  const download = page.waitForEvent("download");
  await panel.getByRole("link", { name: "Download CSV template" }).click();
  expect((await download).suggestedFilename()).toBe("drink-pass-guest-template.csv");
  const header = "Full name,Staff ID,Department,Guest type,Drink allowance";
  const file = panel.getByLabel("Guest list file");
  const submit = panel.getByRole("button", { name: "Import", exact: true });
  await file.setInputFiles({
    name: "invalid.csv",
    mimeType: "text/csv",
    buffer: Buffer.from(header + '\r\n"Unclosed quote,0001,Operations,Staff'),
  });
  await submit.click();
  await expect(panel.getByRole("alert")).toContainText("Check the CSV format near line 2.");
  await file.setInputFiles({
    name: "Guests.CSV",
    mimeType: "text/csv",
    buffer: Buffer.from("\uFEFF" + header +
      '\r\n"Taylor, ""Tay"" Demo",0007,Operations,Staff,0\r\n\r\nCSV Manager,0008,People,Manager\r\n' +
      'Alex Kamau,STF-042,Operations,Staff\r\n'),
  });
  await submit.click();
  await expect(page.getByText("2 imported. 1 duplicates skipped.")).toBeVisible();
  await expect(guestCard(page, /Taylor, "Tay" Demo.*0007.*0 left/)).toBeVisible();
  await expect(guestCard(page, /CSV Manager.*0008.*Uncapped/)).toBeVisible();
});

test("the Excel guest template has a Guest type dropdown and a self-filling allowance", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto("/admin?demo=1");
  await page.getByRole("button", { name: "Guests", exact: true }).click();
  await page.getByRole("button", { name: "Import" }).click();
  const panel = page.getByRole("dialog", { name: "Import guests" });
  const download = page.waitForEvent("download");
  await panel.getByRole("button", { name: "Download Excel template" }).click();
  const file = await download;
  expect(file.suggestedFilename()).toBe("drink-pass-guest-template.xlsx");
  const archive = unzipSync(new Uint8Array(await readFile(await file.path())));
  const sheet = strFromU8(archive["xl/worksheets/sheet1.xml"]);
  expect(sheet).toContain('<dataValidation type="list"');
  expect(sheet).toContain('sqref="D2:D1001"><formula1>"Staff,Manager"</formula1>');
  expect(sheet).toContain('<c r="E2"><f>IF(D2="","",IF(D2="Manager","Uncapped",5))</f></c>');
  expect(sheet).toContain('state="frozen"');
  expect(await readSheet(await readFile(await file.path()), 1)).toEqual(expect.arrayContaining([
    ["Full name", "Staff ID", "Department", "Guest type", "Drink allowance"],
  ]));

  // Fill it as Excel saves it: typed values plus each formula's calculated result.
  const typed = (ref, text) => `<c r="${ref}" t="inlineStr"><is><t>${text}</t></is></c>`;
  const guests = [["Ann Template", "007", "Operations", "Staff", "5"],
    ["Bo Template", "M-01", "Management", "Manager", "Uncapped"],
    ["Cy Template", "010", "Bar", "Staff", null]];
  let filled = sheet;
  guests.forEach(([name, id, department, type, allowance], index) => {
    const row = index + 2;
    const formula = `<f>IF(D${row}="","",IF(D${row}="Manager","Uncapped",5))</f>`;
    const result = allowance === null ? `<c r="E${row}"><v>3</v></c>`
      : allowance === "5" ? `<c r="E${row}">${formula}<v>5</v></c>`
        : `<c r="E${row}" t="str">${formula}<v>${allowance}</v></c>`;
    filled = filled.replace(new RegExp(`<row r="${row}"[^>]*>.*?</row>`), `<row r="${row}">` +
      typed(`A${row}`, name) + typed(`B${row}`, id) + typed(`C${row}`, department) + typed(`D${row}`, type) +
      result + "</row>");
  });
  // Unused rows keep an empty calculated result.
  filled = filled.replace(/<c r="(E\d+)"><f>([^<]*)<\/f><\/c>/g, '<c r="$1" t="str"><f>$2</f><v></v></c>');
  archive["xl/worksheets/sheet1.xml"] = new TextEncoder().encode(filled);

  await panel.getByLabel("Guest list file").setInputFiles({
    name: "filled-template.xlsx",
    mimeType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    buffer: Buffer.from(zipSync(archive)),
  });
  await panel.getByRole("button", { name: "Import", exact: true }).click();
  await expect(page.getByText("3 imported. 0 duplicates skipped.")).toBeVisible();
  await page.getByRole("searchbox", { name: "Search guests" }).fill("template");
  await expect(guestCard(page, /Ann Template.*007.*5 left/)).toBeVisible();
  await expect(guestCard(page, /Bo Template.*M-01.*Uncapped/)).toBeVisible();
  await expect(guestCard(page, /Cy Template.*010.*3 left/)).toBeVisible();
});

test("the rehearsal bartender can still manage the rehearsal drink list", async ({ page: bar }) => {
  await bar.goto("/bartender?demo=1");
  const nav = bar.getByRole("navigation", { name: "Bartender sections" });
  await expect(nav.getByRole("button", { name: "Scan", exact: true })).toHaveAttribute("aria-current", "page");
  await expect(bar.getByRole("button", { name: "Add drink" })).toHaveCount(0);
  await nav.getByRole("button", { name: "Drinks" }).click();
  await expect(bar.getByRole("heading", { name: "Drinks and stock" })).toBeVisible();
  await expect(nav.getByRole("button", { name: "Drinks" })).toHaveAttribute("aria-current", "page");
  await bar.getByRole("button", { name: "Add drink" }).click();
  const dialog = bar.getByRole("dialog");
  await dialog.getByLabel("Drink name").fill("Tonic water");
  await dialog.getByLabel("Bottles in stock").fill("1");
  await dialog.getByRole("button", { name: "Save" }).click();
  const tonic = bar.getByRole("listitem", { name: "Tonic water" });
  await expect(tonic.getByText("1 bottle · Available")).toBeVisible();

  await bar.getByRole("button", { name: "Disable Tonic water" }).click();
  await expect(tonic.getByText("1 bottle · Disabled")).toBeVisible();
  await bar.getByRole("button", { name: "Enable Tonic water" }).click();
  await expect(tonic.getByText("1 bottle · Available")).toBeVisible();
  await bar.getByRole("button", { name: "Restock Tonic water" }).click();
  await dialog.getByLabel("Bottles to add").fill("3");
  await dialog.getByRole("button", { name: "Save" }).click();
  await expect(tonic.getByText("4 bottles · Available")).toBeVisible();
});

test("live Admin exports separate counts and order logs for Staff and Managers", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  const event = {
    id: "10000000-1000-4000-8000-000000000001",
    name: "Card event", date: "2026-11-27", usesCards: true, defaultVouchers: 5,
  };
  const guest = {
    id: "guest", fullName: "Test Manager", identifier: "MGR-TEST", department: "Test", role: "manager",
    invite: "old-test-invite-do-not-display", remaining: null,
  };
  const staff = { id: "staff", fullName: "Test Staff", staffId: "STF-TEST", role: "staff" };
  const manager = { ...guest, staffId: "MGR-TEST" };
  const orders = [
    { id: "first", guest: staff, scannedAt: 1795780860000, bartender: "Amina" },
    { id: "second", guest: manager, scannedAt: 1795780560000, bartender: "Brian" },
    { id: "third", guest: staff, scannedAt: 1795780260000, bartender: "Amina" },
  ];
  await page.addInitScript(() => {
    localStorage.setItem("drink-pass-auth-admin", JSON.stringify({
      access_token: "local-test-token",
      refresh_token: "local-test-refresh",
      expires_at: Math.floor(Date.now() / 1000) + 3600,
      user: { id: "test-admin" },
    }));
  });
  await page.route("**/rest/v1/rpc/drink_pass_state", (route) => route.fulfill({
    json: { event, events: [event], guests: [guest], drinks: [], orders },
  }));
  await page.goto("/?backend=1&role=admin&event=" + event.id);
  await page.getByRole("button", { name: "Guests", exact: true }).click();
  await expect(guestCard(page, /Test Manager.*Manager/)).toBeVisible();
  const topbar = page.locator(".admin-topbar");
  await expect(topbar.getByText("27 Nov 2026", { exact: true })).toBeVisible();
  await topbar.getByRole("button", { name: new RegExp("Event: " + event.name) }).click();
  const switcher = page.getByRole("dialog", { name: "Your events" });
  await expect(switcher.getByRole("button", { name: new RegExp(event.name) })).toHaveAttribute("aria-current", "true");
  await expect(switcher.getByRole("button", { name: "+ New event" })).toBeVisible();
  await switcher.getByRole("button", { name: "Close" }).click();
  await expect(switcher).toBeHidden();
  await expect(topbar.getByRole("button", { name: "Sign out" })).toBeVisible();
  await expect(topbar.getByRole("navigation", { name: "Admin sections" })).toBeVisible();
  await expect(page.getByRole("button", { name: /copy invitation/i })).toHaveCount(0);
  await expect(page.getByRole("link")).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Drinks", exact: true })).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Stock", exact: true })).toHaveCount(0);

  await page.getByRole("button", { name: "Orders" }).click();
  await expect(page.getByText("3 drinks served")).toBeVisible();
  await expect(page.getByRole("region", { name: "Standard staff" }).getByText("2 drinks")).toBeVisible();
  await expect(page.getByRole("region", { name: "Managers" }).getByText("1 drink", { exact: true })).toBeVisible();
  const log = page.getByRole("region", { name: "Order log" });
  await expect(log.getByRole("row", { name: /Test Staff.*STF-TEST.*Amina/ }).first()).toBeVisible();
  await expect(log.getByText("Test Manager")).toHaveCount(0);
  await expect(log.getByRole("columnheader", { name: "Date" })).toBeVisible();
  await page.getByRole("button", { name: /^Managers/ }).click();
  await expect(log.getByRole("row", { name: /Test Manager.*MGR-TEST.*Brian/ })).toBeVisible();
  await expect(log.getByText("Test Staff")).toHaveCount(0);

  const pendingDownload = page.waitForEvent("download");
  await page.getByRole("button", { name: "Export spreadsheet" }).click();
  const path = await (await pendingDownload).path();
  const staffRows = await readSheet(path, 1);
  const managerRows = await readSheet(path, 2);
  expect(staffRows).toContainEqual(["Test Staff", "STF-TEST", 2, null, null]);
  expect(staffRows.filter((row) => row[2] === "Amina")).toHaveLength(2);
  expect(managerRows).toContainEqual(["Test Manager", "MGR-TEST", 1, null, null]);
  expect(managerRows).toContainEqual(["Test Manager", "MGR-TEST", "Brian", expect.any(String), expect.any(String)]);
  expect(staffRows.flat()).not.toContain("MGR-TEST");
  expect(managerRows.flat()).not.toContain("STF-TEST");

  await page.emulateMedia({ media: "print" });
  await expect(page.getByRole("heading", { name: "Standard staff", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Managers", exact: true })).toBeVisible();
  await expect(page.getByRole("table")).toHaveCount(4);
});

test("live Admin views, downloads and deliberately replaces a guest QR", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  const event = {
    id: "10000000-1000-4000-8000-000000000001",
    name: "Card event", date: "2026-11-27", usesCards: true, defaultVouchers: 5,
  };
  const guest = {
    id: "10000000-1000-4000-8000-000000000002",
    fullName: "Test Staff", identifier: "STAFF-QR", department: "Test", role: "staff", remaining: 4,
  };
  const original = "10000000-1000-4000-8000-000000000003";
  const replacement = "10000000-1000-4000-8000-000000000004";
  let cardId = original;
  const calls = [];
  await page.addInitScript(() => {
    localStorage.setItem("drink-pass-auth-admin", JSON.stringify({
      access_token: "local-test-token",
      refresh_token: "local-test-refresh",
      expires_at: Math.floor(Date.now() / 1000) + 3600,
      user: { id: "test-admin" },
    }));
  });
  await page.route("**/rest/v1/rpc/drink_pass_state", (route) => route.fulfill({
    json: { event, events: [event], guests: [guest], drinks: [], orders: [] },
  }));
  await page.route("**/rest/v1/rpc/drink_pass_guest_card", (route) => {
    const body = route.request().postDataJSON();
    calls.push(body);
    if (body.p_action === "replace") cardId = replacement;
    return route.fulfill({ json: { cardId, cardType: "blue", qr: "v1." + cardId + ".signed" } });
  });
  await page.goto("/admin?event=" + event.id);
  await page.getByRole("button", { name: "Guests", exact: true }).click();
  const row = guestCard(page, /Test Staff/);
  await row.getByRole("button", { name: "Manage QR for Test Staff" }).click();
  const dialog = page.getByRole("dialog", { name: "Guest QR code" });
  const qr = dialog.getByRole("img", { name: "Drink Pass card for Test Staff" });
  await expect(qr).toBeVisible();
  const currentImage = await qr.getAttribute("src");
  const download = page.waitForEvent("download");
  await dialog.getByRole("link", { name: "Download card" }).click();
  expect((await download).suggestedFilename()).toBe("drink-pass-card-STAFF-QR.png");
  expect(readCard(await readFile(await (await download).path()))).toBe("v1." + original + ".signed");
  await dialog.getByRole("button", { name: "Regenerate QR" }).click();
  await expect(dialog.getByText("The previous QR will stop working.")).toBeVisible();
  await dialog.getByRole("button", { name: "Cancel" }).click();
  expect(calls).toHaveLength(1);
  await expect(qr).toHaveAttribute("src", currentImage);
  await dialog.getByRole("button", { name: "Regenerate QR" }).click();
  await dialog.getByRole("button", { name: "Replace QR" }).click();
  await expect(qr).not.toHaveAttribute("src", currentImage);
  await expect(dialog.getByText("New QR generated.")).toBeVisible();
  expect(calls).toEqual([
    { p_event: event.id, p_guest: guest.id, p_action: "view" },
    { p_event: event.id, p_guest: guest.id, p_action: "replace", p_expected_card: original },
  ]);
  await dialog.getByRole("button", { name: "Close" }).click();
  await expect(row.getByText("4 left")).toBeVisible();
});

test("live Admin downloads every guest card as a ZIP for printing", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  const event = {
    id: "10000000-1000-4000-8000-000000000001",
    name: "Staff Party 2026", date: "2026-12-12", usesCards: true, defaultVouchers: 5,
  };
  const guests = [
    { id: "g1", fullName: "Alex Kamau", identifier: "STF-042", department: "Ops", role: "staff", remaining: 5 },
    { id: "g2", fullName: "Sam Kato", identifier: "MGR-001", department: "Ops", role: "manager", remaining: null },
    { id: "g3", fullName: "Old Guest", identifier: "STF-001", department: "Ops", role: "staff", remaining: 5 },
  ];
  const cards = [
    { staffId: "MGR-001", fullName: "Sam Kato", department: "Ops", role: "manager", cardType: "gold", issued: false,
      qr: "v1.10000000-1000-4000-8000-000000000012.signed-manager" },
    { staffId: "STF-042", fullName: "Alex Kamau", department: "Ops", role: "staff", cardType: "blue", issued: true,
      qr: "v1.10000000-1000-4000-8000-000000000011.signed-staff" },
  ];
  const skipped = [{ staffId: "STF-001", fullName: "Old Guest", reason: "QR has expired. Regenerate it in Manage QR." }];
  const requests = [];
  await page.addInitScript(() => {
    localStorage.setItem("drink-pass-auth-admin", JSON.stringify({
      access_token: "local-test-token", refresh_token: "local-test-refresh",
      expires_at: Math.floor(Date.now() / 1000) + 3600, user: { id: "test-admin" },
    }));
  });
  await page.route("**/rest/v1/rpc/drink_pass_state", (route) => route.fulfill({
    json: { event, events: [event], guests, drinks: [], orders: [] },
  }));
  await page.route("**/rest/v1/rpc/drink_pass_guest_cards_export", (route) => {
    requests.push(route.request().postDataJSON());
    return route.fulfill({ json: { eventName: event.name, cards, skipped } });
  });
  await page.goto("/admin?event=" + event.id);
  await page.getByRole("button", { name: "Guests", exact: true }).click();

  await page.getByRole("button", { name: "Download all cards" }).click();
  const dialog = page.getByRole("dialog", { name: "Download all cards" });
  await expect(dialog.getByText("Every card works as a drink pass.")).toBeVisible();
  await dialog.getByRole("button", { name: "Cancel" }).click();
  expect(requests).toHaveLength(0);

  await page.getByRole("button", { name: "Download all cards" }).click();
  const pendingDownload = page.waitForEvent("download");
  await dialog.getByRole("button", { name: "Download ZIP" }).click();
  const download = await pendingDownload;
  expect(download.suggestedFilename()).toBe("drink-pass-cards-staff-party-2026.zip");
  expect(requests).toEqual([{ p_event: event.id }]);
  await expect(dialog.getByText("Downloaded 2 cards. 1 new QR was issued for guests who had none.")).toBeVisible();
  await expect(dialog.getByText(/Old Guest · STF-001 · QR has expired/)).toBeVisible();

  const zip = unzipSync(await readFile(await download.path()));
  expect(Object.keys(zip).sort()).toEqual([
    "cards.csv", "cards/MGR-001_Sam-Kato_gold.png", "cards/STF-042_Alex-Kamau_blue.png", "skipped-guests.csv",
  ]);
  expect(readCard(zip["cards/MGR-001_Sam-Kato_gold.png"])).toBe(cards[0].qr);
  expect(readCard(zip["cards/STF-042_Alex-Kamau_blue.png"])).toBe(cards[1].qr);
  const csv = strFromU8(zip["cards.csv"]).replace(/^\uFEFF/, "").trim().split("\r\n");
  expect(csv).toEqual([
    "Staff ID,Full name,Department,Guest type,Card colour,Card image,QR text",
    `MGR-001,Sam Kato,Ops,Manager,Gold,MGR-001_Sam-Kato_gold.png,${cards[0].qr}`,
    `STF-042,Alex Kamau,Ops,Staff,Blue,STF-042_Alex-Kamau_blue.png,${cards[1].qr}`,
  ]);
  await dialog.getByRole("button", { name: "Close" }).click();
  await expect(dialog).toHaveCount(0);
});

test("live Admin opens on an overview that keeps up with new drinks", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  const event = {
    id: "10000000-1000-4000-8000-000000000001",
    name: "Card event", date: "2026-11-27", usesCards: true, defaultVouchers: 5,
  };
  const guests = [
    { id: "staff", fullName: "Test Staff", identifier: "STF-TEST", department: "Ops", role: "staff", allowance: 5, remaining: 3 },
    { id: "other", fullName: "Other Staff", identifier: "STF-OTHER", department: "Ops", role: "staff", allowance: 5, remaining: 5 },
    { id: "manager", fullName: "Test Manager", identifier: "MGR-TEST", department: "Ops", role: "manager", allowance: 5, remaining: null },
  ];
  const guest = (id) => {
    const { fullName, identifier, role } = guests.find((item) => item.id === id);
    return { id, fullName, staffId: identifier, role };
  };
  const start = new Date(2026, 10, 27, 20, 0).getTime();
  const orders = [
    { id: "first", guest: guest("staff"), scannedAt: start - 50 * 60_000, bartender: "Bar 1" },
    { id: "second", guest: guest("manager"), scannedAt: start - 20 * 60_000, bartender: "Bar 2" },
    { id: "third", guest: guest("staff"), scannedAt: start - 5 * 60_000, bartender: "Bar 1" },
  ];
  await page.clock.install({ time: start });
  await page.addInitScript(() => {
    localStorage.setItem("drink-pass-auth-admin", JSON.stringify({
      access_token: "local-test-token", refresh_token: "local-test-refresh",
      expires_at: Math.floor(Date.now() / 1000) + 3600, user: { id: "test-admin" },
    }));
  });
  let requests = 0;
  await page.route("**/rest/v1/rpc/drink_pass_state", (route) => {
    requests += 1;
    return route.fulfill({ json: { event, events: [event], guests, drinks: [], orders } });
  });
  await page.goto("/admin?event=" + event.id);

  await expect(page.getByRole("heading", { name: "Overview", level: 1 })).toBeVisible();
  const tile = (name) => page.getByRole("region", { name, exact: true });
  await expect(tile("Drinks served")).toContainText("3");
  await expect(tile("Drinks served")).toContainText("Staff 2");
  await expect(tile("Drinks served")).toContainText("Managers 1");
  await expect(tile("Guests served")).toContainText("2 / 3");
  await expect(tile("Staff drinks left")).toContainText("8 / 10");
  await expect(tile("Last drink")).toContainText("5 min ago");
  await expect(page.locator(".bar-list li").first()).toHaveText(/Bar 1\s*2/);
  await expect(page.getByRole("table", { name: "Latest drinks" }).getByRole("row").nth(1)).toContainText("Test Staff");

  // A drink confirmed at a bar appears without reloading the page.
  const before = requests;
  orders.push({ id: "fourth", guest: guest("other"), scannedAt: start + 10_000, bartender: "Bar 2" });
  guests[1].remaining = 4;
  await page.clock.runFor(3_000);
  await expect.poll(() => requests).toBeGreaterThan(before);
  await expect(tile("Drinks served")).toContainText("4");
  await expect(tile("Guests served")).toContainText("3 / 3");
  await expect(tile("Last drink")).toContainText("just now");

  await page.getByRole("button", { name: "See all" }).click();
  await expect(page.getByRole("heading", { name: "Served drinks" })).toBeVisible();
});

test("live Admin shows its layout while loading and offers a retry when slow", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  const event = {
    id: "10000000-1000-4000-8000-000000000001",
    name: "Card event", date: "2026-11-27", usesCards: true, defaultVouchers: 5,
  };
  await page.clock.install();
  await page.addInitScript(() => {
    localStorage.setItem("drink-pass-auth-admin", JSON.stringify({
      access_token: "local-test-token", refresh_token: "local-test-refresh",
      expires_at: Math.floor(Date.now() / 1000) + 3600, user: { id: "test-admin" },
    }));
  });
  let requests = 0;
  let answer = false;
  await page.route("**/rest/v1/rpc/drink_pass_state", async (route) => {
    requests += 1;
    if (!answer) return; // Leave the request hanging, like a slow network.
    await route.fulfill({ json: { event, events: [event], guests: [], drinks: [], orders: [] } });
  });
  await page.goto("/admin?event=" + event.id);

  const skeleton = page.locator(".admin-skeleton");
  await expect(skeleton).toBeAttached();
  await expect(page.getByRole("heading", { name: "Connect to Drink Pass" })).toHaveCount(0);
  await page.clock.runFor(300);
  await expect(skeleton).toBeVisible();
  await expect(skeleton.locator(".admin-topbar img[alt='Drink Pass']").first()).toBeAttached();
  await expect(page.getByText("Still connecting to Drink Pass…")).toHaveCount(0);

  await page.clock.runFor(8_000);
  await expect(page.getByText("Still connecting to Drink Pass…")).toBeVisible();
  const before = requests;
  answer = true;
  await page.getByRole("button", { name: "Try again" }).click();
  await expect.poll(() => requests).toBeGreaterThan(before);
  await expect(page.getByRole("heading", { name: "Overview", level: 1 })).toBeVisible();
  await expect(skeleton).toHaveCount(0);
});
