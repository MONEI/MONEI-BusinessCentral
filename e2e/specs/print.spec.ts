import { expect, test } from '@playwright/test';
import { attachDiagnostics, signIn } from '../utils/bc';
import { createPostedInvoice, printInvoice, readInvoiceStateInNewSession } from '../utils/invoice';

test.afterEach(async ({ page }, testInfo) => {
  if (testInfo.status !== testInfo.expectedStatus) {
    await attachDiagnostics(page, testInfo);
  }
});

test('printing a posted invoice commits its payment row', async ({ page, browser }) => {
  // Bug: the print render inserts the row in a transaction that rolls back, so the printed link has no row
  // and its payment never posts. Only a committed read in a new session proves the commit.
  await signIn(page);
  const invoiceNo = await createPostedInvoice(page, 300, 'buyer@e2e.test');
  await printInvoice(page, invoiceNo);

  // A row still locked by the printing session makes the committed read wait, then fail; toPass retries it.
  await expect(async () => {
    const { rows } = await readInvoiceStateInNewSession(browser, invoiceNo);
    expect(rows, 'committed MONEI Payment rows of the printed invoice').toEqual([
      expect.objectContaining({ link: expect.stringMatching(/^https:\/\/secure\.monei\.com\/payments\/[0-9a-f]{40}$/) }),
    ]);
  }).toPass({ timeout: 180_000, intervals: [5_000] });
});
