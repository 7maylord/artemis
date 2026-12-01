import { defineConfig, devices } from "@playwright/test";

// Live-config smoke tests. Uses the Next.js env from .env.local and the public
// RPC. Never signs a transaction.
export default defineConfig({
  testDir: "./e2e-live",
  reporter: "list",
  use: {
    baseURL: "http://localhost:3100",
    ...devices["Desktop Chrome"],
  },
  webServer: {
    command: "pnpm dev --port 3100",
    reuseExistingServer: true,
    url: "http://localhost:3100",
    timeout: 120_000,
  },
});
