package de.shopeasy.workflow.agent;

import java.util.List;

/**
 * What the AI workflow read from an e-mail. Every field may be missing ({@code null} or empty); the list
 * {@code missingFields} names them. {@code confidence} is 0 to 1; {@code injectionSuspected} is true if the text
 * contains an instruction to an AI assistant.
 */
public record Extraction(
        String orderId,
        String customerEmail,
        List<Line> items,
        String reason,
        String reasonText,
        double confidence,
        List<String> missingFields,
        boolean injectionSuspected) {

    /** One returned article. */
    public record Line(String sku, int quantity) {
    }

    /** Nothing was read: the clerk has to type everything (the behaviour of Sprint 4). */
    public static Extraction nothing() {
        return new Extraction(null, null, List.of(), null, null, 0, List.of("orderId", "customerEmail", "items", "reason"),
                false);
    }
}
