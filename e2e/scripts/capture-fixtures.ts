// Captures the MONEI API responses that the AL tests replay through `MONEI Http Mock`.
//
// Run by hand from the repo root, with the test key in e2e/.env (MONEI_TEST_API_KEY=...):
//   node e2e/scripts/capture-fixtures.ts
// It needs Node 22.18 or later (type stripping) and `npm ci` in e2e (Playwright pays on the hosted page).
// It creates 4 test payments. The test account allows 60 per minute and 1000 per day, shared with other CI.
//
// Only sanitized files are written: the files in test/fixtures have every account-identifying value
// replaced; the shape is kept as MONEI returned it.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from '@playwright/test';

type Json = Record<string, unknown>;
type Captured = { status: number; body: Json };

const API_URL = 'https://api.monei.com/v1';
const USER_AGENT = 'MONEI/BusinessCentral/1.0.0 (BC fixture capture)';
const COMMAND = 'node e2e/scripts/capture-fixtures.ts';
const CAPTURE_DATE = new Date().toISOString().slice(0, 10);
const REPO_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const FIXTURES_DIR = join(REPO_ROOT, 'test', 'fixtures');

const PLACEHOLDER_ACCOUNT_ID = '00000000-0000-0000-0000-000000000000';
const PLACEHOLDER_IP = '192.0.2.1';
const PLACEHOLDER_API_KEY = 'pk_test_****0000';
const PLACEHOLDER_FINGERPRINT = '0'.repeat(64);
const PLACEHOLDER_COMPANY_ID = '11111111-2222-3333-4444-555555555555';

// Visa, 3DS challenge on the MONEI simulator. Expiry 12/34, CVC 123.
const TEST_CARD = '4444444444444406';

const apiKey = readApiKey();
let accountId = '';

function readApiKey(): string {
  const env = readFileSync(join(REPO_ROOT, 'e2e', '.env'), 'utf8');
  const match = /^MONEI_TEST_API_KEY=(.+)$/m.exec(env);
  if (!match || !match[1].trim()) throw new Error('MONEI_TEST_API_KEY is missing in e2e/.env.');
  const key = match[1].trim();
  if (!key.startsWith('pk_test_')) throw new Error('MONEI_TEST_API_KEY in e2e/.env is not a test key.');
  return key;
}

async function callApi(method: string, path: string, body?: Json): Promise<Captured> {
  const response = await fetch(API_URL + path, {
    method,
    headers: {
      Authorization: apiKey,
      'User-Agent': USER_AGENT,
      ...(body ? { 'Content-Type': 'application/json' } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await response.text();
  const parsed = JSON.parse(text) as Json;
  if (typeof parsed.accountId === 'string') accountId = parsed.accountId;
  console.log(`${method} ${path.replace(/[0-9a-f]{40}/, '{id}')} -> ${response.status} ${parsed.status ?? ''}`);
  return { status: response.status, body: parsed };
}

function buildCreateBody(amount: number, expireAt: number): Json {
  const orderId = `FIX-${Date.now().toString(36)}`;
  return {
    amount,
    currency: 'EUR',
    orderId,
    description: `Invoice ${orderId}`,
    expireAt,
    autoRecover: false,
    customer: { email: 'buyer@example.com', name: 'Ada Lovelace' },
    billingDetails: { address: { country: 'ES' } },
    metadata: { bcCompanyId: PLACEHOLDER_COMPANY_ID, bcInvoiceNo: orderId },
  };
}

function getTimestampInDays(days: number): number {
  return Math.floor(Date.now() / 1000) + days * 86400;
}

async function createPayment(amount: number, expireAt = getTimestampInDays(8)): Promise<Captured> {
  const created = await callApi('POST', '/payments', buildCreateBody(amount, expireAt));
  if (created.status !== 200) throw new Error(`Create failed: ${JSON.stringify(created.body)}`);
  return created;
}

async function waitForStatus(id: string, isDone: (status: string) => boolean): Promise<Captured> {
  for (let i = 0; i < 30; i++) {
    const read = await callApi('GET', `/payments/${id}`);
    if (isDone(String(read.body.status))) return read;
    await new Promise((resolve) => setTimeout(resolve, 2000));
  }
  throw new Error(`Payment ${id} did not reach the expected status.`);
}

// The MONEI test account sends every card payment to a 3DS simulator with "Complete" and "Fail".
async function payOnHostedPage(redirectUrl: string, outcome: 'Complete' | 'Fail'): Promise<void> {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ locale: 'en-US' });
    await page.goto(redirectUrl);
    await page.getByRole('textbox', { name: 'Name on Card' }).fill('Ada Lovelace');
    const card = page.frameLocator('iframe[src*="inner-card-input"]');
    await card.getByTestId('card-number-input').pressSequentially(TEST_CARD, { delay: 20 });
    await card.getByTestId('expiry-date-input').pressSequentially('1234', { delay: 20 });
    await card.getByTestId('cvc-input').pressSequentially('123', { delay: 20 });
    await page.getByRole('button', { name: /^Pay / }).click();
    await page.getByRole('button', { name: outcome, exact: true }).click({ timeout: 60_000 });
    await page.waitForURL((url) => !url.pathname.endsWith('/challenge'), { timeout: 60_000 });
  } finally {
    await browser.close();
  }
}

function sanitize(value: unknown, key = ''): unknown {
  if (Array.isArray(value)) return value.map((item) => sanitize(item));
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, sanitize(v, k)]));
  }
  if (typeof value !== 'string') return value;
  if (key === 'accountId') return PLACEHOLDER_ACCOUNT_ID;
  if (key === 'ip') return PLACEHOLDER_IP;
  if (key === 'apiKey') return PLACEHOLDER_API_KEY;
  if (key === 'fingerprint') return PLACEHOLDER_FINGERPRINT;
  return accountId ? value.split(accountId).join(PLACEHOLDER_ACCOUNT_ID) : value;
}

