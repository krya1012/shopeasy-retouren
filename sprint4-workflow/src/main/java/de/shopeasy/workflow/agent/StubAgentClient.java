package de.shopeasy.workflow.agent;

import java.util.List;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

import de.shopeasy.workflow.workers.Simulations;

/**
 * Fixed test values instead of the AI (the Sprint 4 behaviour; the default). The reason category comes from the reason
 * code; the fraud score is 0.1, or 0.85 for {@code suspect@example.com}. For {@code ai-down@example.com} the assessment
 * "fails": no score, so the rules send the case to a person. The extraction reads nothing, so a clerk types the data of
 * an e-mail.
 */
@Component
@ConditionalOnProperty(prefix = "workflow.agent", name = "mode", havingValue = "stub", matchIfMissing = true)
public class StubAgentClient implements AgentClient {

    @Override
    public Extraction extract(EmailMessage message) {
        return Extraction.nothing();
    }

    @Override
    public Assessment assess(AssessRequest request) {
        String email = request.customerEmail() == null ? "" : request.customerEmail().toLowerCase();
        Double score;
        if (email.equals(Simulations.AI_DOWN)) {
            score = null;
        } else if (email.equals(Simulations.SUSPECT)) {
            score = Simulations.SUSPECT_SCORE;
        } else {
            score = Simulations.NORMAL_SCORE;
        }
        return new Assessment(ReasonCategories.of(request.reason()), score, List.of(), "Simulated assessment (stub)");
    }
}
