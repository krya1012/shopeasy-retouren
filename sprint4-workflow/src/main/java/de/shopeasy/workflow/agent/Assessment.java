package de.shopeasy.workflow.agent;

import java.util.List;

/**
 * Result of the assessment. {@code fraudScore} is 0 to 1, or {@code null} if there is no usable score (then the rule
 * table sends the case to a person). The score only advises: the decision is made by the rules and by people.
 */
public record Assessment(String reasonCategory, Double fraudScore, List<String> fraudSignals, String explanation) {
}
