import { expect, type Page } from '@playwright/test';

// Pays a MONEI hosted payment page with a test payment method, and reads payments through the MONEI API.
// Selectors as in MONEI-WooCommerce tests/playwright/utils/checkout.js and e2e/scripts/capture-fixtures.ts.

const API_URL = 'https://api.monei.com/v1';

// Visa, always challenged by 3DS v2.1. In test mode the issuer page is MONEI's simulator ("Complete" / "Fail").
const TEST_CARD = '4444444444444406';
const CARD_EXPIRY = '1234';
const CARD_CVC = '123';

// Test Bizum approves every amount below EUR 5 for this number (docs.monei.com/testing).
const TEST_BIZUM_PHONE = '500000000';

const FINAL_TIMEOUT = 120_000;

export type PaymentMethod = 'card' | 'bizum';

export interface MoneiPayment {
  id: string;
  status: string;
  statusCode?: string;
  statusMessage?: string;
  amount: number;
  currency: string;
  orderId: string;
  livemode: boolean;
  billingDetails?: { address?: { country?: string } };
  metadata?: Record<string, string>;
  traceDetails?: { source?: string; sourceVersion?: string; userAgent?: string };
  paymentMethod?: { method?: string };
}

export function getApiKey(): string {
  const key = process.env.MONEI_TEST_API_KEY?.trim();
  if (!key) {
    throw new Error('MONEI_TEST_API_KEY is not set. Set the repo secret (CI) or export it from e2e/.env (local run).');
  }
  if (!key.startsWith('pk_test_')) {
    throw new Error('MONEI_TEST_API_KEY is not a test key (pk_test_...). The e2e never pays with a live key.');
  }
  return key;
}

export function getPaymentId(link: string): string {
  const match = /\/payments\/([0-9a-f]{40})/.exec(link);
  if (!match) {
    throw new Error(`Not a MONEI payment link: ${link}`);
  }
  return match[1];
}

export async function getPayment(paymentId: string): Promise<MoneiPayment> {
  const response = await fetch(`${API_URL}/payments/${paymentId}`, { headers: { Authorization: getApiKey() } });
  if (!response.ok) {
    throw new Error(`GET /v1/payments/${paymentId} answered ${response.status}: ${await response.text()}`);
  }
  return (await response.json()) as MoneiPayment;
}

async function payByCard(page: Page): Promise<void> {
  await page.getByRole('textbox', { name: 'Name on Card' }).fill('Ada Lovelace');
  const card = page.frameLocator('iframe[src*="inner-card-input"]');
  for (const [testId, text] of [
    ['card-number-input', TEST_CARD],
    ['expiry-date-input', CARD_EXPIRY],
    ['cvc-input', CARD_CVC],
  ]) {
    const input = card.getByTestId(testId);
    await expect(input).toBeEditable({ timeout: 60_000 });
    await input.click();
    // Key by key: the card input formats and moves to the next field on key events.
    await input.pressSequentially(text, { delay: 40 });
  }
  await expect(card.getByTestId('expiry-date-input')).toHaveValue('12 / 34');
  await page.getByRole('button', { name: /^Pay / }).click();
  // The hosted page redirects the whole browser to the 3DS simulator.
  const complete = page.getByTestId('complete-button').or(page.getByRole('button', { name: 'Complete', exact: true }));
  await complete.first().click({ timeout: 60_000 });
}

async function payByBizum(page: Page): Promise<void> {
  await page.frameLocator('iframe[src*="inner-bizum-button"]').getByRole('button', { name: /Bizum/ }).click();
  const bizum = page.frameLocator('iframe[src*="inner-bizum/"]');
  const phone = bizum.getByRole('textbox', { name: 'Enter your phone number' });
  await expect(phone).toBeEditable({ timeout: 60_000 });
  await phone.click();
  await phone.pressSequentially(TEST_BIZUM_PHONE, { delay: 60 });
  // The modal formats the number as it is typed; a lost key shows as a short value here, not as a decline later.
  await expect(phone).toHaveValue('500 00 00 00');
  await bizum.getByRole('button', { name: /^Pay / }).click();
}

/**
 * Pays a MONEI hosted payment page once and waits until MONEI reports a final status.
 * One attempt only: the app sends autoRecover false, so a declined link cannot be paid again.
 */
export async function payLink(page: Page, link: string, method: PaymentMethod): Promise<MoneiPayment> {
  const paymentId = getPaymentId(link);
  await page.goto(link);
  if (method === 'card') {
    await payByCard(page);
  } else {
    await payByBizum(page);
  }

  let payment: MoneiPayment | undefined;
  await expect
    .poll(
      async () => {
        payment = await getPayment(paymentId);
        return payment.status;
      },
      { message: `payment ${paymentId} did not leave PENDING`, timeout: FINAL_TIMEOUT, intervals: [2_000] },
    )
    .not.toMatch(/^PENDING/);
  expect(payment!.status, `${method} payment declined: ${payment!.statusCode} ${payment!.statusMessage}`).toBe('SUCCEEDED');
  return payment!;
}
