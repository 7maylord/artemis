import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
  testDir: "./e2e",
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 1 : 0,
  reporter: "list",
  use: {
    baseURL: "http://localhost:3100",
    trace: "on-first-retry",
    ...devices["Desktop Chrome"],
  },
  webServer: {
    command: "pnpm dev --port 3100",
    // These wallet smoke tests exercise the explicitly unconfigured state.
    // Override local deployment settings so .env cannot change their meaning.
    env: {
      NEXT_PUBLIC_PRIVY_APP_ID: "",
      NEXT_PUBLIC_USDC_ADDRESS: "",
      NEXT_PUBLIC_LP_VAULT_ADDRESS: "",
      NEXT_PUBLIC_UNDERWRITER_ADDRESS: "",
      NEXT_PUBLIC_SETTLEMENT_ADDRESS: "",
      NEXT_PUBLIC_ADAPTER_ADDRESS: "",
      NEXT_PUBLIC_HOOK_ADDRESS: "",
      NEXT_PUBLIC_ARTEMIS_REACTIVE: "",
      NEXT_PUBLIC_ARTEMIS_CALLBACK: "",
      NEXT_PUBLIC_DEMO_FIXTURES: "0",
    },
    url: "http://localhost:3100",
    reuseExistingServer: false,
    timeout: 120_000,
  },
});