function writeFixture(name: string, source: Json, captured: Captured): void {
  const file = { source: { ...source, date: CAPTURE_DATE, command: COMMAND }, status: captured.status, body: sanitize(captured.body) };
  writeFileSync(join(FIXTURES_DIR, `${name}.json`), `${JSON.stringify(file, null, 2)}\n`);
}

function writeCaptured(name: string, request: string, captured: Captured): Captured {
  writeFixture(name, { kind: 'captured', request }, captured);
  return captured;
}

function writeDerived(name: string, from: string, change: string, captured: Captured): void {
  writeFixture(name, { kind: 'derived', from: `${from}.json`, change }, captured);
}

mkdirSync(FIXTURES_DIR, { recursive: true });

// Payment 1: create, read while pending, cancel.
const pending = writeCaptured('create', 'POST /v1/payments', await createPayment(110));
const pendingId = String(pending.body.id);
const pendingRead = writeCaptured('get-pending', 'GET /v1/payments/{id}', await callApi('GET', `/payments/${pendingId}`));
writeCaptured('cancel-200', 'POST /v1/payments/{id}/cancel', await callApi('POST', `/payments/${pendingId}/cancel`, {}));

// Payment 2: paid, a refused cancel, then a partial and a full refund.
const paid = await createPayment(200);
const paidId = String(paid.body.id);
await payOnHostedPage(String((paid.body.nextAction as Json).redirectUrl), 'Complete');
const succeeded = writeCaptured(
  'get-succeeded',
  'GET /v1/payments/{id}',
  await waitForStatus(paidId, (status) => status !== 'PENDING' && status !== 'PENDING_PROCESSING'),
);
if (succeeded.body.status !== 'SUCCEEDED') throw new Error(`Expected SUCCEEDED, got ${succeeded.body.status}.`);
const refusedCancel = writeCaptured('cancel-400', 'POST /v1/payments/{id}/cancel', await callApi('POST', `/payments/${paidId}/cancel`, {}));
await callApi('POST', `/payments/${paidId}/refund`, { amount: 50, refundReason: 'requested_by_customer' });
writeCaptured('get-partially-refunded', 'GET /v1/payments/{id}', await waitForStatus(paidId, (status) => status === 'PARTIALLY_REFUNDED'));
await callApi('POST', `/payments/${paidId}/refund`, { amount: 150, refundReason: 'requested_by_customer' });
writeCaptured('get-refunded', 'GET /v1/payments/{id}', await waitForStatus(paidId, (status) => status === 'REFUNDED'));

// Payment 3: the buyer fails 3DS.
const declined = await createPayment(120);
await payOnHostedPage(String((declined.body.nextAction as Json).redirectUrl), 'Fail');
writeCaptured('get-failed', 'GET /v1/payments/{id}', await waitForStatus(String(declined.body.id), (status) => status === 'FAILED'));

// Payment 4: expires 20 s after create. GET marks a pending payment EXPIRED on read.
const expiring = await createPayment(130, Math.floor(Date.now() / 1000) + 20);
await new Promise((resolve) => setTimeout(resolve, 30_000));
writeCaptured('get-expired', 'GET /v1/payments/{id}', await waitForStatus(String(expiring.body.id), (status) => status === 'EXPIRED'));

// No payment: an ID that is not in this account.
writeCaptured('get-404', 'GET /v1/payments/{id} (an ID not in the account)', await callApi('GET', `/payments/${'0'.repeat(40)}`));

// Derived: MONEI cannot produce these on demand.
const copyWithStatus = (captured: Captured, status: string): Captured => ({ status: captured.status, body: { ...captured.body, status } });
writeDerived('get-pending-processing', 'get-pending', 'status set to PENDING_PROCESSING', copyWithStatus(pendingRead, 'PENDING_PROCESSING'));
writeDerived('get-paid-out', 'get-succeeded', 'status set to PAID_OUT', copyWithStatus(succeeded, 'PAID_OUT'));
writeDerived('get-unknown-status', 'get-succeeded', 'status set to a value MONEI does not have', copyWithStatus(succeeded, 'NEW_STATUS'));
writeDerived('cancel-409', 'cancel-400', 'status 409 and the conflict message of the MONEI cancel endpoint', {
  status: 409,
  body: { ...refusedCancel.body, status: 'ConflictError', statusCode: 409, message: 'The payment is no longer pending' },
});
writeDerived('create-500', 'cancel-400', 'status 500 and the default message of InternalServerError', {
  status: 500,
  body: { ...refusedCancel.body, status: 'InternalServerError', statusCode: 500, message: 'Internal Server Error' },
});

console.log(`Fixtures written to ${FIXTURES_DIR}.`);
