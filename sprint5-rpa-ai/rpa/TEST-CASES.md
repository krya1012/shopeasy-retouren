# Test cases of the bot `ShopEasy_StockBooking`

Run by the team in Studio Web. Reset the ERP data before the series. "Stock" = `ErpSim.getStock(sku)` in the browser console before and after.

| # | Case | Input | Expected result | Result (team) | Screenshot |
|---|---|---|---|---|---|
| T1 | One item, stock type FREI | `RET-2026-10001`, `ORD-2026-118932`, `SH-BLZ-042-M:1:FREI` | `status = BOOKED`, `erpDocumentNumber` like `MB-2026-000001`, `FREI` of the SKU +1, journal has one line | open | |
| T2 | Two items, FREI and BWARE | `SH-BLZ-042-M:1:FREI;SH-SNK-011-42:2:BWARE` | one document with two lines, FREI +1 and BWARE +2 | open | |
| T3 | Condition code instead of type | `SH-SOC-003:3:AS_NEW` | booked as `FREI` (the page maps the code) | open | |
| T4 | Order ID empty | order `""` | booked (the order ID is optional) | open | |
| T5 | Invalid return ID | `RET-2026-1` | `VALIDATION_ERROR` before the browser opens, no booking | open | |
| T6 | Unknown SKU | `SH-XXX-999:1:FREI` | no booking, `VALIDATION_ERROR` or `SYSTEM_ERROR` with the text of the page, stock unchanged | open | |
| T7 | Quantity 0 or empty items | `SH-BLZ-042-M:0:FREI`, `""` | `VALIDATION_ERROR`, no booking | open | |
| T8 | Slow system | set the response time to "6 Sekunden" and run T1 | booked, the bot waited (no timeout) | open | |
| T9 | Random system errors | switch errors on, rate 50 %, run T1 five times | each run ends with `BOOKED` or a clean `SYSTEM_ERROR`; after a failed run no line in the journal; no double booking | open | |
| T10 | Page not reachable | wrong URL in the project | `SYSTEM_ERROR`, screenshot, message to the clerk, no crash | open | |
| T11 | Selector changed | change one selector on purpose (`#book-btn` to `#book-btnx`) | exception caught, screenshot, `SYSTEM_ERROR`; fix the selector afterwards | open | |

Notes for the reflection: how long did the build take, which selectors broke, how robust is the bot against the random errors (T9), what did T10 and T11 show about the maintenance cost.
