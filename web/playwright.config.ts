import { defineConfig, devices } from '@playwright/test';
import { mkdirSync } from 'node:fs';
import { resolve } from 'node:path';

// macOS 27 protects the real Firefox app-data directory even with -profile.
// Keep the automation browser's bookkeeping separate from the user's browser.
// https://github.com/microsoft/playwright/issues/42768
const firefoxHome = resolve(import.meta.dirname, '../artifacts/web/firefox-home');
if (process.platform === 'darwin') mkdirSync(firefoxHome, { recursive: true });

export default defineConfig({
  testDir: './tests',
  fullyParallel: true,
  workers: 1,
  reporter: [
    ['list'],
    ['html', { open: 'never' }],
    ['json', { outputFile: 'test-results/results.json' }],
  ],
  use: {
    baseURL: 'http://127.0.0.1:4173',
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  webServer: [
    {
      command: 'npm run dev -- --port 4173 --strictPort',
      url: 'http://127.0.0.1:4173/spike/',
      reuseExistingServer: !process.env.CI && process.env.RELO_SHARED_LAYOUT !== '1',
    },
    {
      command: '../scripts/web preview',
      url: 'http://127.0.0.1:4174',
      reuseExistingServer: !process.env.CI,
    },
  ],
  projects: [
    { name: 'chromium', use: { ...devices['Desktop Chrome'] } },
    {
      name: 'firefox',
      use: {
        ...devices['Desktop Firefox'],
        launchOptions:
          process.platform === 'darwin'
            ? { env: { ...process.env, CFFIXED_USER_HOME: firefoxHome } }
            : {},
      },
    },
    { name: 'webkit', use: { ...devices['Desktop Safari'] } },
  ],
});
