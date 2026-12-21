package de.shopeasy.workflow.agent;

import java.util.List;
import java.util.Map;

/**
 * The case that the AI agent assesses. {@code mailText} is the full e-mail if the return came by e-mail (the agent
 * and its guard look for instructions to an AI assistant in it), otherwise {@code null}.
 */
public record AssessRequest(
        String returnId,
        String orderId,
        String customerEmail,
        List<Map<String, Object>> items,
        String reason,
        String reasonText,
        Double returnValue,
        String mailText) {
}
