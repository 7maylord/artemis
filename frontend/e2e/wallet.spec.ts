import { expect, test } from "@playwright/test";

const ACCOUNT = "0x1111111111111111111111111111111111111111";
const HASH = "0x2222222222222222222222222222222222222222222222222222222222222222";

/** Minimal EIP-1193 provider that starts on the wrong chain and can switch. */
const fakeProvider = `
  (() => {
    let chain = '0x1';
    const listeners = {};
    const emit = (event, payload) => (listeners[event] || []).forEach((fn) => fn(payload));
    window.ethereum = {
      request: async ({ method, params }) => {
        switch (method) {
          case 'eth_accounts':
          case 'eth_requestAccounts':
            return ['${ACCOUNT}'];
          case 'eth_chainId':
            return chain;
          case 'wallet_switchEthereumChain':
            chain = params[0].chainId;
            emit('chainChanged', chain);
            return null;
          default:
            throw new Error('unsupported method: ' + method);
        }
      },
      on: (event, fn) => { (listeners[event] ||= []).push(fn); },
      removeListener: (event, fn) => {
        listeners[event] = (listeners[event] || []).filter((item) => item !== fn);
      },
    };
  })();
`;

test("reports when contracts are not configured", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByText("Contracts are not configured", { exact: false })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Strategy overview", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Epoch", exact: true })).toBeVisible();
});

test("connects, detects the wrong chain, and switches network", async ({ page }) => {
  await page.addInitScript(fakeProvider);
  await page.goto("/");

  // The provider exposes an account on mount, so the wallet auto-connects.
  await expect(page.getByRole("button", { name: "0x1111…1111" })).toBeVisible();
  await expect(page.getByRole("button", { name: /switch to unichain sepolia/i })).toBeVisible();

  await page.getByRole("button", { name: /switch to unichain sepolia/i }).click();
  await expect(page.getByText("Correct network")).toBeVisible();
});

test("keeps a pending transaction visible after reload", async ({ page }) => {
  await page.addInitScript(({ hash }) => {
    window.localStorage.setItem(
      "artemis.pending-txs",
      JSON.stringify([{ hash, label: "LP enroll", at: Date.now() }]),
    );
  }, { hash: HASH });

  await page.goto("/lp");
  await expect(page.getByText("Pending / recent transactions")).toBeVisible();
  await expect(page.getByRole("link", { name: /LP enroll/ })).toBeVisible();
});
