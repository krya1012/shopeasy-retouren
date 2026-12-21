package de.shopeasy.workflow.workers;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

import org.junit.jupiter.api.Test;

import de.shopeasy.workflow.agent.Assessment;
import de.shopeasy.workflow.support.FakeAgentClient;
import de.shopeasy.workflow.support.Fixtures;
import io.camunda.client.exception.JobError;

/** Tests the worker {@code assess-return} with a scripted AI agent (the stub cases are in SimulatedWorkersTest). */
class AssessReturnWorkerTest {

    private final FakeAgentClient agent = new FakeAgentClient();
    private final AssessReturnWorker worker = new AssessReturnWorker(agent, Fixtures.errors());

    private static Map<String, Object> vars() {
        Map<String, Object> vars = new HashMap<>();
        vars.put("returnId", "RET-1");
        vars.put("orderId", "ORD-2026-119005");
        vars.put("customerEmail", "serial.returner@example.com");
        vars.put("items", List.of(Map.of("sku", "SH-DRS-033-M", "quantity", 1)));
        vars.put("reason", "CHANGED_MIND");
        vars.put("reasonText", "Gefällt mir nicht");
        vars.put("returnValue", 249.0);
        vars.put("emailBody", "the whole mail");
        return vars;
    }

    @Test
    void theCaseGoesToTheAgentAndTheAnswerBecomesVariables() {
        agent.assessment = r -> new Assessment("CHANGED_MIND", 0.8, List.of("SERIAL_RETURNER", "HIGH_VALUE_CHANGED_MIND"),
                "4 returns in 60 days");

        Map<String, Object> out = worker.handle(Fixtures.job(vars(), 3));

        assertThat(out).containsEntry("reasonCategory", "CHANGED_MIND").containsEntry("fraudScore", 0.8)
                .containsEntry("fraudSignals", List.of("SERIAL_RETURNER", "HIGH_VALUE_CHANGED_MIND"))
                .containsEntry("fraudSignalsText", "SERIAL_RETURNER, HIGH_VALUE_CHANGED_MIND")
                .containsEntry("aiExplanation", "4 returns in 60 days");
        assertThat(agent.requests).singleElement().satisfies(r -> {
            assertThat(r.returnId()).isEqualTo("RET-1");
            assertThat(r.customerEmail()).isEqualTo("serial.returner@example.com");
            assertThat(r.reason()).isEqualTo("CHANGED_MIND");
            assertThat(r.returnValue()).isEqualTo(249.0);
            assertThat(r.mailText()).isEqualTo("the whole mail");
            assertThat(r.items()).hasSize(1);
        });
    }

    @Test
    void aReturnWithoutMailHasNoMailText() {
        Map<String, Object> vars = vars();
        vars.remove("emailBody");

        worker.handle(Fixtures.job(vars, 3));

        assertThat(agent.requests).singleElement().satisfies(r -> assertThat(r.mailText()).isNull());
    }

    @Test
    void anOutageIsRetriedWhileAttemptsAreLeft() {
        agent.down = true;

        assertThatThrownBy(() -> worker.handle(Fixtures.job(vars(), 3))).isInstanceOf(JobError.class);
        assertThatThrownBy(() -> worker.handle(Fixtures.job(vars(), 2))).isInstanceOf(JobError.class);
        assertThat(agent.assessCalls).hasValue(2);
    }

    @Test
    void onTheLastAttemptTheCaseGoesToAPersonWithoutScore() {
        agent.down = true;

        Map<String, Object> out = worker.handle(Fixtures.job(vars(), 1));

        assertThat(out).containsKey("fraudScore").containsEntry("fraudScore", null)
                .containsEntry("reasonCategory", "CHANGED_MIND").containsEntry("fraudSignals", List.of());
        assertThat((String) out.get("aiExplanation")).startsWith("AI assessment not available");
    }
}
