# E2E

Playwright drives the Business Central web client in a BcContainerHelper container and pays real links on the MONEI test API.

## CI

`.github/workflows/e2e.yml` runs on every PR from this repo and on `workflow_dispatch`, on `windows-latest`:

1. Checks that the e2e account offers Bizum (see below). Fails when the repo secret `MONEI_TEST_API_KEY` is missing.
2. Downloads the self-contained smtp4dev 3.16.1 into the workspace.
3. Moves the Docker data root to the workspace drive (D:). On C: the BC image (~11 GB), the container and the artifact cache left 0.1 GB free and Playwright failed with ENOSPC. Disk report steps at start, after the container and at the end write free space per drive to the job summary.
4. Creates container `bce2e` with the latest sandbox artifact for country `es` (the same as AL-Go) and `UserPassword` authentication. The admin password is random per run and masked.
5. Compiles and publishes the app and `e2e/helper` in the container.
6. Starts smtp4dev inside the container (`docker exec -d`; the workspace is mounted as `c:\sources`): SMTP on `localhost:2525`, API on `http://bce2e:5000` for the runner. It runs in the container because the container cannot reach the runner host (TCP to the NAT gateway `172.28.0.1:2525` timed out, firewall rule or not).
7. Runs codeunit `MONEI E2E Helper`.`Configure` with `Invoke-NavContainerCodeunit`: it allows HttpClient requests for MONEI Payments, adds a default SMTP account that points to smtp4dev, creates the `MONEIE2E` clearing bank account, number series and payment method, sets a Company Information bank name (without one, every render asks about missing payment information), turns off teaching tips and renders one invoice PDF (the first render in a new container took over 2 minutes in the web client).
8. Runs `npx playwright test` with `MONEI_TEST_API_KEY` and a random scan canary.
9. Scans the report, the test results and the diagnostics for the API key (`scripts/scan-artifacts.ts`, which also opens the zip inside the HTML report). It fails when it finds the key, or when it cannot find the canary (then it did not read the report). Only a passed scan uploads the files.

Traces and videos are off, because the setup spec types the API key into the web client. The key goes into the field through a function the page calls (`setSecretField`): the HTML report records the arguments of `fill`, `press` and `evaluate`.

## Specs

Projects run in this order, each after the one before passes:

1. `setup` (`specs/setup.ts`): MONEI Setup with the test key, the clearing account, the number series, Enabled, and "Always include" (answers its confirm). A missing key fails with the variable name.
2. `payments`:
   - `card.spec.ts`: EUR 12.10 invoice, preview, link from the MONEI Payments page, card payment with the 3DS simulator, Check Now until Receipt Posted, then the invoice entry closed by the receipt, and `GET /v1/payments/{id}`: amount, billing country ES, `metadata.bcInvoiceNo`, `traceDetails.source` `MONEI/BusinessCentral` with the app version;
   - `bizum.spec.ts`: the same for EUR 4.00, phone `500000000`;
   - `email.spec.ts`: Send email from the email editor; the body and the PDF carry the payment ID of the invoice's only row;
   - `print.spec.ts`: Print (not Preview) to the browser printer; a new BC session sees the row, so it is committed.

Each payments spec creates one MONEI test payment: 4 per run (the rate limit is shared with WooCommerce CI).

## Docs screenshots

`specs/docs-shots.ts` takes the screenshots of the docs.monei.com Business Central page. It is not a test and runs only on request:

```
gh workflow run e2e.yml --ref <branch> -f docs_shots=true
```

With `docs_shots`, the workflow runs the `setup` and `docs-shots` projects only (`E2E_DOCS_SHOTS=1`), not the payment specs. The flow makes one card test payment and writes the PNGs to `e2e/docs-shots`. The key scan reads that folder too, and only a passed scan uploads it as the `docs-shots` artifact. One failed shot does not stop the others: the run fails at the end and lists them.

The scan cannot read pixels. Look at each PNG before you add it to the docs repo.

## Helper app

`e2e/helper` is published only into the e2e container, never shipped:

- `Configure(SmtpServer)`: the setup above. The SMTP connector's account table is internal, so the helper writes it through `RecordRef`.
- Page `MONEI E2E Helper` (70500960):
  - "Create Posted Invoice" posts an invoice of "Amount in Cents" (VAT included) to a new ES customer with "Customer Email" and MONEI as its payment service, dated today;
  - "Read Invoice State" writes the invoice's MONEI Payment rows and customer ledger entries as JSON (table "MONEI Payment" is internal, so it reads it through `RecordRef`).

  Each action writes "Last Result"; a dialog instead fails the spec with its text.

## Utilities

- `utils/bc.ts`: `signIn`, `openPage(id, caption, filter)`, `editPage`, `readField`, `setField`, `setSecretField`, `toggleField`, `runAction(caption, tab)`, `getDialog`, `answerDialog`, `readGridCell`, and `attachDiagnostics` (page HTML and ARIA tree of every frame, for `afterEach` on failure).
- `utils/invoice.ts`: the helper actions, `previewInvoice`, `printInvoice`, `emailInvoice`, `readPaymentsLink`, `checkNowUntilReceiptPosted`.
- `utils/monei-checkout.ts`: `payLink(page, link, 'card' | 'bizum')` pays on the hosted page and waits until MONEI leaves PENDING; `getPayment(id)`.
- `utils/smtp4dev.ts`: `findMessage(subject)`, `readBody(id)`, `readAttachments(id)`, `readPdfText(pdf)`.

Environment: `BC_URL`, `BC_USER`, `BC_PASSWORD`, `BC_COMPANY`, optional `BC_TENANT` (default `default`), `SMTP4DEV_URL`.

## AL test fixtures

`scripts/capture-fixtures.ts` captures the MONEI responses in `test/fixtures`, which the AL tests replay through `MONEI Http Mock`. Run it by hand from the repo root, after `npm ci` here, with the key in `e2e/.env`: `node e2e/scripts/capture-fixtures.ts` (Node 22.18 or later). It creates 4 test payments and pays two of them on the hosted page with Playwright (3DS simulator: Complete, then Fail).

Each file is `{"source", "status", "body"}`. `source.kind` is `captured` or `derived` (statuses MONEI cannot produce on demand, edited from a capture). The script replaces the account ID, IP addresses, the key tail and fingerprints; raw responses stay in the OS temp folder.

## Bizum on the e2e account

The first workflow step checks it on every run and fails when Bizum is missing. Result on 2026-12-10 (EUR 4.00, GitHub-hosted runner):

- `GET /v1/allowed-payment-methods?countryCode=ES` (API key): bizum, googlePay, applePay, cardPresent, paypal, card.
- `GET /v1/payment-methods?accountId=…&countryCode=ES`: the same list, Bizum included.
- `GET /v1/payment-methods?accountId=…` with no `countryCode`: no Bizum.

So Bizum is offered only when the request carries country ES. The Bizum spec must use a customer with billing country ES.

When test Bizum is down, every test Bizum payment fails with `E647`, and `bizum.spec.ts` fails at `payLink` with that code. It is not skipped.
