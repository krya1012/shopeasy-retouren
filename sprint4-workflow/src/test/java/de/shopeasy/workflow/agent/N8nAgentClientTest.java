package de.shopeasy.workflow.agent;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.jsonPath;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.method;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.requestTo;
import static org.springframework.test.web.client.response.MockRestResponseCreators.withException;
import static org.springframework.test.web.client.response.MockRestResponseCreators.withServerError;
import static org.springframework.test.web.client.response.MockRestResponseCreators.withSuccess;

import java.io.IOException;
import java.util.List;
import java.util.Map;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpMethod;
import org.springframework.http.MediaType;
import org.springframework.test.web.client.MockRestServiceServer;
import org.springframework.web.client.RestClient;

/** Tests the calls to the n8n webhooks and the second check of the answers with a fake server (no network). */
class N8nAgentClientTest {

    private static final String EXTRACT_ANSWER = """
            {"orderId":"ORD-2026-119001","customerEmail":"j.mueller@example.com",
             "items":[{"sku":"SH-BLZ-042-M","quantity":1}],"reason":"SIZE_TOO_SMALL",
             "reasonText":"Blazer deutlich zu klein","confidence":0.95,"missingFields":[],"injectionSuspected":false}
            """;

    private MockRestServiceServer server;
    private N8nAgentClient client;

    @BeforeEach
    void setUp() {
        RestClient.Builder builder = RestClient.builder().baseUrl("http://n8n/webhook");
        server = MockRestServiceServer.bindTo(builder).build();
        client = new N8nAgentClient(builder.build());
    }

    private static AssessRequest request() {
        return new AssessRequest("RET-1", "ORD-2026-119005", "serial.returner@example.com",
                List.of(Map.of("sku", "SH-DRS-033-M", "quantity", 1)), "CHANGED_MIND", "Gefällt mir nicht", 249.0,
                "Mail text");
    }

    // ---- extract

    @Test
    void extractSendsTheMailAndReadsTheAnswer() {
        server.expect(requestTo("http://n8n/webhook/return-extract")).andExpect(method(HttpMethod.POST))
                .andExpect(jsonPath("$.emailFrom").value("j.mueller@example.com"))
                .andExpect(jsonPath("$.emailSubject").value("Retoure"))
                .andExpect(jsonPath("$.emailBody").value("Der Blazer ist zu klein"))
                .andRespond(withSuccess(EXTRACT_ANSWER, MediaType.APPLICATION_JSON));

        Extraction e = client.extract(new EmailMessage("j.mueller@example.com", "Retoure", "Der Blazer ist zu klein"));

        assertThat(e.orderId()).isEqualTo("ORD-2026-119001");
        assertThat(e.customerEmail()).isEqualTo("j.mueller@example.com");
        assertThat(e.items()).containsExactly(new Extraction.Line("SH-BLZ-042-M", 1));
        assertThat(e.reason()).isEqualTo("SIZE_TOO_SMALL");
        assertThat(e.confidence()).isEqualTo(0.95);
        assertThat(e.missingFields()).isEmpty();
        assertThat(e.injectionSuspected()).isFalse();
        server.verify();
    }

    @Test
    void extractMissingMailPartsAreSentAsEmptyText() {
        server.expect(requestTo("http://n8n/webhook/return-extract")).andExpect(jsonPath("$.emailSubject").value(""))
                .andRespond(withSuccess(EXTRACT_ANSWER, MediaType.APPLICATION_JSON));

        client.extract(new EmailMessage("a@b.de", null, "text"));

        server.verify();
    }

    @Test
    void extractDropsWhatIsNotUsable() {
        server.expect(requestTo("http://n8n/webhook/return-extract")).andRespond(withSuccess("""
                {"orderId":"","customerEmail":"x@y.de","items":[{"sku":"","quantity":1},{"sku":"SH-A","quantity":0},
                 {"sku":"SH-OK","quantity":2},"junk"],"reason":"TOO_EXPENSIVE","reasonText":" ","confidence":7,
                 "missingFields":["orderId","reason"],"injectionSuspected":true}
                """, MediaType.APPLICATION_JSON));

        Extraction e = client.extract(new EmailMessage("x@y.de", "s", "b"));

        assertThat(e.orderId()).isNull();
        assertThat(e.reason()).isNull();
        assertThat(e.reasonText()).isNull();
        assertThat(e.items()).containsExactly(new Extraction.Line("SH-OK", 2));
        assertThat(e.confidence()).isEqualTo(1.0);
        assertThat(e.missingFields()).containsExactly("orderId", "reason");
        assertThat(e.injectionSuspected()).isTrue();
    }

    @Test
    void extractErrorAnswerIsAnAgentException() {
        server.expect(requestTo("http://n8n/webhook/return-extract")).andRespond(
                withSuccess("{\"error\":\"llm_failed\"}", MediaType.APPLICATION_JSON));

        assertThatThrownBy(() -> client.extract(new EmailMessage("a@b.de", "s", "b")))
                .isInstanceOf(AgentException.class).hasMessageContaining("llm_failed");
    }

