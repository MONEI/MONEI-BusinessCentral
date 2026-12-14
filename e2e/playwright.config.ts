import { defineConfig } from '@playwright/test';

// Traces and videos stay off: the setup spec types the MONEI API key into the BC web client.
// The workflow scans every uploaded file for the key; the canary proves that the scan can read the report.
export default defineConfig({
  testDir: './specs',
  timeout: 300_000,
  expect: { timeout: 30_000 },
  retries: 0,
  workers: 1,
  reporter: [['list'], ['html', { open: 'never' }]],
  metadata: { scanCanary: process.env.E2E_SCAN_CANARY ?? '' },
  use: {
    trace: 'off',
    video: 'off',
    screenshot: 'only-on-failure',
    locale: 'en-US',
    viewport: { width: 1600, height: 1000 },
    actionTimeout: 60_000,
    navigationTimeout: 180_000,
  },
  projects: [
    { name: 'setup', testMatch: /setup\.ts/ },
    // Each spec creates one MONEI test payment: 4 per run, under the 10 that the rate limit shared with WooCommerce CI allows.
    { name: 'payments', testMatch: /(card|bizum|email|print)\.spec\.ts/, dependencies: ['setup'] },
    // The docs screenshots, only on request: e2e.yml dispatched with docs_shots. It makes one more test payment.
    ...(process.env.E2E_DOCS_SHOTS === '1' ? [{ name: 'docs-shots', testMatch: /docs-shots\.ts/, dependencies: ['setup'] }] : []),
  ],
});
