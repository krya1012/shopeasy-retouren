package de.shopeasy.workflow.workers;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

import de.shopeasy.workflow.agent.AgentClient;
import de.shopeasy.workflow.agent.AgentException;
import de.shopeasy.workflow.agent.EmailMessage;
import de.shopeasy.workflow.agent.Extraction;
import de.shopeasy.workflow.config.WorkflowProperties;
import io.camunda.client.annotation.JobWorker;
import io.camunda.client.api.response.ActivatedJob;

/**
 * Job type {@code extract-email-return} (step "Read e-mail", {@code t_extract}): the AI workflow of Sprint 5 reads order
 * number, customer, articles and reason from the free text of the e-mail.
 *
 * <p>The worker decides with {@code extractionConfident} whether a person has to look at the result: the confidence must
 * reach {@code workflow.agent.min-confidence}, no field may be missing, and the text must not contain an instruction to
 * an AI assistant. The gateway {@code gw_ext} sends every other case to the user task {@code t_parse}, whose form is
 * prefilled with what was read (human in the loop). The same happens if n8n fails on the last attempt, and always in the
 * mode {@code stub}, where nothing is read.
 */
@Component
public class ExtractEmailReturnWorker {

    private static final Logger log = LoggerFactory.getLogger(ExtractEmailReturnWorker.class);

    private final AgentClient agent;
    private final WorkflowErrors errors;
    private final WorkflowProperties properties;

    public ExtractEmailReturnWorker(AgentClient agent, WorkflowErrors errors, WorkflowProperties properties) {
        this.agent = agent;
        this.errors = errors;
        this.properties = properties;
    }

    @JobWorker(type = "extract-email-return")
    public Map<String, Object> handle(ActivatedJob job) {
        Map<String, Object> vars = job.getVariablesAsMap();
        EmailMessage message = new EmailMessage(Vars.text(vars, "emailFrom"), Vars.text(vars, "emailSubject"),
                Vars.text(vars, "emailBody"));
        Extraction extraction;
        try {
            extraction = agent.extract(message);
        } catch (AgentException e) {
            if (job.getRetries() > 1) {
                throw errors.temporary("AI extraction failed (" + (job.getRetries() - 1) + " attempts left): "
                        + e.getMessage(), e);
            }
            log.warn("AI extraction failed on the last attempt, a clerk captures the e-mail: {}", e.getMessage());
            extraction = Extraction.nothing();
        }
        boolean confident = extraction.confidence() >= properties.agent().minConfidence()
                && extraction.missingFields().isEmpty() && !extraction.injectionSuspected();

        Map<String, Object> out = new HashMap<>();
        putIfPresent(out, "orderId", extraction.orderId());
        putIfPresent(out, "customerEmail", extraction.customerEmail());
        putIfPresent(out, "reason", extraction.reason());
        putIfPresent(out, "reasonText", extraction.reasonText());
        List<Map<String, Object>> items = extraction.items().stream()
                .map(i -> Map.<String, Object>of("sku", i.sku(), "quantity", i.quantity())).toList();
        out.put("items", items);
        out.put("extractionConfident", confident);
        out.put("extractionConfidence", extraction.confidence());
        out.put("extractionMissing", extraction.missingFields());
        out.put("extractionInjectionSuspected", extraction.injectionSuspected());
        return out;
    }

    private static void putIfPresent(Map<String, Object> out, String name, String value) {
        if (value != null) {
            out.put(name, value);
        }
    }
}
