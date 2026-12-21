package de.shopeasy.workflow.agent;

import java.util.Set;

/** The vocabularies shared by the AI workflows, the stub and the workers. */
public final class ReasonCategories {

    /** The reason codes of the return store (Sprint 2 {@code ReasonCode}). */
    public static final Set<String> REASONS = Set.of("SIZE_TOO_SMALL", "SIZE_TOO_LARGE", "NOT_AS_DESCRIBED", "DEFECTIVE",
            "CHANGED_MIND", "WRONG_ITEM");

    /** The categories that the AI agent may answer. */
    public static final Set<String> CATEGORIES = Set.of("SIZE", "EXPECTATION", "QUALITY", "SHIPPING_ERROR",
            "CHANGED_MIND", "OTHER");

    /** The fraud signals that the AI agent may report. */
    public static final Set<String> SIGNALS = Set.of("SERIAL_RETURNER", "HIGH_VALUE_CHANGED_MIND",
            "REASON_TEXT_MISMATCH", "ITEM_NOT_IN_ORDER", "WARDROBING_HINT", "PROMPT_INJECTION");

    private ReasonCategories() {
    }

    /** Category from the reason code; {@code UNKNOWN} without a reason, {@code OTHER} for an unexpected code. */
    public static String of(String reasonCode) {
        if (reasonCode == null) {
            return "UNKNOWN";
        }
        return switch (reasonCode) {
            case "SIZE_TOO_SMALL", "SIZE_TOO_LARGE" -> "SIZE";
            case "NOT_AS_DESCRIBED" -> "EXPECTATION";
            case "DEFECTIVE" -> "QUALITY";
            case "WRONG_ITEM" -> "SHIPPING_ERROR";
            case "CHANGED_MIND" -> "CHANGED_MIND";
            default -> "OTHER";
        };
    }
}
