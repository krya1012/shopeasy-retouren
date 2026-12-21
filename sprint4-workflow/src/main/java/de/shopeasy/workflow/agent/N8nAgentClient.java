package de.shopeasy.workflow.agent;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.core.ParameterizedTypeReference;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientException;

/**
 * {@link AgentClient} over HTTP against the two n8n workflows of Sprint 5 (folder {@code sprint5-rpa-ai/n8n}):
 * {@code POST /webhook/return-extract} (AI workflow) and {@code POST /webhook/return-assess} (AI agent).
 *
 * <p>n8n already checks its own answer (patterns, enums, a guard against prompt injection). This class checks it
 * again, because the process must never rely on the text of an LLM: a score outside 0 to 1 is no score, an unknown
 * category is replaced by the one of the reason code, unknown fraud signals are dropped. Every other problem (no
 * answer, error status, an answer that is not the agreed JSON) is an {@link AgentException}.
 */
@Component
@ConditionalOnProperty(prefix = "workflow.agent", name = "mode", havingValue = "n8n")
public class N8nAgentClient implements AgentClient {

    private static final ParameterizedTypeReference<Map<String, Object>> JSON_OBJECT = new ParameterizedTypeReference<>() {
    };

    private final RestClient rest;

    public N8nAgentClient(@Qualifier("n8nClient") RestClient n8nClient) {
        this.rest = n8nClient;
    }

    @Override
    public Extraction extract(EmailMessage message) {
        Map<String, Object> request = new LinkedHashMap<>();
        request.put("emailFrom", orEmpty(message.from()));
        request.put("emailSubject", orEmpty(message.subject()));
        request.put("emailBody", orEmpty(message.body()));
        Map<String, Object> answer = post("/return-extract", request);
        if (answer.get("error") != null) {
            throw new AgentException("n8n extraction failed: " + answer.get("error"));
        }
        String reason = text(answer.get("reason"));
        return new Extraction(
                text(answer.get("orderId")),
                text(answer.get("customerEmail")),
                lines(answer.get("items")),
                reason != null && ReasonCategories.REASONS.contains(reason) ? reason : null,
                text(answer.get("reasonText")),
                unit(answer.get("confidence"), 0),
                strings(answer.get("missingFields")),
                Boolean.TRUE.equals(answer.get("injectionSuspected")));
    }

    @Override
    public Assessment assess(AssessRequest request) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("returnId", request.returnId());
        body.put("orderId", request.orderId());
        body.put("customerEmail", request.customerEmail());
        body.put("items", request.items() == null ? List.of() : request.items());
        body.put("reason", request.reason());
        body.put("reasonText", request.reasonText());
        body.put("returnValue", request.returnValue());
        body.put("mailText", request.mailText());
        Map<String, Object> answer = post("/return-assess", body);
        if (answer.get("error") != null && !answer.containsKey("fraudScore")) {
            throw new AgentException("n8n assessment failed: " + answer.get("error"));
        }
        String category = text(answer.get("reasonCategory"));
        if (category == null || !ReasonCategories.CATEGORIES.contains(category)) {
            category = ReasonCategories.of(request.reason());
        }
        List<String> signals = strings(answer.get("fraudSignals")).stream()
                .filter(ReasonCategories.SIGNALS::contains).distinct().toList();
        String explanation = text(answer.get("explanation"));
        return new Assessment(category, score(answer.get("fraudScore")), signals,
                explanation == null ? "" : explanation.substring(0, Math.min(explanation.length(), 500)));
    }

    private Map<String, Object> post(String path, Map<String, Object> body) {
        try {
            Map<String, Object> answer = rest.post().uri(path).body(body).retrieve().body(JSON_OBJECT);
            if (answer == null) {
                throw new AgentException("n8n gave an empty answer for " + path);
            }
            return answer;
        } catch (RestClientException e) {
            throw new AgentException("n8n call " + path + " failed: " + e.getMessage(), e);
        }
    }

    private static String orEmpty(String value) {
        return value == null ? "" : value;
    }

    private static String text(Object value) {
        return value == null || value.toString().isBlank() ? null : value.toString().trim();
    }

    /** A number from 0 to 1, or the default. */
    private static double unit(Object value, double fallback) {
        if (value instanceof Number n && Double.isFinite(n.doubleValue())) {
            return Math.min(1, Math.max(0, n.doubleValue()));
        }
        return fallback;
    }

    /** The fraud score: 0 to 1, otherwise no score. */
    private static Double score(Object value) {
        if (value instanceof Number n && Double.isFinite(n.doubleValue()) && n.doubleValue() >= 0 && n.doubleValue() <= 1) {
            return n.doubleValue();
        }
        return null;
    }

    private static List<String> strings(Object value) {
        List<String> out = new ArrayList<>();
        if (value instanceof List<?> list) {
            for (Object o : list) {
                if (o != null && !o.toString().isBlank()) {
                    out.add(o.toString());
                }
            }
        }
        return out;
    }

    private static List<Extraction.Line> lines(Object value) {
        List<Extraction.Line> out = new ArrayList<>();
        if (value instanceof List<?> list) {
            for (Object o : list) {
                if (o instanceof Map<?, ?> m && text(m.get("sku")) != null && m.get("quantity") instanceof Number q
                        && q.intValue() >= 1) {
                    out.add(new Extraction.Line(text(m.get("sku")), q.intValue()));
                }
            }
        }
        return out;
    }
}
