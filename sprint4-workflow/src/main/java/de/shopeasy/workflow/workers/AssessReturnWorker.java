package de.shopeasy.workflow.workers;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

import de.shopeasy.workflow.agent.AgentClient;
import de.shopeasy.workflow.agent.AgentException;
import de.shopeasy.workflow.agent.AssessRequest;
import de.shopeasy.workflow.agent.Assessment;
import de.shopeasy.workflow.agent.ReasonCategories;
import io.camunda.client.annotation.JobWorker;
import io.camunda.client.api.response.ActivatedJob;

/**
 * Job type {@code assess-return} (step "Classify reason and compute fraud score", {@code t_ai}).
 *
 * <p>Asks the {@link AgentClient}: in the mode {@code n8n} the AI agent of Sprint 5 (it reads the earlier returns of the
 * customer and the order with its tools), in the mode {@code stub} fixed test values (Sprint 4). The score only
 * advises; the rule table {@code registration-check} and people decide.
 *
 * <p>If the agent fails, the job is tried again while retries are left. On the last attempt the worker completes with
 * {@code fraudScore = null} (no score) and the category of the reason code: the rules then send the case to a person,
 * so an AI outage never blocks the process and never decides without a score.
 */
@Component
public class AssessReturnWorker {

    private static final Logger log = LoggerFactory.getLogger(AssessReturnWorker.class);

    private final AgentClient agent;
    private final WorkflowErrors errors;

    public AssessReturnWorker(AgentClient agent, WorkflowErrors errors) {
        this.agent = agent;
        this.errors = errors;
    }

    @JobWorker(type = "assess-return")
    public Map<String, Object> handle(ActivatedJob job) {
        Map<String, Object> vars = job.getVariablesAsMap();
        String reason = Vars.text(vars, "reason");
        AssessRequest request = new AssessRequest(Vars.text(vars, "returnId"), Vars.text(vars, "orderId"),
                Vars.text(vars, "customerEmail"), Vars.objects(vars, "items"), reason, Vars.text(vars, "reasonText"),
                vars.get("returnValue") instanceof Number n ? n.doubleValue() : null, Vars.text(vars, "emailBody"));
        Assessment assessment;
        try {
            assessment = agent.assess(request);
        } catch (AgentException e) {
            if (job.getRetries() > 1) {
                throw errors.temporary("AI assessment failed (" + (job.getRetries() - 1) + " attempts left): "
                        + e.getMessage(), e);
            }
            log.warn("AI assessment failed on the last attempt, the case goes to a person: {}", e.getMessage());
            assessment = new Assessment(ReasonCategories.of(reason), null, List.of(),
                    "AI assessment not available: " + e.getMessage());
        }
        Map<String, Object> out = new HashMap<>();
        out.put("reasonCategory", assessment.reasonCategory());
        out.put("fraudScore", assessment.fraudScore());
        out.put("fraudSignals", assessment.fraudSignals());
        out.put("fraudSignalsText", String.join(", ", assessment.fraudSignals()));
        out.put("aiExplanation", assessment.explanation());
        return out;
    }
}