    @Test
    void serverErrorIsAnAgentException() {
        server.expect(requestTo("http://n8n/webhook/return-extract")).andRespond(withServerError());

        assertThatThrownBy(() -> client.extract(new EmailMessage("a@b.de", "s", "b")))
                .isInstanceOf(AgentException.class).hasMessageContaining("/return-extract");
    }

    @Test
    void noAnswerIsAnAgentException() {
        server.expect(requestTo("http://n8n/webhook/return-extract"))
                .andRespond(withException(new IOException("Connection refused")));

        assertThatThrownBy(() -> client.extract(new EmailMessage("a@b.de", "s", "b")))
                .isInstanceOf(AgentException.class).hasMessageContaining("Connection refused");
    }

    @Test
    void anAnswerThatIsNotJsonIsAnAgentException() {
        server.expect(requestTo("http://n8n/webhook/return-extract"))
                .andRespond(withSuccess("this is not json", MediaType.APPLICATION_JSON));

        assertThatThrownBy(() -> client.extract(new EmailMessage("a@b.de", "s", "b")))
                .isInstanceOf(AgentException.class);
    }

    // ---- assess

    @Test
    void assessSendsTheCaseAndReadsTheAnswer() {
        server.expect(requestTo("http://n8n/webhook/return-assess")).andExpect(method(HttpMethod.POST))
                .andExpect(jsonPath("$.returnId").value("RET-1"))
                .andExpect(jsonPath("$.customerEmail").value("serial.returner@example.com"))
                .andExpect(jsonPath("$.items[0].sku").value("SH-DRS-033-M"))
                .andExpect(jsonPath("$.returnValue").value(249.0))
                .andExpect(jsonPath("$.mailText").value("Mail text"))
                .andRespond(withSuccess("""
                        {"reasonCategory":"CHANGED_MIND","fraudScore":0.8,
                         "fraudSignals":["SERIAL_RETURNER","HIGH_VALUE_CHANGED_MIND"],
                         "explanation":"4 returns in 60 days","error":null}
                        """, MediaType.APPLICATION_JSON));

        Assessment a = client.assess(request());

        assertThat(a.reasonCategory()).isEqualTo("CHANGED_MIND");
        assertThat(a.fraudScore()).isEqualTo(0.8);
        assertThat(a.fraudSignals()).containsExactly("SERIAL_RETURNER", "HIGH_VALUE_CHANGED_MIND");
        assertThat(a.explanation()).isEqualTo("4 returns in 60 days");
        server.verify();
    }

    @Test
    void aScoreOutsideZeroToOneIsNoScore() {
        for (String score : List.of("1.7", "-0.1", "\"high\"", "null")) {
            server.reset();
            server.expect(requestTo("http://n8n/webhook/return-assess")).andRespond(withSuccess(
                    "{\"reasonCategory\":\"SIZE\",\"fraudScore\":" + score + ",\"fraudSignals\":[],\"explanation\":\"\"}",
                    MediaType.APPLICATION_JSON));

            assertThat(client.assess(request()).fraudScore()).as("score %s", score).isNull();
        }
    }

    @Test
    void anUnknownCategoryIsReplacedByTheCategoryOfTheReasonCode() {
        server.expect(requestTo("http://n8n/webhook/return-assess")).andRespond(withSuccess("""
                {"reasonCategory":"VERY_SUSPICIOUS","fraudScore":0.2,"fraudSignals":["MAGIC","SERIAL_RETURNER",
                 "SERIAL_RETURNER"],"explanation":"x"}
                """, MediaType.APPLICATION_JSON));

        Assessment a = client.assess(request());

        assertThat(a.reasonCategory()).isEqualTo("CHANGED_MIND");
        assertThat(a.fraudSignals()).containsExactly("SERIAL_RETURNER");
    }

    @Test
    void assessAnswerWithAnErrorAndNoScoreFieldIsAnAgentException() {
        server.expect(requestTo("http://n8n/webhook/return-assess")).andRespond(
                withSuccess("{\"error\":\"llm_failed\"}", MediaType.APPLICATION_JSON));

        assertThatThrownBy(() -> client.assess(request())).isInstanceOf(AgentException.class);
    }

    @Test
    void anAnswerWithAnErrorAndAnEmptyScoreIsAnAnswerWithoutScore() {
        // the guard of n8n answers "invalid_score" with fraudScore null: no retry, the rules send the case to a person
        server.expect(requestTo("http://n8n/webhook/return-assess")).andRespond(withSuccess(
                "{\"reasonCategory\":\"SIZE\",\"fraudScore\":null,\"fraudSignals\":[],\"explanation\":\"\",\"error\":\"invalid_score\"}",
                MediaType.APPLICATION_JSON));

        assertThat(client.assess(request()).fraudScore()).isNull();
    }

    @Test
    void assessServerErrorIsAnAgentException() {
        server.expect(requestTo("http://n8n/webhook/return-assess")).andRespond(withServerError());

        assertThatThrownBy(() -> client.assess(request())).isInstanceOf(AgentException.class);
    }
}
