import { expect, type FrameLocator, type Locator, type Page, type TestInfo } from '@playwright/test';

// Drives the BC web client of the e2e container (UserPassword authentication).
// BC_URL is the web client base, for example http://bce2e/BC/.

type Root = Page | FrameLocator;

const CLIENT_FRAME = 'iframe[title="Main Content"], iframe.designer-client-frame';
const LOAD_TIMEOUT = 180_000;

function requireEnv(name: string): string {
  const value = process.env[name];
  if (!value) {
    throw new Error(`Environment variable ${name} is not set.`);
  }
  return value;
}

function buildClientUrl(params: Record<string, string> = {}): string {
  const url = new URL(requireEnv('BC_URL'));
  url.searchParams.set('tenant', process.env.BC_TENANT ?? 'default');
  if (process.env.BC_COMPANY) {
    url.searchParams.set('company', process.env.BC_COMPANY);
  }
  for (const [key, value] of Object.entries(params)) {
    url.searchParams.set(key, value);
  }
  // URLSearchParams writes a space as '+', which BC reads literally ("CRONUS+ES" does not exist).
  return url.toString().replace(/\+/g, '%20');
}

// The frame that holds the page content, or the page when the client runs without one.
export async function getRoot(page: Page): Promise<Root> {
  if ((await page.locator(CLIENT_FRAME).count()) > 0) {
    return page.frameLocator(CLIENT_FRAME).first();
  }
  return page;
}

async function expandFastTabs(root: Root): Promise<void> {
  const collapsed = root.getByRole('button', { expanded: false }).filter({ has: root.getByRole('heading') });
  for (const header of await collapsed.all()) {
    await header.click();
  }
}

async function findControl(page: Page, label: string, roles: Array<'checkbox' | 'switch' | 'textbox' | 'combobox'>): Promise<Locator> {
  let found: Locator | undefined;
  await expect
    .poll(
      async () => {
        const root = await getRoot(page);
        const candidates = roles.map((role) => root.getByRole(role, { name: label, exact: true }));
        // A masked field is an input of type password, which has no ARIA role.
        candidates.push(root.locator('input[type="password"]').and(root.getByLabel(label, { exact: true })));
        for (const candidate of candidates) {
          if ((await candidate.count()) > 0) {
            found = candidate.first();
            return true;
          }
        }
        // The web client collapses some FastTabs, and a field in a collapsed one has no control.
        await expandFastTabs(root);
        return false;
      },
      { message: `field "${label}" not found`, timeout: 60_000 },
    )
    .toBe(true);
  return found!;
}

export async function signIn(page: Page): Promise<void> {
  await page.goto(buildClientUrl(), { timeout: LOAD_TIMEOUT });
  await submitSignIn(page);
}

async function submitSignIn(page: Page): Promise<void> {
  const userName = page.locator('input[name="UserName"]');
  await userName.waitFor({ timeout: LOAD_TIMEOUT });
  await userName.fill(requireEnv('BC_USER'));
  await page.locator('input[name="Password"]').fill(requireEnv('BC_PASSWORD'));
  await page.locator('#submitButton, button[type="submit"], input[type="submit"]').first().click();
  await page.waitForURL((url) => !url.pathname.toLowerCase().includes('signin'), { timeout: LOAD_TIMEOUT });
}

// filter: field caption and value, for example { 'No.': '103001' }, as the web client URL takes it.
// caption: the page caption, which the web client gives the page's form.
export async function openPage(page: Page, pageId: number, caption: string, filter?: Record<string, string>): Promise<void> {
  const params: Record<string, string> = { page: String(pageId) };
  if (filter) {
    params.filter = Object.entries(filter)
      .map(([field, value]) => `'${field}' IS '${value}'`)
      .join(' AND ');
  }
  await page.goto(buildClientUrl(params), { timeout: LOAD_TIMEOUT });
  // The container's web client can end the session during a long spec; the page URL survives the sign-in.
  if (page.url().toLowerCase().includes('/signin')) {
    await submitSignIn(page);
  }
  await expect
    .poll(async () => (await getRoot(page)).getByRole('form', { name: caption, exact: true }).isVisible(), {
      message: `page ${pageId} "${caption}" did not open`,
      timeout: LOAD_TIMEOUT,
    })
    .toBe(true);
}

// Card pages open in view mode; this switches to edit mode.
export async function editPage(page: Page): Promise<void> {
  const root = await getRoot(page);
  const edit = root.getByRole('button', { name: 'Make changes on the page', exact: true });
  await edit.click();
}

