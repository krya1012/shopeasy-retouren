package de.shopeasy.workflow.agent;

/** The e-mail of a customer as it arrives with the start message {@code email-return-received}. */
public record EmailMessage(String from, String subject, String body) {
}
