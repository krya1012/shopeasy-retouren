# Sprint 5: RPA (UiPath) and AI agent (n8n)

Period 8.12.2026–12.1.2027. Hand-in in ILIAS by 11:30. Task: `Aufgabe DvG WS26_Sprint 5+6.pdf`. All documentation is in English. AI use: [AI-USAGE.md](AI-USAGE.md).

## State

| Part of the task | State |
|---|---|
| 1. RPA bot for the ERP stock booking (`t_stock`) with tests | guide and test cases written: [rpa/UIPATH-BUILD-GUIDE.md](rpa/UIPATH-BUILD-GUIDE.md), [rpa/TEST-CASES.md](rpa/TEST-CASES.md). **Open: the team builds the bot in Studio Web, runs the tests, adds the export, log and screenshots.** Camunda integration of the bot (optional) is not built. |
| 2. AI agent (n8n) for the reason and fraud check, with tests, integrated into Camunda | done: [n8n/](n8n/) (two workflows), [agent-tests/](agent-tests/) (20 mails, evaluation [EVALUATION.md](agent-tests/EVALUATION.md)), integration in `../sprint4-workflow` (service task `t_extract`, `t_ai`, 121 automated tests); live run with the local cluster done once |
| 3. Reflection RPA compared with AI agent | draft: [REFLECTION.md](REFLECTION.md); **open: the team checks it and adds its own experience from the bot** |
| Open | answers of the lecturer (REFLECTION.md, last section); personal reflection of Sprint 6 (written by each person without AI) |

## What was built

- **`return-extract`** (n8n AI workflow): reads order, customer, articles and reason from the free text of an e-mail. A fixed flow with an LLM step; a code node checks patterns and codes and lowers the confidence.
- **`return-assess`** (n8n AI agent): classifies the reason and looks for fraud signals. The LLM decides when to call two read-only tools (order, earlier returns of the customer) and gives a score from 0 to 1, signals and a short explanation. A guard in n8n and a second check in Java catch invalid answers and instructions hidden in the mail text (prompt injection).
- **Camunda**: `t_extract` (job `extract-email-return`) and gateway `gw_ext`: only a confident, complete reading skips the clerk; `t_parse` stays as the human fallback with the form prefilled. `t_ai` (job `assess-return`) calls the agent; no score means manual review (DMN rule 5). The score only advises, a person decides (see the reflection).
- **Modes**: `workflow.agent.mode=stub` (default, Sprint 4 behaviour, no n8n needed) or `n8n`.

## Run

1. n8n (Docker, port 5678) with a Gemini credential created in its UI (the key is only stored by n8n, never in the repository). Import and publish the workflows: `n8n/import.sh`.
2. REST mock of Sprint 2 on port 8081 (n8n reaches it as `host.docker.internal:8081`).
3. Evaluation: `agent-tests/evaluate.sh` (about 10 minutes, free-tier limits), result in `agent-tests/EVALUATION.md`.
4. Process: see [DEMO-SCRIPT.md](DEMO-SCRIPT.md).
5. Tests: `cd ../sprint4-workflow && ./gradlew test` (needs Docker).

## Folder

| Path | Content |
|---|---|
| `n8n/` | the two workflows as JSON, `import.sh` |
| `agent-tests/` | `emails.json` (20 cases), `evaluate.sh`, `report.sh`, `results/`, `EVALUATION.md` |
| `rpa/` | build guide and test cases of the UiPath bot (project export and log to be added by the team) |
| `REFLECTION.md` | comparison RPA and AI agent (team), questions for the lecturer |
| `DEMO-SCRIPT.md` | steps for the demo |
