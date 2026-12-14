import { test } from '@playwright/test';
import { attachDiagnostics } from '../utils/bc';
import { payInvoiceAndCheck } from './pay-invoice';

test.afterEach(async ({ page }, testInfo) => {
  if (testInfo.status !== testInfo.expectedStatus) {
    await attachDiagnostics(page, testInfo);
  }
});

test('a Bizum payment of a previewed invoice closes the invoice', async ({ page, browser }) => {
  // Bug: the link offers no Bizum (no billing country ES), or a Bizum payment leaves the invoice open in BC.
  // EUR 4.00: the MONEI test phone approves Bizum only below EUR 5.
  await payInvoiceAndCheck(page, browser, 400, 'bizum');
});
