import { expect, type Browser, type Page } from '@playwright/test';
import { signIn } from '../utils/bc';
import {
  checkNowUntilReceiptPosted,
  createPostedInvoice,
  getAppVersion,
  previewInvoice,
  readInvoiceState,
  readPaymentsLink,
} from '../utils/invoice';
import { getPaymentId, payLink, type PaymentMethod } from '../utils/monei-checkout';

// The flow the card and Bizum specs share: post, preview, pay the link, Check Now, then assert both sides.
export async function payInvoiceAndCheck(page: Page, browser: Browser, amountCents: number, method: PaymentMethod): Promise<void> {
  await signIn(page);
  const invoiceNo = await createPostedInvoice(page, amountCents, 'buyer@e2e.test');
  const previewLink = await previewInvoice(page, invoiceNo);
  const link = await readPaymentsLink(page, invoiceNo);
  // Bug: the document shows a link other than the one the sync checks, so a paid invoice stays open.
  expect(link).toBe(previewLink);

  const buyerContext = await browser.newContext();
  const payment = await payLink(await buyerContext.newPage(), link, method);
  await buyerContext.close();
  await checkNowUntilReceiptPosted(page, invoiceNo);

  const state = await readInvoiceState(page, invoiceNo);
  expect(state.rows).toHaveLength(1);
  const [row] = state.rows;
  expect(row).toMatchObject({ paymentId: getPaymentId(link), receiptPosted: true, needsReview: false });
  // Bug: the receipt posts but is not applied, so the invoice stays open next to an unapplied payment.
  expect(row.receipt.entryNo, 'the receipt has a customer ledger entry').toBeGreaterThan(0);
  expect(state.invoice).toMatchObject({ open: false, remainingAmount: 0, closedByEntryNo: row.receipt.entryNo });

  // Bug: the request body or the User-Agent is wrong; the AL mock cannot see either.
  expect(payment).toMatchObject({
    amount: amountCents,
    currency: 'EUR',
    livemode: false,
    billingDetails: { address: { country: 'ES' } },
    metadata: { bcInvoiceNo: invoiceNo },
    traceDetails: { source: 'MONEI/BusinessCentral', sourceVersion: getAppVersion() },
  });
}
