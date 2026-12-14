import { expect, type Browser, type Locator, type Page } from '@playwright/test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { getDialog, getRoot, openPage, readField, readGridCell, runAction, setField, signIn } from './bc';

// MONEI Payments flows in the BC web client: test invoices from the e2e helper, renders, the payments page.

const POSTED_SALES_INVOICE_PAGE = 132;
const MONEI_PAYMENTS_PAGE = 70500001;
const E2E_HELPER_PAGE = 70500960;
const HELPER_TIMEOUT = 120_000;
const REQUEST_PAGE = 'Sales - Invoice';
const LINK_PATTERN = /^https:\/\/secure\.monei\.com\/payments\/[0-9a-f]{40}$/;

export interface LedgerEntry {
  entryNo?: number;
  open?: boolean;
  remainingAmount?: number;
  closedByEntryNo?: number;
}

export interface PaymentRow {
  paymentId: string;
  status: string;
  link: string;
  receiptPosted: boolean;
  postedDocumentNo: string;
  needsReview: boolean;
  reviewReason: string;
  lastError: string;
  receipt: LedgerEntry;
}

export interface InvoiceState {
  rows: PaymentRow[];
  invoice: LedgerEntry;
}

// The version the app sends in its User-Agent: the first three parts of app/app.json "version".
export function getAppVersion(): string {
  const appJson = JSON.parse(readFileSync(join(__dirname, '..', '..', 'app', 'app.json'), 'utf8')) as { version: string };
  return appJson.version.split('.').slice(0, 3).join('.');
}

async function runHelperAction(page: Page, action: string, fields: Record<string, string>): Promise<string> {
  await openPage(page, E2E_HELPER_PAGE, 'MONEI E2E Helper');
  for (const [label, value] of Object.entries(fields)) {
    await setField(page, label, value);
  }
  await runAction(page, action);
  const deadline = Date.now() + HELPER_TIMEOUT;
  for (;;) {
    // An error or confirm from the action never fills Last Result: report it at once.
    const dialog = (await getRoot(page)).getByRole('dialog');
    if ((await dialog.count()) > 0) {
      throw new Error(`"${action}" opened a dialog: ${(await dialog.first().innerText()).slice(0, 1_000)}`);
    }
    const result = await readField(page, 'Last Result');
    if (result !== '') {
      return result;
    }
    if (Date.now() > deadline) {
      throw new Error(`"${action}" left no result in ${HELPER_TIMEOUT / 1_000} s`);
    }
    await page.waitForTimeout(1_000);
  }
}

// Posts an EUR invoice, VAT included, to a new ES customer, with MONEI as its payment service.
export async function createPostedInvoice(page: Page, amountCents: number, customerEmail: string): Promise<string> {
  const result = await runHelperAction(page, 'Create Posted Invoice', {
    'Amount in Cents': String(amountCents),
    'Customer Email': customerEmail,
  });
  expect(result, 'the helper posted the invoice').toMatch(/^Posted: /);
  return result.replace('Posted: ', '');
}

export async function readInvoiceState(page: Page, invoiceNo: string): Promise<InvoiceState> {
  const result = await runHelperAction(page, 'Read Invoice State', { 'Invoice No.': invoiceNo });
  return JSON.parse(result) as InvoiceState;
}

export async function openPostedInvoice(page: Page, invoiceNo: string): Promise<void> {
  await openPage(page, POSTED_SALES_INVOICE_PAGE, 'Posted Sales Invoice', { 'No.': invoiceNo });
}

export async function openPayments(page: Page, invoiceNo: string): Promise<void> {
  await openPage(page, MONEI_PAYMENTS_PAGE, 'MONEI Payments', { 'Invoice No.': invoiceNo });
}

// A new browser context signs in as a new BC session, so it sees only committed rows.
export async function readInvoiceStateInNewSession(browser: Browser, invoiceNo: string): Promise<InvoiceState> {
  const context = await browser.newContext();
  try {
    const page = await context.newPage();
    await signIn(page);
    return await readInvoiceState(page, invoiceNo);
  } finally {
    await context.close();
  }
}

async function openRequestPage(page: Page, invoiceNo: string): Promise<Locator> {
  await openPostedInvoice(page, invoiceNo);
  await runAction(page, 'Print...', 'Print/Send');
  return getDialog(page, REQUEST_PAGE);
}

// Previews the posted invoice from its request page and returns the MONEI link that the preview shows.
export async function previewInvoice(page: Page, invoiceNo: string): Promise<string> {
  const requestPage = await openRequestPage(page, invoiceNo);
  await requestPage.getByRole('button', { name: 'Preview', exact: true }).click();
  const root = await getRoot(page);
  const link = root.getByRole('link', { name: LINK_PATTERN }).first();
  await expect(link, 'the preview shows a MONEI link').toBeVisible({ timeout: 120_000 });
  const href = (await link.getAttribute('href')) ?? '';
  const viewer = root.getByRole('main').filter({ has: link });
  await viewer.getByRole('button', { name: 'Close', exact: true }).click();
  await expect(link).toBeHidden();
  if (await requestPage.isVisible()) {
    await requestPage.getByRole('button', { name: 'Cancel', exact: true }).click();
  }
  await expect(requestPage).toBeHidden();
  return href;
}

// Prints the posted invoice to the browser printer from its request page.
export async function printInvoice(page: Page, invoiceNo: string): Promise<void> {
  const requestPage = await openRequestPage(page, invoiceNo);
  await requestPage.getByRole('button', { name: 'Print', exact: true }).click();
  await expect(requestPage).toBeHidden();
}

// Sends the posted invoice by email from the email editor, with the customer's address as the web client fills it.
export async function emailInvoice(page: Page, invoiceNo: string): Promise<void> {
  await openPostedInvoice(page, invoiceNo);
  await runAction(page, 'Email', 'Print/Send');
  const editor = await getDialog(page, new RegExp(`Sales Invoice ${invoiceNo}$`));
  await editor.getByRole('menuitem', { name: 'Send email', exact: true }).click();
  await expect(editor).toBeHidden({ timeout: 120_000 });
}

// The link of the invoice's only row on the MONEI Payments page.
export async function readPaymentsLink(page: Page, invoiceNo: string): Promise<string> {
  await openPayments(page, invoiceNo);
  return readGridCell(page, 'Link');
}

// Runs Check Now on the MONEI Payments page until the invoice's row shows Receipt Posted.
export async function checkNowUntilReceiptPosted(page: Page, invoiceNo: string): Promise<void> {
  await openPayments(page, invoiceNo);
  await expect
    .poll(
      async () => {
        await runAction(page, 'Check Now');
        return readGridCell(page, 'Receipt Posted');
      },
      { message: 'Check Now did not post the receipt', timeout: 60_000, intervals: [5_000] },
    )
    .toBe('true');
}
