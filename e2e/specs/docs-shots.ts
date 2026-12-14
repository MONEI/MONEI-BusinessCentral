import { expect, test, type Page } from '@playwright/test';
import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { answerDialog, attachDiagnostics, getDialog, getRoot, openPage, readGridCell, runAction, signIn } from '../utils/bc';
import { checkNowUntilReceiptPosted, createPostedInvoice, openPostedInvoice, readPaymentsLink } from '../utils/invoice';
import { payLink } from '../utils/monei-checkout';

// Takes the screenshots of the docs.monei.com Business Central page. Not a test: it runs only with
// E2E_DOCS_SHOTS=1 (see playwright.config.ts) and writes PNGs to e2e/docs-shots. One failed shot does not stop
// the others; the run fails at the end with the list. It makes one MONEI test payment.

const SHOTS_DIR = join(__dirname, '..', 'docs-shots');
const VIEWPORT = { width: 1440, height: 900 };
const LINK_PATTERN = /^https:\/\/secure\.monei\.com\/payments\/[0-9a-f]{40}$/;
const MONEI_SETUP_PAGE = 70500000;
const MONEI_PAYMENTS_PAGE = 70500001;
const MONEI_SYNC_JOB_CODEUNIT = '70500007';
const PAYMENT_SERVICES_PAGE = 1060;
const CUSTOMER_LEDGER_ENTRIES_PAGE = 25;
const JOB_QUEUE_ENTRIES_PAGE = 672;

test.use({ viewport: VIEWPORT, deviceScaleFactor: 2 });

async function saveShot(page: Page, name: string): Promise<void> {
  // The web client fills some parts of a page after it shows the form.
  await page.waitForTimeout(3_000);
  await page.screenshot({ path: join(SHOTS_DIR, `${name}.png`) });
}

test('docs screenshots', async ({ page, browser }, testInfo) => {
  mkdirSync(SHOTS_DIR, { recursive: true });
  const failures: string[] = [];
  async function shoot(name: string, capture: () => Promise<void>): Promise<void> {
    try {
      await capture();
    } catch (error) {
      failures.push(`${name}: ${(error as Error).message.split('\n')[0]}`);
      await attachDiagnostics(page, testInfo, name);
    }
  }

  await signIn(page);

  await shoot('monei-setup', async () => {
    await openPage(page, MONEI_SETUP_PAGE, 'MONEI Setup');
    // The web client opens the Posting FastTab collapsed.
    const root = await getRoot(page);
    for (const fastTab of await root.getByRole('button', { expanded: false }).filter({ has: root.getByRole('heading') }).all()) {
      await fastTab.click();
    }
    await saveShot(page, 'monei-setup');
  });

  await shoot('payment-services', async () => {
    await openPage(page, PAYMENT_SERVICES_PAGE, 'Payment Services');
    await saveShot(page, 'payment-services');
  });

  const invoiceNo = await createPostedInvoice(page, 12100, 'buyer@e2e.test');

  await shoot('invoice-preview', async () => {
    await openPostedInvoice(page, invoiceNo);
    await runAction(page, 'Print...', 'Print/Send');
    const requestPage = await getDialog(page, 'Sales - Invoice');
    await requestPage.getByRole('button', { name: 'Preview', exact: true }).click();
    const link = (await getRoot(page)).getByRole('link', { name: LINK_PATTERN }).first();
    await expect(link).toBeVisible({ timeout: 120_000 });
    await link.scrollIntoViewIfNeeded();
    await saveShot(page, 'invoice-preview');
  });

  const link = await readPaymentsLink(page, invoiceNo);

  const buyerContext = await browser.newContext({ viewport: VIEWPORT, deviceScaleFactor: 2, locale: 'en-US' });
  const buyerPage = await buyerContext.newPage();
  await shoot('hosted-payment-page', async () => {
    await buyerPage.goto(link);
    await expect(buyerPage.frameLocator('iframe[src*="inner-card-input"]').getByTestId('card-number-input')).toBeEditable({
      timeout: 60_000,
    });
    await saveShot(buyerPage, 'hosted-payment-page');
  });
  await payLink(buyerPage, link, 'card');
  await buyerContext.close();

  await checkNowUntilReceiptPosted(page, invoiceNo);
  const customerNo = await readGridCell(page, 'Customer No.');

  await shoot('payments-posted', async () => {
    await openPage(page, MONEI_PAYMENTS_PAGE, 'MONEI Payments');
    await saveShot(page, 'payments-posted');
  });

  await shoot('customer-ledger-entries', async () => {
    await openPage(page, CUSTOMER_LEDGER_ENTRIES_PAGE, 'Customer Ledger Entries', { 'Customer No.': customerNo });
    await saveShot(page, 'customer-ledger-entries');
  });

  // Last: from here the job queue can sync the rows at the same time as the steps above.
  await shoot('job-queue-entry', async () => {
    await openPage(page, MONEI_SETUP_PAGE, 'MONEI Setup');
    await runAction(page, 'Schedule Sync');
    await answerDialog(page, 'OK');
    await openPage(page, JOB_QUEUE_ENTRIES_PAGE, 'Job Queue Entries', { 'Object ID to Run': MONEI_SYNC_JOB_CODEUNIT });
    await saveShot(page, 'job-queue-entry');
  });

  expect(failures, 'shots that failed').toEqual([]);
});
