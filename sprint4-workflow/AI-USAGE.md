# AI Use – Sprint 4 (Workflow (Camunda), 17.11.–8.12.2026)

**Demo video (YouTube, unlisted, about 7.5 minutes, no voice, captions on screen): [https://youtu.be/lhbpNZVlssY](https://youtu.be/lhbpNZVlssY)**

## Hand-in

Upload this file to ILIAS (deadline **8.12.2026, 11:30**). Everything else is in the GitHub repository:

- Demo video: [https://youtu.be/lhbpNZVlssY](https://youtu.be/lhbpNZVlssY) (all cases: marketplace and e-mail returns; accepted, rejected, manual review; gRPC service, shipping API and payment not reachable)
- Repository: [https://github.com/krya1012/shopeasy-retouren](https://github.com/krya1012/shopeasy-retouren) (**private**: the lecturer must be invited as a collaborator, or the repository made public, before the meeting)
- Sprint 4 folder: [sprint4-workflow](https://github.com/krya1012/shopeasy-retouren/tree/main/sprint4-workflow)
- Start with [README.md](https://github.com/krya1012/shopeasy-retouren/blob/main/sprint4-workflow/README.md), [ARCHITECTURE.md](https://github.com/krya1012/shopeasy-retouren/blob/main/sprint4-workflow/ARCHITECTURE.md) (architecture, element mapping, error handling, test cases) and [DEMO-SCRIPT.md](https://github.com/krya1012/shopeasy-retouren/blob/main/sprint4-workflow/DEMO-SCRIPT.md) (the demo steps; `demo.sh` runs them for the video)

According to the task, undocumented AI use leads to failing. Every entry: date, tool, co-author, purpose, review status. Overview of all sprints: [AI-USAGE.md](../AI-USAGE.md). GitHub repository: [https://github.com/krya1012/shopeasy-retouren](https://github.com/krya1012/shopeasy-retouren), this file: [sprint4-workflow/AI-USAGE.md](https://github.com/krya1012/shopeasy-retouren/blob/main/sprint4-workflow/AI-USAGE.md).

**Co-authorship:** entries with Claude Code are created in sessions of **Yaraslau Krautsou** (co-author of Claude Code). Other people are named per entry in the column "Co-author".
**Model:** Claude Code with the setting `opusplan` (Claude Opus 5.5 in planning mode, otherwise Claude Sonnet 5.5), unless entered differently.
**Language:** documentation, code comments and program output are in English (from Sprint 2 on).

Create entries immediately when AI is used, not only at hand-in.

| Date | Tool | Co-author | Purpose / artifact | Review status (team) |
|---|---|---|---|---|
| 24.11.2026 | Claude Code (planning: Claude Opus 5.5, implementation: Claude Sonnet 5.5) | Yaraslau Krautsou | Analysis of the Sprint 4 task (PDF) and of the Sprint 1 to 3 results; plan for architecture and model; `process/returns-process.bpmn` (generated from the Sprint 1 model by a one-off script, then linted), `process/registration-check.dmn`, `process/acceptance-decision.dmn`, 8 forms in `process/forms/`; Gradle build and `ReturnsProcessTest` (24 tests); `ARCHITECTURE.md`, `README.md`; CI job `workflow` | Drafted by AI. Run and shown: `c8ctl bpmn lint` clean, `dmnlint` clean, forms valid against the Camunda form schema, deployment to a local Camunda 8.10 cluster ok, 24 tests green. Not yet read in full by Yaraslau Krautsou; assumptions in `ARCHITECTURE.md` section 7 not yet confirmed |
| 24.11.2026 | Claude Code (planning: Claude Opus 5.5, implementation: Claude Sonnet 5.5) | Yaraslau Krautsou | Job workers and tests: `POST /api/v1/returns` and web shop orders in the Sprint 2 REST mock (with tests and README entry); worker application in `src/main/java/de/shopeasy/workflow/` (six job workers, marketplace poller, REST client, status service, RabbitMQ sender); 67 further tests (91 in total); `DEMO-SCRIPT.md`; updates of `ARCHITECTURE.md`, `README.md`; Gradle composite build on `sprint2-integration` | Drafted by AI. Run and shown: all tests green (`./gradlew test` in `sprint4-workflow`, `./gradlew :rest-mock:test` in `sprint2-integration`); every demo case was run live against the real REST mock, gRPC service, RabbitMQ consumer and a local Camunda 8.10 cluster. Not yet read in full by Yaraslau Krautsou; assumptions in `ARCHITECTURE.md` section 7 not yet confirmed |
| 07.12.2026 | Claude Code (planning: Claude Opus 5.5, implementation: Claude Sonnet 5.5) | Yaraslau Krautsou | Demo video: presenter script `demo.sh` (tmux screen, captions, automatic lookup of the user task keys, waiting for the expected log lines); `DEMO-SCRIPT.md` section "Automated run" and the explicit end of case D; terminal view for the video (live process view pane, form summary before each human task, captions, no browser), `./demo.sh record` (screen recording with ffmpeg, trim, crop, chapter list); PNG of the diagram moved to `process/`, README and ARCHITECTURE open items updated | Drafted by AI. Run and shown: `bash -n demo.sh`, headless run of all cases A to F (about 90 s with automatic Enter) against the real REST mock, gRPC service, RabbitMQ consumer and a local Camunda 8.10 cluster: all expected log lines and task steps matched, RET-2026-00457, 00458, 00463, 00464, 00465 and 00467 ended CLOSED; `./demo.sh record` tested with short waits (video, crop and chapters checked on frames). Not yet read in full by Yaraslau Krautsou |
