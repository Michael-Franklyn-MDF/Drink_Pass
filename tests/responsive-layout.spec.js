import { expect, test } from "@playwright/test";

test("all screen headers stay near the top across phone heights without a home indicator", async ({ page }) => {
  for (const role of ["staff", "manager", "bartender"]) {
    await page.goto(`/${role}?demo=1`);

    const topBar = page.locator(".top-bar");
    await expect(topBar).toBeVisible();
    await expect(page.locator(".home-indicator")).toHaveCount(0);

    for (const height of [667, 852, 932]) {
      await page.setViewportSize({ width: 393, height });
      // Layout can lag the resize under load, so retry until it settles.
      const headerTop = () => topBar.evaluate((element) => element.getBoundingClientRect().top);
      await expect.poll(headerTop, { message: `${role} header at ${height}px` }).toBeGreaterThanOrEqual(24);
      await expect.poll(headerTop, { message: `${role} header at ${height}px` }).toBeLessThanOrEqual(44);
    }
  }
});

test("Admin opens a desktop workspace and disables the narrow layout", async ({ page }) => {
  await page.setViewportSize({ width: 393, height: 852 });
  await page.goto("/?role=admin&backend=1");
  await expect(page.getByRole("heading", { name: "Open Admin on a desktop" })).toBeVisible();
  await expect(page.getByLabel("Email")).toHaveCount(0);

  await page.setViewportSize({ width: 1280, height: 800 });
  await expect(page.getByRole("heading", { name: "Sign in", exact: true })).toBeVisible();
  await page.goto("/?role=admin&demo=1");
  const workspace = page.getByRole("region", { name: "Admin workspace" });
  await expect(workspace.getByRole("navigation", { name: "Admin sections" })).toBeVisible();
  expect((await workspace.boundingBox()).width).toBeGreaterThan(1000);
  await expect(page.locator(".bottom-nav")).toHaveCount(0);
  await workspace.getByRole("button", { name: "Orders" }).click();
  await expect(workspace.getByRole("heading", { name: "Served drinks" })).toBeVisible();
});

test("bartender scan layout fits the reference and a short phone viewport", async ({ page }) => {
  for (const height of [812, 667]) {
    await page.setViewportSize({ width: 402, height });
    await page.goto("/bartender?demo=1");

    await expect(page.locator(".screen-title")).toBeVisible();
    await expect(page.locator(".scanner-view")).toBeVisible();
    await expect(page.getByRole("button", { name: "Enable camera" })).toBeVisible();
    await expect(page.locator(".bottom-nav")).toBeVisible();

    const layout = await page.evaluate(() => {
      const bounds = (selector) => {
        const { top, right, bottom } = document.querySelector(selector).getBoundingClientRect();
        return { top, right, bottom };
      };
      return {
        pageHeight: document.documentElement.scrollHeight,
        scanner: bounds(".scanner-view"),
        action: bounds(".screen-actions .button-primary"),
        navigation: bounds(".bottom-nav"),
      };
    });

    expect(layout.pageHeight).toBeLessThanOrEqual(height);
    expect(layout.scanner.right).toBeLessThanOrEqual(402);
    expect(layout.scanner.bottom).toBeLessThan(layout.action.top);
    expect(layout.action.bottom).toBeLessThan(layout.navigation.top);
    expect(layout.navigation.bottom).toBeLessThanOrEqual(height);
  }
});
