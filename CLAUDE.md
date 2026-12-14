# CLAUDE.md: MONEI Payments for Business Central

AL extension for BC online (AppSource). What it does, the limits and the setup are in [README.md](README.md). Read it first.

## Build and test

- No local AL compiler is assumed. "Run tests" means: push the branch, then watch the GitHub Actions runs. A push that changes only `*.md` files starts no CI/CD run.
  - `gh run list -R MONEI/MONEI-BusinessCentral --branch <branch>`
  - `gh run watch <id> --exit-status`, and `gh run view <id> --log-failed` for a red run.
- **CI/CD** (push to `main`, `release/*`, `feature/*`; not `feat/*`) and **Pull Request Build** compile `app/` and `test/` in a BC container (country `es`) with AppSourceCop, CodeCop and UICop, and run every AL test. A green run must show 0 failed and 0 skipped.
- **e2e** (`.github/workflows/e2e.yml`, PRs from this repo) drives the BC web client with Playwright and pays on the MONEI test API. Details: [e2e/README.md](e2e/README.md).
- **commitlint** runs on PRs. Commit messages are conventional commits.
- Fixtures: `node e2e/scripts/capture-fixtures.ts` from the repo root, with the key in the gitignored `e2e/.env`.
- Translations: `python3 scripts/sync-xlf.py "<MONEI Payments .app from the CI Apps artifact>"` after any caption, label or tooltip change; `--check` only checks. Spanish BC terms must match Microsoft's Base Application es-ES XLIFF.
- Secrets: repo secret `MONEI_TEST_API_KEY` and `e2e/.env`. Never print, echo or log the key. The e2e scans its artifacts for it.

## Rules

- **Never edit AL-Go system files by hand.** That is every workflow in `.github/workflows/` except `e2e.yml` and `commitlint.yml`, and the AL-Go scripts. "Update AL-Go System Files" overwrites them. Change behaviour through `.github/AL-Go-Settings.json` or AL-Go's documented customization paths.
- **One deep module.** Codeunit `MNI Payments` is the interface: `GetLink(SalesInvoiceHeader): Text` and `Sync(var MNIPayment)`; its `OnRun` runs `Sync` so the job can catch one row's errors. The adapter, the API client, the sync steps and storage sit behind it. Its other procedures without `local` (`FetchPayment`, `IsLinkCurrent`, `ToMinorUnits`, `FindPayableInvoiceEntry`, `CancelPayment`, `GetJsonText`) are shared with `MNI Sync Status` and `MNI Post Receipt` and are not part of the interface. Its codeunits, tables and enum are `Access = Internal`; the test app reaches them through `internalsVisibleTo`. Do not add a public procedure or a test-only seam.
- **Tests mock only MONEI HTTP.** Each test codeunit that reaches MONEI has `TestHttpRequestPolicy = BlockOutboundRequests` and an `[HttpClientHandler]` that forwards to `MNI Http Mock`, which replays the captured fixtures in `test/fixtures`. Do not mock the app's own codeunits. The mock cannot see request headers or bodies, so AL tests assert the stored `MONEI Payment` row and the posted entries; the e2e asserts what MONEI received (`GET /v1/payments/{id}`).
- Every test has a `// Bug:` comment that names the bug it catches.
- `GetLink` runs inside the invoice report. It must never raise: only the HTTP calls run in a `[TryFunction]`, and they write nothing to the database (a write in a TryFunction is an error on-premises).
- `Sync` commits after each step. Call it only outside a write transaction.
- The API key lives in IsolatedStorage as `SecretText`, never in a field. Keep `[NonDebuggable]` on every procedure that holds it.
- The affix `MNI` is registered with Microsoft (2026-12-14): every object name, and every action or field added to a base object, starts with `MNI`. Captions say MONEI. Object IDs 70500000–70500099 are a placeholder until Microsoft assigns the range. The test app uses 70500900–70500999 and the e2e helper 70500960–70500969. The two ranges overlap, which is safe only because the test app and the e2e helper are never installed together.
