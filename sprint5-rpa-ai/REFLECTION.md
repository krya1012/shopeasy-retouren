# Reflection: RPA compared with an AI agent (team)

**Status: draft by Claude Code (see AI-USAGE.md). The bot observations in section 2 come from the Studio Web test runs of 21.12.2026 (`rpa/TEST-CASES.md`). The team checks every statement and adds its own experience. The personal reflection of Sprint 6 is separate and written by each person without AI.**

## 1. The two cases

| | RPA bot (stock booking, `t_stock`) | AI agent (reason and fraud, `t_extract` and `t_ai`) |
|---|---|---|
| Input | structured: return, order, items with stock type | free text of an e-mail, order and return history |
| System | web page without API (ERP simulation) | REST mock with an API, LLM (Gemini) |
| Who controls the flow? | the developer (fixed steps) | the LLM (which tool, how often) inside limits (max 6 steps, read-only tools) |
| Result | exact: a document number | a judgement: reason code, score, explanation |
| Right answer | yes or no | often a matter of degree |

Guiding question of the lecture, "who controls the flow?", and its decision tree: the booking has a fixed flow and clear rules, so a bot is enough and an LLM would add risk without benefit. Reading a free text and weighing signals has no fixed rules: that is where an LLM helps. The e-mail reading is an AI workflow (fixed flow, one LLM step); only the assessment is an agent, because there the LLM chooses the tool calls.

## 2. Comparison

- **Stability.** The bot breaks when the page changes (selector, layout); it fails loudly (exception) and the fix is local. The agent fails quietly: a plausible but wrong answer. Measured in [agent-tests/EVALUATION.md](agent-tests/EVALUATION.md): reading 20/20 on 20 mails, assessment with one missed fraud case and one false alarm, and one request that failed because of an overloaded LLM service (a transient 503). Bot results ([rpa/TEST-CASES.md](rpa/TEST-CASES.md)): the valid bookings (T1 to T4) and the page's validation errors (T5 to T7) were read correctly, a slow page was waited for (T8: 13 s instead of 7 s), and a changed selector or a missing page ended as a caught `SYSTEM_ERROR` (T10, T11). The bot failed loudly every time, but it also failed **quietly once, through our own mistake**: the first wait matched the always present, still hidden result box and the run ended "Successful" without a result. Only reading the logged result found it. A bot that runs without an error is not yet a bot that works.
- **Testing.** The bot is tested like software: same input, same output. The agent can only be tested statistically; a run can differ from the next one. We therefore test in layers: the Java code with fake agents (deterministic, 30 new unit and process tests) and the real LLM with a test set and a report (not deterministic, shown with numbers).
- **Risk.** Bot: wrong booking if the page is misread (mitigation as built: no retry after a success or a validation error; the checks of the row names and of the document number pattern are in the design but were not built). Agent: prompt injection (hidden text in a mail tries to set the score to 0; test case `I01`, caught by a rule in n8n and a second check in Java), wrong accusation of a customer (a score is only advice; a person decides: GDPR Art. 22, EU AI Act human oversight), data sent to an LLM provider (the mail text and order data go to Google; a data protection question for a real shop). Least privilege: the agent has two read-only tools, no write access.
- **Cost and effort.** Bot: build time and maintenance for every page change; licence. Agent: a few cents per request, 4 to 17 seconds per call, rate limits of the free tier (the evaluation needs pauses), model changes (`gemini-2.5-flash` was no longer available to new users while we built, we moved to `gemini-3.1-flash-lite`). Bot: the build time was not measured; most of it went into connecting Studio Web to the local machine and into learning the tool, the workflow itself has about 25 small activities. Random errors (T9, rate 50 %): without retry one run in five booked; with a retry scope of three attempts most runs booked and one used all attempts and ended as a clean `SYSTEM_ERROR`. A retry is safe here only because the page books nothing when it reports a system error.
- **Robustness of the process.** Both are wrapped by the process: a bot failure leads to booking by hand; an AI failure leads to a clerk (`t_parse`, `t_man1`) after three attempts. The design rule: AI and bots may be unavailable, the process must still work.
- **Explainability.** The bot's steps are readable. The agent gives a short explanation and signal codes, which the clerk sees in the form; the reasoning inside the model is not inspectable.
- **API before RPA.** For the ERP there is no API, so RPA is the right tool. Where an API exists (the REST mock), a worker or the agent's tools use it.

## 3. What we would do next

- Bot: unattended robot with Orchestrator and the Camunda UiPath connector (optional part of the task), so the process starts the booking itself.
- Agent: more test mails and a second model for the comparison; log the score and the clerk's final decision to see how often they differ; limit the data sent to the LLM.

## 4. Questions for the lecturer ("stimmt euch ab")

1. Is Google Gemini through n8n fine for the AI agent, and is a local n8n enough?
2. May the agent replace the manual capture `t_parse` if a clerk stays in the loop for unsure readings?
3. Is an attended bot, started by the clerk, enough, or must the bot be called from the process?
