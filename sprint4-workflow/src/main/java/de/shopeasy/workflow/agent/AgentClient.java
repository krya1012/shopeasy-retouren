package de.shopeasy.workflow.agent;

/**
 * The AI part of the process (Sprint 5). Two implementations: {@link N8nAgentClient} calls the n8n workflows,
 * {@link StubAgentClient} gives fixed test values (the Sprint 4 behaviour, no n8n and no API key needed). The setting
 * {@code workflow.agent.mode} chooses.
 */
public interface AgentClient {

    /** AI workflow: reads order number, customer, articles and reason from the free text of an e-mail. */
    Extraction extract(EmailMessage message);

    /** AI agent: classifies the reason and looks for fraud patterns (with read-only tools on the return store). */
    Assessment assess(AssessRequest request);
}
