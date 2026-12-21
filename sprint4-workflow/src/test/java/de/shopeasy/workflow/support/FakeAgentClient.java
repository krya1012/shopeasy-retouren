package de.shopeasy.workflow.support;

import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Function;

import de.shopeasy.workflow.agent.AgentClient;
import de.shopeasy.workflow.agent.AgentException;
import de.shopeasy.workflow.agent.AssessRequest;
import de.shopeasy.workflow.agent.Assessment;
import de.shopeasy.workflow.agent.EmailMessage;
import de.shopeasy.workflow.agent.Extraction;
import de.shopeasy.workflow.agent.StubAgentClient;

/**
 * An AI agent with scripted answers (or an outage) for the tests of the workers and of the whole process. Without a
 * script it behaves like the {@link StubAgentClient} (fixed values, simulation triggers by e-mail address), so the
 * Sprint 4 cases of the end-to-end test run unchanged.
 */
public class FakeAgentClient implements AgentClient {

    public volatile Extraction extraction = Extraction.nothing();
    public volatile Function<AssessRequest, Assessment> assessment = new StubAgentClient()::assess;
    /** True: both calls fail like an unreachable n8n. */
    public volatile boolean down;

    public final AtomicInteger extractCalls = new AtomicInteger();
    public final AtomicInteger assessCalls = new AtomicInteger();
    public final List<EmailMessage> messages = new CopyOnWriteArrayList<>();
    public final List<AssessRequest> requests = new CopyOnWriteArrayList<>();

    public void reset() {
        extraction = Extraction.nothing();
        assessment = new StubAgentClient()::assess;
        down = false;
        extractCalls.set(0);
        assessCalls.set(0);
        messages.clear();
        requests.clear();
    }

    @Override
    public Extraction extract(EmailMessage message) {
        extractCalls.incrementAndGet();
        messages.add(message);
        if (down) {
            throw new AgentException("n8n not reachable");
        }
        return extraction;
    }

    @Override
    public Assessment assess(AssessRequest request) {
        assessCalls.incrementAndGet();
        requests.add(request);
        if (down) {
            throw new AgentException("n8n not reachable");
        }
        return assessment.apply(request);
    }
}
