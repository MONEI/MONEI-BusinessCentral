import { expect, test } from '@playwright/test';
import { attachDiagnostics, signIn } from '../utils/bc';
import { createPostedInvoice, emailInvoice, readInvoiceState } from '../utils/invoice';
import { getPayment } from '../utils/monei-checkout';
import { findMessage, readAttachments, readBody, readPdfText } from '../utils/smtp4dev';

const LINK = /https:\/\/secure\.monei\.com\/payments\/([0-9a-f]{40})/g;

function readPaymentIds(text: string): string[] {
  return [...new Set([...text.matchAll(LINK)].map((match) => match[1]))];
}

test.afterEach(async ({ page }, testInfo) => {
  if (testInfo.status !== testInfo.expectedStatus) {
    await attachDiagnostics(page, testInfo);
  }
});

test('an emailed invoice carries one link in the body and in the PDF', async ({ page }, testInfo) => {
  // Bug: the body and the PDF render separately and each gets its own payment, so the buyer can pay
  // a link that BC has no row for, or pay twice.
  await signIn(page);
  const invoiceNo = await createPostedInvoice(page, 500, 'buyer@e2e.test');
  await emailInvoice(page, invoiceNo);

  const message = await findMessage(`Sales Invoice ${invoiceNo}`);
  const pdfs = (await readAttachments(message.id)).filter(({ name }) => name.toLowerCase().endsWith('.pdf'));
  expect(pdfs).toHaveLength(1);
  // Not secret: lets a link mismatch be checked without another run.
  await testInfo.attach(pdfs[0].name, { body: pdfs[0].bytes, contentType: 'application/pdf' });

  const state = await readInvoiceState(page, invoiceNo);
  expect(state.rows).toHaveLength(1);
  const { paymentId } = state.rows[0];
  expect(readPaymentIds(await readBody(message.id)), 'payment IDs in the email body').toEqual([paymentId]);
  expect(readPaymentIds(readPdfText(pdfs[0].bytes)), 'payment IDs in the PDF').toEqual([paymentId]);

  // The REST API has no list by orderId, so the MONEI side is checked by payment ID only.
  expect(await getPayment(paymentId)).toMatchObject({ status: 'PENDING', amount: 500, metadata: { bcInvoiceNo: invoiceNo } });
});
