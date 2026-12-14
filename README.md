# MONEI Payments for Business Central

An AL extension for Microsoft Dynamics 365 Business Central (BC) online. It adds a MONEI payment link to posted sales invoices, in the PDF and in the invoice email. The customer pays on the MONEI hosted payment page by card, Bizum or any other payment method that is active in the MONEI account. BC checks MONEI for the result. When the link is paid, BC posts the customer payment and applies it to the invoice.

MONEI is a **payment service** in BC's own Payment Services framework, the same way as Microsoft's PayPal app.

> **Coming soon to Microsoft AppSource.** For early access, contact [support@monei.com](mailto:support@monei.com).
>
> User guide: [docs.monei.com/accounting/business-central](https://docs.monei.com/accounting/business-central).

## How it works

```
Posted sales invoice ── print / preview / email / post and send ──▶ Standard Sales - Invoice report
   └─ payment-service hook ─▶ MONEI Payments.GetLink ─▶ reuse the open link, or create one (POST /v1/payments)
   ◀── "Pay with MONEI" link on the PDF and in the email body
Customer pays on the MONEI hosted payment page
Job queue (every 5 min) or "Check Now" ─▶ MONEI Payments.Sync ─▶ GET /v1/payments/{id}
   paid ─▶ post the customer payment against the clearing account, applied to the invoice
```

### The link

- BC creates the link the first time it renders the invoice: print, preview, email or post and send. A draft invoice never calls MONEI.
- The link asks for the remaining amount of the invoice's customer ledger entry.
- BC keeps one row per link on the **MONEI Payments** page. The posted invoice has a **MONEI payments** action that opens its rows.
- The next render uses the same link when all of these are true. BC reads the stored row for this and does not call MONEI:
  - the link was pending at the last check;
  - the remaining amount did not change;
  - the link expires in 1 day or more.
- A link in Pending Processing (the customer is paying now) is always used again.
- Otherwise BC cancels the old link at MONEI and creates a new one. A PDF that you sent before then holds a link that no longer works. If MONEI refuses the cancel and the link is still pending, BC prints the old link only when its amount is still the remaining amount. Otherwise the invoice gets no link and a notification.
- The link expires on the invoice due date plus **Link Grace Days** (default 30). The expiry is never less than 7 days or more than 90 days from the time BC creates the link.
- The order ID at MONEI is `<invoice no.>-<timestamp>`. Characters that MONEI does not accept become `-`. The metadata holds the BC company ID and the invoice number.
- The request also sends the customer name, the first valid email address of the bill-to customer, and the billing country (the bill-to country, else the country in Company Information).

The invoice gets no link, and the document still prints, in these cases:

| Case | What the user sees |
| --- | --- |
| MONEI is not enabled, or no API key is set | Nothing |
| MONEI is not a payment service on the invoice | Nothing |
| Nothing remains to pay, or the invoice is in Cartera (bills, or sent to Cartera) | Nothing |
| The open link of the invoice has **Needs Review**, or is paid but not posted yet | Nothing |
| The invoice is not in EUR | A notification |
| The remaining amount is above EUR 100,000.00 | A notification |
| MONEI cannot be reached or answers with an error | A notification with the reason |
| MONEI refused to cancel an old link for another amount | A notification with the reason |

### Polling and posting

BC online accepts only Microsoft Entra ID (OAuth) calls on its web services. MONEI cannot call it, so BC polls MONEI. There is no webhook.

- The job queue entry runs every 5 minutes. It checks the open rows that are due.
- A row is open while its receipt is not posted and its status is not Failed, Canceled, Expired or Not Found.
- A row is due at **Next Check At**: every 5 minutes while the link is less than 7 days old, then every hour.
- **Check Now** on the MONEI Payments page checks all open rows at once. It ignores Next Check At.
- The job and Check Now skip rows with **Needs Review**.
- The job and Check Now check only the rows of the current key's mode (live or test). A temporary change to a test key does not touch the live rows.
- The job and Check Now run while an API key is set, also when **Enabled** is off. Links that you already sent stay payable. **Clear API Key** stops all polling.

Each sync has two steps, and BC commits after each step:

1. **Status.** BC reads the payment at MONEI and stores the status. If the link is still pending but the invoice no longer matches it (the invoice is closed, the remaining amount changed, or the invoice went to Cartera), BC cancels the link at MONEI. An error in this step goes to **Last Error**, and the next run tries again.
2. **Receipt.** For a paid link (Succeeded or Paid Out), BC reads the payment again. An error in this read also goes to **Last Error**, and the next run tries again. Then BC locks the row, reads it again, and compares the status, order ID, currency and amount with the row. Then it posts a customer payment:
   - Document No. from **Payment Nos.**, posting date = the date of the sync;
   - balancing account = the clearing account;
   - External Document No. = the first 35 characters of the MONEI payment ID, in upper case (a Code field);
   - Description = `MONEI <payment ID>`, with the full ID. The full ID is also in the **Payment Id** column of MONEI Payments;
   - applied to the invoice while the invoice entry is open.

   BC posts the receipt one time only. Under the row lock it checks **Receipt Posted**, **Needs Review** and the status again before it posts.

   **Test mode.** BC posts a test-mode payment (a row with **Live Mode** off) only outside an online production environment: in an online sandbox, and in a container. In an online production environment, the row gets Needs Review and nothing is posted, so a test key never closes a real invoice.

A row whose sync fails with an error that BC did not expect (for example a row lock that times out) is skipped until the next run. It never stops the other rows.

**Needs Review** stops the row until a user acts. The **Review Reason** column tells why:

| Reason | What to do |
| --- | --- |
| The payment failed (declined) | Send the invoice again. The next render creates a new link. |
| Status Authorized, Refunded, Partially Refunded or unknown | Check the payment in the MONEI Dashboard. |
| A test-mode payment in an online production environment | Nothing was posted. Test in a sandbox environment. |
| MONEI does not know the payment (Not Found) | The API key is from another MONEI account. See the limits. |
| The status, order ID, currency or amount at MONEI changed before posting | Nothing was posted. Check the payment in the MONEI Dashboard. |
| The receipt could not be posted | Fix the cause in **Last Error** (for example a closed posting period or a blocked customer), then choose **Clear Review**. |
| The payment is posted but not fully applied | Apply the rest yourself. This covers a paid link on an invoice that was closed or sent to Cartera meanwhile, an overpayment, and a payment discount. |

**Clear Review** removes the flag from the selected rows and makes open rows due at once.

## Setup

1. Install the app. Open **MONEI Setup** from search or from Manual Setup (**MONEI Payments**). The Payment Services page also lists MONEI.
2. Paste the API key from the MONEI Dashboard (Settings → API Access). The key must start with `pk_live_`, `pk_test_`, `mk_live_` or `mk_test_`. BC stores it in isolated storage and never shows it again. **Key Set** and **Key Live Mode** show the result.
3. Set **Clearing Account Type** (Bank Account or G/L Account) and **Clearing Account No.** The clearing account receives the balancing entry of each MONEI payment.
4. Set **Payment Nos.** to a number series for the posted payments.
5. Optional: change **Link Grace Days**.
6. Turn on **Enabled**. BC refuses it when the key, the clearing account or the number series is missing.
7. Turn on **Always Include on Documents** to add MONEI to every new sales document. BC asks if it must also update the sales invoices that are not posted yet. BC adds only an enabled service to documents, so when Always Include is already on, turning on Enabled asks the same question.
8. Choose **Schedule Sync**. It creates the recurring job queue entry (every 5 minutes, all day). If the entry exists and stopped on an error or is on hold, it starts again. Without this step, BC posts receipts only when a user chooses **Check Now**.

Also check these:

- The customer's payment method must have no balancing account. BC adds no payment service to an invoice that is paid at posting.
- In a sandbox, the first call to MONEI asks for HttpClient consent. Allow it. To change it later: Extension Management → MONEI Payments → Configure → Allow HttpClient Requests.
- An environment copy (for example production to sandbox) deletes the API key and turns off **Enabled**, so a copy never calls MONEI with the live key.
- **Do not delete MONEI on the Payment Services page.** The delete removes the MONEI Setup record, and with it the API key. Polling stops, so links that you already sent are no longer checked and their receipts are not posted.

Permission sets: **MONEI Payments - User** (`MONEI User`) for the people who print, send and check invoices. **MONEI Payments - Admin** (`MONEI Admin`) adds edit rights on the setup. No user needs SUPER.

The MONEI permission sets give no posting rights. The receipt posts a general journal line as the user who runs **Check Now**, or as the user who owns the job queue entry. That user also needs journal posting rights, for example **D365 Journals, Post**. Without them, the receipt fails and the row gets "The receipt could not be posted".

## Limits

- **EUR only.** An invoice in another currency gets no link and a notification.
- **Maximum EUR 100,000.00** per link (the MONEI maximum).
- **No Cartera.** Bills, and invoices sent to Cartera, get no link. A link on an invoice that goes to Cartera later is canceled at the next sync.
- **A declined attempt ends the link.** The app sends `autoRecover: false`, so the hosted page of a failed payment does not offer a new attempt. The row gets Needs Review: send the invoice again, and the customer gets a new link.
- **Refunds after a posted receipt are not tracked.** A posted receipt is final. A refund before the receipt flags the row.
- **No payment discount.** A discount that BC grants leaves the payment not fully applied, and the row is flagged.
- **No fee posting and no payout reconciliation.** The receipt posts the gross amount to the clearing account.
- **Changing the API key to another MONEI account.** The old pending links stay payable at the old account. BC closes their rows as Not Found with Needs Review. Post those payments by hand.
- **Links only on layouts that call the payment-service hook.** The standard `Standard Sales - Invoice` report and its default Word email body do. A custom layout must show the payment service fields.
- **Invoices posted before install** get MONEI only when MONEI is set as a payment service on them.
- **Polling load:** about 24 MONEI requests per open link per day after day 7, and about 288 per day before.
- **Not covered by tests:**
  - the split of the customer email on `;` and `,`, the fallback of the billing country to Company Information, and the payment description in the invoice language. The AL HTTP mock cannot see the request body, and the e2e uses only a customer with a country and no language code;
  - the re-checks under the row lock in phase 1 (`MONEI Sync Status`) and in `FlagPostingError`, and the job's guard against a row lock that times out. A test runs in one session, so nothing can change the row between the request and the lock. They are checked by reading the code;
  - the test-mode rule in an online production environment. The test container is not SaaS, so it always takes the sandbox branch.
- **General Ledger Setup "Journal Templ. Name Mandatory"** is not handled. When it is on, posting fails and the row shows the error in Last Error.

## Repository layout

| Path | Content |
| --- | --- |
| `app/` | The extension `MONEI Payments`, with the `es-ES` translation in `app/Translations/` |
| `test/` | The test app `MONEI Payments Tests`, with the HTTP mock and the MONEI response fixtures |
| `e2e/` | Playwright specs that drive the BC web client in a container and pay on the MONEI test API. See [e2e/README.md](e2e/README.md) |
| `scripts/sync-xlf.py` | Spanish XLIFF sync and check |
| `docs/manual-check.md` | The manual run in the online sandbox before each submission |
| `.github/`, `.AL-Go/` | AL-Go for GitHub (template AL-Go-AppSource v10.1), plus `e2e.yml` and `commitlint.yml` |

Objects:

| Object | Purpose |
| --- | --- |
| Codeunit `MONEI Payments` | The module: `GetLink(SalesInvoiceHeader)` and `Sync(MONEIPayment)`. Its `OnRun` runs `Sync`, so the job catches the errors of one row. Its other procedures without `local` are shared with the two step codeunits and are not part of the interface |
| Codeunits `MONEI Sync Status`, `MONEI Post Receipt` | The two steps of `Sync` |
| Codeunit `MONEI API Client` | `POST /payments`, `GET /payments/{id}`, `POST /payments/{id}/cancel` |
| Codeunit `MONEI Payment Service Mgt.` | Payment Services registration and the report hook |
| Codeunit `MONEI Sync Job` | Job queue entry, Check Now, Schedule Sync |
| Table/Page `MONEI Setup` | Setup. The API key is in isolated storage, not in a field |
| Table/Page `MONEI Payment(s)` | One row per link, views Open and Needs Review |
| Codeunits `MONEI Install`, `MONEI Setup Subscribers` | Setup record at install, Manual Setup entry, environment-copy cleanup |
| Permission sets `MONEI Admin`, `MONEI User` | |

## Build and test

This repo uses [AL-Go for GitHub](https://github.com/microsoft/AL-Go). Do not edit the AL-Go workflow files by hand: "Update AL-Go System Files" overwrites them. Settings are in `.github/AL-Go-Settings.json`.

- **CI/CD** runs on each push to `main`, `release/*` and `feature/*`, except a push that changes only `*.md` files. It builds the app and the test app in a BC container (country `es`) with AppSourceCop, CodeCop and UICop, and runs all AL tests. **Pull Request Build** does the same for each PR to `main`.
- **e2e** (`.github/workflows/e2e.yml`) runs on each PR from this repo, not from forks or Dependabot. It needs the repo secret `MONEI_TEST_API_KEY`. See [e2e/README.md](e2e/README.md).
- **commitlint** checks the PR commits against conventional commits.
- The AL tests use `TestHttpRequestPolicy = BlockOutboundRequests`. Each test codeunit forwards its `[HttpClientHandler]` to the library `MONEI Http Mock`, which replays the fixtures in `test/fixtures`.

To develop locally, use the AL Language extension in VS Code with `al.code-workspace`, or AL-Go's "Create Online Development Environment" workflow.

Fixture capture (local, needs the test key in the gitignored `e2e/.env`):

```
cd e2e && npm ci && cd ..
node e2e/scripts/capture-fixtures.ts   # Node 22.18 or later; creates 4 MONEI test payments
```

Translations, after any change to a caption, label or tooltip:

```
python3 scripts/sync-xlf.py "<MONEI Payments .app from the CI Apps artifact>"   # after any caption/label change: syncs app/Translations/MONEI Payments.es-ES.xlf, fails if a string has no Spanish text
python3 scripts/sync-xlf.py --check "<same .app>"                                # check only
```

Analyzer warnings that stay:

| Warning | Reason |
| --- | --- |
| AS0081 `internalsVisibleTo` exposes internal objects | The test app calls the internal module and its tables. Access modifiers are not a security boundary. |
| AS0092 no `applicationInsightsConnectionString` | Application Insights is optional for AppSource. The app sends no telemetry. |

## Release

Run AL-Go's **Create Release** workflow from `main`. The version comes from `app.json` plus the build number. The CI/CD run on `main` deploys to the BC sandbox when the GitHub environment `sandbox` has its `AuthContext` secret. Signing is off (`doNotSignApps`) until Azure Artifact Signing is set up.

Before the AppSource submission:

- [ ] The affix and the object range from Microsoft replace the placeholders `MONEI` and 70500000–70500099.
- [ ] AL-Go `trustedSigning` (Azure Artifact Signing) is set, and `doNotSignApps` is removed.
- [ ] The help page `https://docs.monei.com/accounting/business-central` (`help` and `contextSensitiveHelpUrl` in `app/app.json`) answers 200.
- [ ] `docs/manual-check.md` passed in the online sandbox.

## License

MIT
