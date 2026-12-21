package de.shopeasy.workflow.workers;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

import org.junit.jupiter.api.Test;

import de.shopeasy.workflow.agent.Extraction;
import de.shopeasy.workflow.agent.StubAgentClient;
import de.shopeasy.workflow.support.FakeAgentClient;
import de.shopeasy.workflow.support.Fixtures;
import io.camunda.client.exception.JobError;

/** Tests the worker {@code extract-email-return}: when does a clerk have to look at the e-mail? */
class ExtractEmailReturnWorkerTest {

    private final FakeAgentClient agent = new FakeAgentClient();
    private final ExtractEmailReturnWorker worker =
            new ExtractEmailReturnWorker(agent, Fixtures.errors(), Fixtures.properties());

    private static Map<String, Object> vars() {
        Map<String, Object> vars = new HashMap<>();
        vars.put("emailFrom", "j.mueller@example.com");
        vars.put("emailSubject", "Retoure");
        vars.put("emailBody", "Der Blazer SH-BLZ-042-M aus ORD-2026-119001 ist zu klein.");
        return vars;
    }

    private static Extraction reading(double confidence, List<String> missing, boolean injection) {
        return new Extraction("ORD-2026-119001", "j.mueller@example.com",
                List.of(new Extraction.Line("SH-BLZ-042-M", 1)), "SIZE_TOO_SMALL", "zu klein", confidence, missing,
                injection);
    }

    @Test
    void aConfidentCompleteReadingGoesOnWithoutAClerk() {
        agent.extraction = reading(0.95, List.of(), false);

        Map<String, Object> out = worker.handle(Fixtures.job(vars(), 3));

        assertThat(out).containsEntry("extractionConfident", true).containsEntry("orderId", "ORD-2026-119001")
                .containsEntry("customerEmail", "j.mueller@example.com").containsEntry("reason", "SIZE_TOO_SMALL")
                .containsEntry("reasonText", "zu klein").containsEntry("extractionConfidence", 0.95)
                .containsEntry("extractionMissing", List.of())
                .containsEntry("items", List.of(Map.of("sku", "SH-BLZ-042-M", "quantity", 1)));
        assertThat(agent.messages).singleElement().satisfies(m -> {
            assertThat(m.from()).isEqualTo("j.mueller@example.com");
            assertThat(m.subject()).isEqualTo("Retoure");
            assertThat(m.body()).contains("SH-BLZ-042-M");
        });
    }

    @Test
    void theLimitOfTheConfidenceIsIncluded() {
        agent.extraction = reading(0.8, List.of(), false);

        assertThat(worker.handle(Fixtures.job(vars(), 3))).containsEntry("extractionConfident", true);
    }

    @Test
    void aWeakReadingGoesToAClerkWithTheValuesPrefilled() {
        agent.extraction = reading(0.79, List.of(), false);

        Map<String, Object> out = worker.handle(Fixtures.job(vars(), 3));

        assertThat(out).containsEntry("extractionConfident", false).containsEntry("orderId", "ORD-2026-119001");
    }

    @Test
    void aMissingFieldGoesToAClerk() {
        agent.extraction = new Extraction(null, "j.mueller@example.com", List.of(), "SIZE_TOO_LARGE", "zu groß", 0.5,
                List.of("orderId", "items"), false);

        Map<String, Object> out = worker.handle(Fixtures.job(vars(), 3));

        assertThat(out).containsEntry("extractionConfident", false).doesNotContainKey("orderId")
                .containsEntry("items", List.of()).containsEntry("extractionMissing", List.of("orderId", "items"));
    }

    @Test
    void anInstructionToAnAiAssistantGoesToAClerkEvenIfTheReadingIsConfident() {
        agent.extraction = reading(1.0, List.of(), true);

        assertThat(worker.handle(Fixtures.job(vars(), 3))).containsEntry("extractionConfident", false)
                .containsEntry("extractionInjectionSuspected", true);
    }

    @Test
    void anOutageIsRetriedWhileAttemptsAreLeft() {
        agent.down = true;

        assertThatThrownBy(() -> worker.handle(Fixtures.job(vars(), 3))).isInstanceOf(JobError.class);
        assertThatThrownBy(() -> worker.handle(Fixtures.job(vars(), 2))).isInstanceOf(JobError.class);
        assertThat(agent.extractCalls).hasValue(2);
    }

    @Test
    void onTheLastAttemptAClerkTakesOver() {
        agent.down = true;

        Map<String, Object> out = worker.handle(Fixtures.job(vars(), 1));

        assertThat(out).containsEntry("extractionConfident", false).containsEntry("items", List.of())
                .doesNotContainKeys("orderId", "customerEmail", "reason");
    }

    @Test
    void theStubReadsNothingSoAClerkTypesTheData() {
        ExtractEmailReturnWorker stubbed =
                new ExtractEmailReturnWorker(new StubAgentClient(), Fixtures.errors(), Fixtures.properties());

        Map<String, Object> out = stubbed.handle(Fixtures.job(vars(), 3));

        assertThat(out).containsEntry("extractionConfident", false).containsEntry("extractionConfidence", 0.0)
                .doesNotContainKey("orderId");
    }
}
