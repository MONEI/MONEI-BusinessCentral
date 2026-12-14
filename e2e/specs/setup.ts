import { expect, test as setup } from '@playwright/test';
import { answerDialog, attachDiagnostics, editPage, openPage, readField, setField, setSecretField, signIn, toggleField } from '../utils/bc';
import { getApiKey } from '../utils/monei-checkout';

const MONEI_SETUP_PAGE = 70500000;
// Created by MONEI E2E Helper.Configure in the e2e workflow: a bank account, a number series and a payment method.
const E2E_CODE = 'MONEIE2E';

setup.afterEach(async ({ page }, testInfo) => {
  if (testInfo.status !== testInfo.expectedStatus) {
    await attachDiagnostics(page, testInfo);
  }
});

setup('sets up MONEI with the test key', async ({ page }) => {
  // Bug: the payment specs run against a MONEI that is not enabled, and fail for a reason unrelated to the link.
  // getApiKey fails first, with the variable name, when MONEI_TEST_API_KEY is missing.
  getApiKey();
  await signIn(page);
  await openPage(page, MONEI_SETUP_PAGE, 'MONEI Setup');
  await editPage(page);

  await setSecretField(page, 'API Key', getApiKey);
  await setField(page, 'Clearing Account No.', E2E_CODE);
  await setField(page, 'Payment Nos.', E2E_CODE);
  await toggleField(page, 'Enabled');
  await expect.poll(() => readField(page, 'Enabled')).toBe('true');
  // Bug: the confirm stays open and blocks the page, so "Always include" never reaches open sales invoices.
  // The field asks whether to update the sales invoices that are not posted yet.
  await toggleField(page, 'Always Include on Documents');
  await answerDialog(page, 'Yes');

  expect(await readField(page, 'Key Set')).toBe('true');
  expect(await readField(page, 'Key Live Mode')).toBe('false');
  expect(await readField(page, 'Always Include on Documents')).toBe('true');
});
