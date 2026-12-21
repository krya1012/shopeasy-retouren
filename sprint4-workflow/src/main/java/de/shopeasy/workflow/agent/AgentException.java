package de.shopeasy.workflow.agent;

/**
 * The AI agent (n8n) could not give a usable answer: not reachable, timeout, error status, or an answer that is not
 * the agreed JSON. The workers treat every such failure the same way: try again while retries are left, then hand the
 * case to a person.
 */
public class AgentException extends RuntimeException {

    public AgentException(String message) {
        super(message);
    }

    public AgentException(String message, Throwable cause) {
        super(message, cause);
    }
}
