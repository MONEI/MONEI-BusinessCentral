# Manual check in the online sandbox

A short run by a person in the Business Central online sandbox, before each AppSource submission. The AL tests and the e2e run in a container. This run covers what only the online service shows: the real install, the HttpClient consent, and the Spanish captions as a Spanish accountant reads them.

Time: about 20 minutes.

## Before you start

- AL-Go has deployed the app to the sandbox. The CI/CD workflow on `main` does this when the GitHub environment `sandbox` has the `AuthContext` secret. The Deploy job of that run must be green, not skipped.
- The MONEI sandbox tenant (its ID is in the `AuthContext` secret of the GitHub environment `sandbox`), company CRONUS ES.
- Your user language is Español (España) (My Settings → Language). Do every step in Spanish.
- You have the MONEI **test** API key. Never use a live key in the sandbox.

Write down for the report: the date, the BC version (Help → About), and the app version (Extension Management).

## Steps

| # | Do | Expect |
|---|---|---|
| 1 | Open Administración de extensiones. | "MONEI Payments" by MONEI is installed, with the version from the deploy. |
| 2 | Search "Configuración de MONEI" and open it. In Clave de API, paste the test key. | Clave guardada is on. Clave en modo real is off. The key does not show again. |
| 3 | Set Tipo cuenta puente = Banco and Nº serie cobros = a number series. Leave Nº cuenta puente blank and turn on Habilitado. Then set Nº cuenta puente = a bank account and turn on Habilitado again. | The first try fails with "Seleccione una cuenta puente que exista antes de habilitar MONEI." and Habilitado stays off. The second try works, and Habilitado stays on. |
| 4 | Turn on Incluir siempre en documentos. | A confirm asks to update open sales invoices. Answer Sí. |
| 5 | Create and post a sales invoice in EUR, EUR 12.10, for a customer in ES with an email. Use a payment method with no balancing account. | The invoice posts. |
| 6 | Open the posted invoice and choose Vista previa (or Imprimir). | The first MONEI call shows the HttpClient consent prompt. Choose the "allow always" option. The PDF shows "Pagar con MONEI" with a link. |
| 7 | On the posted invoice, choose Pagos MONEI. | One row. Estado = Pendiente. Enlace de pago = the same link as the PDF. Modo real is off. |
| 8 | Open the link. Pay with test card `4444 4444 4444 4406`, expiry `12/34`, CVC `123`. In the 3DS simulator, choose Complete. | MONEI shows the payment as paid. |
| 9 | On Pagos MONEI, choose Comprobar ahora. | Estado = Pagado. Cobro registrado is on. Nº documento registrado has a value. The invoice is closed (Importe pendiente 0), and its customer ledger entry is applied by a Pago entry. |
| 10 | On Configuración de MONEI, choose Programar sincronización. | A message confirms it. The job queue has one recurring entry for the MONEI sync. Choose it again: still one entry. |
| 11 | In Administración de extensiones, uninstall "MONEI Payments" **without** deleting its data. Then install it again. | Configuración de MONEI keeps every value, and Clave guardada is still on. Pagos MONEI keeps the row from step 7. |
| 12 | On Configuración de MONEI, choose Eliminar clave de API. | Clave guardada is off and Habilitado is off. |

If the consent prompt in step 6 was answered wrong, fix it in Administración de extensiones → MONEI Payments → Configurar → Permitir solicitudes HttpClient.

## Spanish captions

Business Central has no standard Spanish term for these five. Task 8 chose them. Check that each one reads naturally to a Spanish accountant and fits where it shows.

| English | Spanish | Where it shows |
|---|---|---|
| Clearing Account No. / Type | Nº cuenta puente / Tipo cuenta puente | Configuración de MONEI, Registro group; the error in step 3 |
| Link | Enlace de pago | Pagos MONEI, column |
| Live Mode / Key Live Mode | Modo real / Clave en modo real | Pagos MONEI, column; Configuración de MONEI, Clave de API group |
| Paid Out | Abonado | Pagos MONEI, Estado. A test payment stays Pagado, so open the filter on Estado and read the list of values |
| Clear Review | Marcar como revisado | Pagos MONEI, action; also the review message "... elija Marcar como revisado." |

Also check that no page of the app shows English text, and that the PDF of an invoice with Language Code ESP says "Pagar con MONEI".

## Report

Write the result as a comment on the release PR: the date, the BC and app versions, pass or fail for each step, and each caption you want changed with the word you suggest.
