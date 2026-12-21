# UiPath bot `ShopEasy_StockBooking`: build guide

The ERP has no API, only the web page of the lecturer's simulation. That is the case for RPA ("API before RPA" does not apply). The bot books the returned goods on that page and hands the document number back to the clerk. It is an **attended** bot: the clerk starts it from the Camunda task `t_stock` (form `book-stock-erp`). Integration through Orchestrator or a Camunda connector is the optional part of the task and is **not** built (see section 7).

Built in UiPath Studio Web on 21.12.2026. This guide was written first as the **design** (sections 1 to 7); Claude Code then built the bot in the user's Studio Web session and tested it (see `../AI-USAGE.md`). The bot **as built** differs from the design in a few places: section 8 lists what was built, what was left out and what was learned. Test results: [TEST-CASES.md](TEST-CASES.md).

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

## 3. Steps (design; see section 8 for the bot as built)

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

Test cases and their results are in [TEST-CASES.md](TEST-CASES.md). Check the result in the bot's output (the log line `RESULT status=... doc=... err=...`). The journal and the stock of the ERP page could **not** be checked from outside, because the bot's browser has its own storage of the simulation (see TEST-CASES.md). A person can repeat a test in their own browser and compare the tab "Buchungsjournal" / `ErpSim.getStock("SKU")`. Screenshots were not saved by the bot (no Take Screenshot activity); the team adds screenshots of Studio Web for the hand-in.

## 6. Export

The project lives in the Studio Web account of the team member (project `ShopEasy_StockBooking`, workflow `Main.xaml`, Cloud Workspace). It was exported on 21.12.2026 ("Download solution", done by the team member because the automated download did not arrive): archive `ShopEasy_StockBooking.uis` and the unpacked project in `ShopEasy_StockBooking/` (`Main.xaml`, `project.json`). It is not published to Orchestrator.

## 7. Not built (optional part of the task)

Orchestrator, an unattended robot and the Camunda UiPath connector would let the process start the bot itself and wait for the result. We did not build it: the clerk is needed anyway for the goods inspection, the booking is a few clicks, and a community licence has no unattended robot. Documented as an extension in `../REFLECTION.md`.

## 8. The bot as built (21.12.2026)

Studio Web, **Classic view**, workflow `Main.xaml`, expressions in VB.NET. Arguments as in section 2 (all `String`; In: `returnId`, `orderId`, `items`, `warehouse`, `clerk`; Out: `erpDocumentNumber`, `status`, `errorMessage`). Variables: `resultStatus`, `errorCode`.

Structure:

- **Try Catch**
  - **Try: Retry Scope** (default number of retries and interval)
    - Assign `errorMessage = String.Empty` (clean start of every attempt)
    - **Use Browser** Chrome, window title `ShopEasy ERP*`, URL `https://anhe0003.github.io/this-and-that/ERP_Bestandsbuchung.html?returnId=[returnId]&orderId=[orderId]&items=[items]`
      - Type Into `#clerk` with `clerk`
      - Select Item `#warehouse`; the page's option text is `RL01 – Retourenlager` (en dash), so the code is mapped: `If(warehouse = "HL01", "HL01 " & ChrW(8211) & " Hauptlager", If(warehouse = "BW01", "BW01 " & ChrW(8211) & " B-Warenlager", "RL01 " & ChrW(8211) & " Retourenlager"))`
      - Click `#book-btn`
      - Check App State: wait up to 20 s for `#result:not([hidden])`
        - appears: Get Attribute `data-status` of `#result` into `resultStatus`; if it is `success`: Get Text `#result-docno` into `erpDocumentNumber`, `status = BOOKED`; else Get Text of `#result li` into `errorMessage`, Get Attribute `data-code` into `errorCode`, `status = If(errorCode = "VALIDATION", "VALIDATION_ERROR", "SYSTEM_ERROR")`
        - does not appear: `status = SYSTEM_ERROR`, `errorMessage = "ERP result did not appear within the timeout"`
    - If `status = "SYSTEM_ERROR"`: Throw `New System.Exception(errorMessage)`. This makes the Retry Scope try again. A `VALIDATION_ERROR` or `BOOKED` is never retried.
  - **Catch Exception**: `status = SYSTEM_ERROR`, `errorMessage = exception.Message` (after the retries are used up, or on a missing selector or page)
- **Log Message** `"RESULT status=" & status & " doc=" & erpDocumentNumber & " err=" & errorMessage`

All element selectors are strict selectors, for example `<webctrl tag='INPUT' id='clerk' />` and `<webctrl css-selector='#result li' />`.

**Deviations from the design (section 3):**

- **No row loop.** The return ID, order ID and the item rows are filled by the **URL prefill** of the page (`returnId`, `orderId`, `items`); the bot types only the clerk and selects the warehouse. This is shorter and the page does the row handling, but it depends on the prefill feature of the page. The booking date is the page default (today).
- **No input check before the browser opens** (step 1). Invalid input (T5, T7) is rejected by the ERP page; the bot reads the page's error text. The result is the same (no booking), but the browser opens first.
- **No row check** (step 5, `#pos-i-name`) and no check of the document number pattern.
- **Retry on any `SYSTEM_ERROR`, up to three attempts**, instead of once (the Retry Scope default). The same retry also runs for a missing selector (T11), which only costs time.
- **No Take Screenshot, no message box to the clerk.** The bot returns `status`, `erpDocumentNumber` and `errorMessage` as output arguments and logs them. It is not published and not started from Camunda.

**What we learned about Studio Web (for the next person):**

- Studio Web needs UiPath Assistant on the Mac, signed in, and the UiPath Chrome extension for browser automation. macOS privacy permissions for UiPath Assistant and UiPath UIAutomation are needed once (System Settings, Privacy & Security).
- A typed strict selector works only if the activity's **Window selector** is filled: `<html app='chrome' title='ShopEasy ERP*' />`.
- The result box `#result` is always in the page (`data-status="idle"`, attribute `hidden`). Waiting for `#result[data-status]` returns at once and gives no result; wait for `#result:not([hidden])`.
- In Get Attribute, type the attribute name and press Tab (Return picks a suggestion such as `checked`).
- In the VB expression editor, Escape closes the whole dialog unless an autocomplete popup is open.
- **Debug pauses at every caught exception.** Click "Continue" until the run ends. A normal run without the debugger should not pause (not tested).
- The bot's browser has its own storage of the ERP simulation. Settings (delay, error rate) and the journal survive for about a minute between runs and then restart. T8 and T9 were therefore set by a temporary Inject Js Script step (`document.getElementById('setting-delay')`, `#setting-errors`, `#setting-error-rate`, then a `change` event) at the start of the Use Browser block; it was removed after the tests.
