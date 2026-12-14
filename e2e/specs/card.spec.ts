import { test } from '@playwright/test';
import { attachDiagnostics } from '../utils/bc';
import { payInvoiceAndCheck } from './pay-invoice';

test.afterEach(async ({ page }, testInfo) => {
  if (testInfo.status !== testInfo.expectedStatus) {
    await attachDiagnostics(page, testInfo);
  }
});

test('a card payment of a previewed invoice closes the invoice', async ({ page, browser }) => {
  // Bug: a buyer pays the printed link by card and the invoice stays open in BC.
  await payInvoiceAndCheck(page, browser, 1210, 'card');
});
