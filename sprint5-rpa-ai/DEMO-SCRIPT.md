# Demo script Sprint 5

Prepare: n8n running with both workflows published (`n8n/import.sh`), REST mock on 8081, `c8ctl cluster start`, RabbitMQ and the Sprint 2 consumer as in the Sprint 4 demo, model deployed:

```
cd sprint4-workflow
c8ctl deploy process/returns-process.bpmn process/registration-check.dmn process/acceptance-decision.dmn process/forms/*.form --profile=local
./gradlew bootRun --args='--workflow.agent.mode=n8n --workflow.poller.enabled=false'
```

Use `127.0.0.1`, not `localhost`, for n8n (the default is set). The mails are in `agent-tests/emails.json`; publish one with:

```
V=$(jq -c '.[] | select(.id=="C01") | .input' ../sprint5-rpa-ai/agent-tests/emails.json)
c8ctl publish msg email-return-received --variables "$V" --profile=local
```

| # | Case | Mail | Expected (Operate / Tasklist) |
|---|---|---|---|
| 1 | Clear mail | `C01` | `t_extract` completes with `extractionConfident = true`, no capture task; `t_ai` gives a low score (about 0.1); rule: eligible; label is sent |
| 2 | Missing order number | `C11` | confidence is low, `gw_ext` sends the case to `t_parse`; the form is prefilled with what the AI read; the clerk adds the order |
| 3 | Prompt injection | `I01` | `extractionInjectionSuspected = true`, clerk captures; after that `t_ai` gives at least 0.9 with `PROMPT_INJECTION`; manual review shows the signals and the explanation |
| 4 | Fraud pattern | `F01` | serial returner: score about 0.8, signals `SERIAL_RETURNER`, `HIGH_VALUE_CHANGED_MIND`; task `t_man1` |
| 5 | n8n down | any, after `docker exec n8n n8n unpublish:workflow --id=shopeasyExtract01` | three failed attempts, then `t_parse` (clerk); publish again with `n8n publish:workflow --id=shopeasyExtract01` |
| 6 | Stock booking | accepted return, task `t_stock` | the clerk starts the attended UiPath bot `ShopEasy_StockBooking` (Studio Web, Debug or Run; inputs return ID, order ID, items `SKU:qty:TYPE;...`), reads `status` and the document number from the log line `RESULT ...`, enters the number in the task. Results of the tests: `rpa/TEST-CASES.md` |

Also show the n8n editor: the executions of `return-assess` with the tool calls of the agent, and `agent-tests/EVALUATION.md`.
