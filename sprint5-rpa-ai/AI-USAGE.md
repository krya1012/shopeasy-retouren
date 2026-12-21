# AI Use – Sprint 5 (RPA (UiPath) and AI agent (n8n), 8.12.2026–12.1.2027)

According to the task, undocumented AI use leads to failing. Every entry: date, tool, co-author, purpose, review status. Overview of all sprints: [AI-USAGE.md](../AI-USAGE.md). GitHub repository: [https://github.com/krya1012/shopeasy-retouren](https://github.com/krya1012/shopeasy-retouren), this file: [sprint5-rpa-ai/AI-USAGE.md](https://github.com/krya1012/shopeasy-retouren/blob/main/sprint5-rpa-ai/AI-USAGE.md).

**Co-authorship:** entries with Claude Code are created in sessions of **Yaraslau Krautsou** (co-author of Claude Code). Other people are named per entry in the column "Co-author".
**Model:** Claude Code with the setting `opusplan` (Claude Opus 5.5 in planning mode, otherwise Claude Sonnet 5.5), unless entered differently.
**Language:** documentation, code comments and program output are in English (from Sprint 2 on).

Create entries immediately when AI is used, not only at hand-in.

| Date | Tool | Co-author | Purpose / artifact | Review status (team) |
|---|---|---|---|---|
| 21.12.2026 | Claude Code (planning: Claude Opus 5.5, implementation: Claude Sonnet 5.5) | Yaraslau Krautsou | Analysis of the Sprint 5+6 task (PDF) and of the Sprint 4 hooks `t_parse`, `t_ai`, `t_stock`; plan for the RPA bot, the n8n agent and the Camunda integration. Phase 1: filter `customerEmail` and test data (serial returner, order `ORD-2026-119005`) in the Sprint 2 REST mock with tests; two n8n workflows in `n8n/` (`shopeasy-return-extract.json` AI workflow, `shopeasy-return-assess.json` AI agent with two read-only tools and a regex guard against prompt injection) and `n8n/import.sh`; 20 test mails `agent-tests/emails.json`, `agent-tests/evaluate.sh`, `report.sh`. The LLM inside the workflows is Google Gemini (model `gemini-3.1-flash-lite`) through the n8n credential; the test mails were written by Claude Code. The Gemini API key was typed into the chat by the user and used once to create the n8n credential in the container; it is not in the repository. | open: team review of the prompts, the test mails and the evaluation result |
