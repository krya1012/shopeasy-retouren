# UiPath bot `ShopEasy_StockBooking`: build guide

The ERP has no API, only the web page of the lecturer's simulation. That is the case for RPA ("API before RPA" does not apply). The bot books the returned goods on that page and hands the document number back to the clerk. It is an **attended** bot: the clerk starts it from the Camunda task `t_stock` (form `book-stock-erp`). Integration through Orchestrator or a Camunda connector is the optional part of the task and is **not** built (see section 7).

Build it in UiPath Studio Web (the team builds, tests and exports it; Claude Code only wrote this guide, see `../AI-USAGE.md`).

## 1. The ERP page (facts read from its source)

Page: `https://anhe0003.github.io/this-and-that/ERP_Bestandsbuchung.html`

| What | Selector (fixed IDs, from the page's own "RPA hints") |
|---|---|
| Return ID (required, `RET-YYYY-NNNNN`), order ID, warehouse (select: `RL01`, `HL01`, `BW01`), booking date (not in the future), clerk, text | `#returnId` `#orderId` `#warehouse` `#bookingDate` `#clerk` `#note` |
| Item row n (counted from 0): SKU, stock type (`FREI`, `BWARE`, `GESPERRT`; a condition code such as `AS_NEW` is mapped), quantity | `#pos-n-sku` `#pos-n-stocktype` `#pos-n-qty` |
| Row status, remove row | `#pos-n-status` `#pos-n-remove` |
| Add row, book | `#add-row` `#book-btn` |
| Result | `#result[data-status="success"]` or `[data-status="error"]`; document number in `#result-docno` (format `MB-YYYY-NNNNNN`); error texts in `#result li` |
| Bulk input | `#bulk-panel` (open it), `#bulk-text` (one line per item: `SKU;qty;type`), `#bulk-apply` |

The URL can prefill the page: `...html?returnId=RET-2026-10001&orderId=ORD-2026-118932&items=SH-BLZ-042-M:1:FREI;SH-SNK-011-42:2:BWARE`. The Camunda form already shows this link (variable `erpUrl`). The page has a response time of 0 to 6 s and an optional random error rate (tab "Simulation & RPA-Hinweise"): the bot must wait for the result and handle errors.

## 2. Project

1. Studio Web: new project `ShopEasy_StockBooking`, type **RPA workflow** (attended, runs in the browser of the clerk).
2. Arguments:

| Name | Direction | Type | Meaning |
|---|---|---|---|
| `returnId` | In | String | e.g. `RET-2026-10001` |
| `orderId` | In | String | e.g. `ORD-2026-118932` (may be empty) |
| `items` | In | String | `SKU:qty:type;SKU:qty:type`, the same format as `erpUrl` of the process |
| `warehouse` | In | String | default `RL01` |
| `clerk` | In | String | default `BH-01` |
| `erpDocumentNumber` | Out | String | `MB-YYYY-NNNNNN` or empty |
| `status` | Out | String | `BOOKED`, `VALIDATION_ERROR`, `SYSTEM_ERROR` |
| `errorMessage` | Out | String | text of `#result li`, empty if booked |

## 3. Steps

1. **Check inputs** (Assign / If): `returnId` matches `^RET-\d{4}-\d{5}$`, `items` not empty, every item has three parts and a quantity of 1 or more. Otherwise set `status = VALIDATION_ERROR`, write `errorMessage`, end. (Cheap check before the browser opens.)
2. **Use Browser**: open the page. Do **not** use the prefill link; type the values, so the bot also works if the clerk's link is missing.
3. **Type Into** `#returnId`, `#orderId`; **Select Item** `#warehouse`; **Type Into** `#bookingDate` (today, `yyyy-MM-dd`); `#clerk`; `#note` = `RPA <returnId>`.
4. **For Each** item (split `items` by `;`, then by `:`; index i from 0): if i > 0 **Click** `#add-row`; **Type Into** `#pos-i-sku`; **Select Item** `#pos-i-stocktype`; **Type Into** `#pos-i-qty`. Use the index in the selector (selector with a variable).
5. **Check the rows** (Check App State / Get Text): `#pos-i-name` must not be empty (the SKU is known to the ERP).
6. **Click** `#book-btn`.
7. **Wait** until `#result` has `data-status` (Check App State with timeout 15 s; the page needs up to 6 s).
8. **If** `data-status = success`: **Get Text** `#result-docno` into `erpDocumentNumber`; check it matches `^MB-\d{4}-\d{6}$`; `status = BOOKED`.
9. **Else**: **Get Text** of all `#result li` into `errorMessage`; `data-code="VALIDATION"` gives `VALIDATION_ERROR`, otherwise `SYSTEM_ERROR`. For `SYSTEM_ERROR` retry **once** (Retry Scope, the page's random errors are transient), then end with the error. A booking that failed on the page has not booked: no risk of a double booking, but never retry after a `success`.
10. **Try Catch** around steps 3 to 9: on a selector or timeout exception take a screenshot (Take Screenshot, saved to `rpa/screenshots/`), set `status = SYSTEM_ERROR`, `errorMessage` = exception message. Show a message box to the clerk: the document number, or "book by hand, link in the task".

Selector tips: use the ID selectors above (UiPath Selector `<webctrl id='returnId' />`); do not record absolute positions. Keep the page's `#busy` overlay in mind: wait until it is gone before the next click (Check App State on `#busy`, hidden).

## 4. Use in the process

The clerk opens the task `t_stock`, starts the bot with the values shown in the form (return, order, items with stock type, see the link), and types the document number from the bot's message into the form field `erpDocumentNumber`. If the bot fails, the clerk books by hand with the link. No process change is needed.

## 5. Tests and log

Test cases are in [TEST-CASES.md](TEST-CASES.md). The team runs them, fills in the log and saves screenshots in `rpa/screenshots/`. Reset the ERP data before a series (page, tab "Simulation & RPA-Hinweise", "Demo-Daten zurücksetzen"). Check the result in two places: the bot's output and the tab "Buchungsjournal" / `ErpSim.getStock("SKU")` in the browser console (stock before and after).

## 6. Export

Download the project from Studio Web (or publish and add the link) and save it in `rpa/` (folder `ShopEasy_StockBooking/`). Record the Studio Web version and the date in the test log.

## 7. Not built (optional part of the task)

Orchestrator, an unattended robot and the Camunda UiPath connector would let the process start the bot itself and wait for the result. We did not build it: the clerk is needed anyway for the goods inspection, the booking is a few clicks, and a community licence has no unattended robot. Documented as an extension in `../REFLECTION.md`.