export async function readField(page: Page, label: string): Promise<string> {
  const control = await findControl(page, label, ['checkbox', 'switch', 'textbox', 'combobox']);
  const role = await control.getAttribute('role');
  const type = await control.getAttribute('type');
  if (role === 'checkbox' || role === 'switch' || type === 'checkbox') {
    return String(await control.isChecked());
  }
  const tagName = await control.evaluate((element) => element.tagName);
  if (tagName === 'INPUT' || tagName === 'TEXTAREA') {
    return control.inputValue();
  }
  return ((await control.textContent()) ?? '').trim();
}

export async function setField(page: Page, label: string, value: string): Promise<void> {
  const control = await findControl(page, label, ['textbox', 'combobox']);
  await control.fill(value);
  await control.press('Tab');
}

const exposedSecretPages = new WeakSet<Page>();

// Types a secret into a field without passing it through a Playwright call: the HTML report records the
// arguments of fill, press and evaluate. The page reads the value from a function exposed by the test process.
export async function setSecretField(page: Page, label: string, readSecret: () => string): Promise<void> {
  if (!exposedSecretPages.has(page)) {
    await page.exposeFunction('readSecretForInput', readSecret);
    exposedSecretPages.add(page);
  }
  const control = await findControl(page, label, ['textbox']);
  await control.click();
  await control.evaluate(async (element) => {
    const read = (window as unknown as { readSecretForInput: () => Promise<string> }).readSecretForInput;
    (element as HTMLInputElement).focus();
    document.execCommand('insertText', false, await read());
  });
  await control.press('Tab');
}

export async function toggleField(page: Page, label: string): Promise<void> {
  const control = await findControl(page, label, ['checkbox', 'switch']);
  await control.click();
}

// tab: the action bar tab that holds the action, for example 'Print/Send'.
export async function runAction(page: Page, caption: string | RegExp, tab?: string): Promise<void> {
  const root = await getRoot(page);
  if (tab) {
    await root.getByRole('menuitem', { name: tab, exact: true }).click();
  }
  const exact = typeof caption === 'string';
  const action = root
    .getByRole('menuitem', { name: caption, exact })
    .or(root.getByRole('button', { name: caption, exact }))
    .filter({ visible: true })
    .first();
  await action.click();
}

// The dialog that an action opened, for example a request page or the email editor.
export async function getDialog(page: Page, name: string | RegExp): Promise<Locator> {
  const dialog = (await getRoot(page)).getByRole('dialog', { name, exact: typeof name === 'string' });
  await expect(dialog, `dialog "${name}" did not open`).toBeVisible();
  return dialog;
}

// Reads a column of the only row of a list page. A cell's name is the column caption, then its value.
export async function readGridCell(page: Page, column: string): Promise<string> {
  const escaped = column.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const cell = (await getRoot(page)).getByRole('gridcell', { name: new RegExp(`^${escaped}( |$)`) });
  await expect(cell, `column "${column}" not found in one row`).toHaveCount(1);
  const checkbox = cell.getByRole('checkbox');
  if ((await checkbox.count()) > 0) {
    return String(await checkbox.isChecked());
  }
  const textbox = cell.getByRole('textbox');
  if ((await textbox.count()) > 0) {
    return textbox.inputValue();
  }
  return ((await cell.textContent()) ?? '').trim();
}

// Answers a confirm or message dialog with one of its buttons, for example 'Yes' or 'OK'.
export async function answerDialog(page: Page, button: string): Promise<void> {
  const root = await getRoot(page);
  const dialog = root.getByRole('dialog').filter({ has: root.getByRole('button', { name: button, exact: true }) }).last();
  await dialog.getByRole('button', { name: button, exact: true }).click();
  await expect(dialog).toBeHidden();
}

// Call from afterEach on failure: the page HTML and the ARIA tree of every frame show which locator to use.
export async function attachDiagnostics(page: Page, testInfo: TestInfo, label = 'frame'): Promise<void> {
  for (const [index, frame] of page.frames().entries()) {
    const html = await frame.content().catch((error: Error) => `content failed: ${error.message}`);
    await testInfo.attach(`${label}-${index}.html`, { body: html, contentType: 'text/html' });
    const aria = await frame
      .locator('body')
      .ariaSnapshot({ timeout: 10_000 })
      .catch((error: Error) => `ariaSnapshot failed: ${error.message}`);
    await testInfo.attach(`${label}-${index}-aria.txt`, { body: `${frame.url()}\n${aria}`, contentType: 'text/plain' });
  }
}
