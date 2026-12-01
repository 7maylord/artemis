import { expect, test } from "@playwright/test";

// Smoke test against the live deployment configuration. Uses the public RPC
// and never signs a transaction. Expects the manifest-driven addresses to be
// configured in the Next.js dev server environment.
test("live pages render configured contract state", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByText("Contracts are not configured", { exact: false })).toHaveCount(0);
  await expect(page.getByText("0x4581BCE8F0BF0593900237Ad4Ac71113559210C7", { exact: false })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Strategy overview" })).toBeVisible();

  await page.goto("/lp");
  await expect(page.getByRole("heading", { name: "LP desk" })).toBeVisible();
  await expect(page.getByRole("button", { name: /Enroll/ })).toBeVisible();

  await page.goto("/underwriter");
  await expect(page.getByRole("heading", { name: "Underwriter desk" })).toBeVisible();
  await expect(page.getByRole("button", { name: /Redeem all shares/ })).toBeVisible();

  await page.goto("/demo");
  await expect(page.getByRole("heading", { name: "Live strategy demo" })).toBeVisible();
  await expect(page.getByRole("button", { name: /Mint 1,000 USDC/ })).toBeVisible();
  await expect(page.getByRole("button", { name: /Swap 20 USDC/ })).toBeVisible();

  await page.goto("/activity");
  await expect(page.getByRole("heading", { name: "Hedge attempts" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Recent events" })).toBeVisible();
});
