package ru.itmo.soa;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;

public final class ConsulClient {
    public static final String TICKET_SERVICE = "ticket-service";

    private final URI agent = URI.create(System.getenv().getOrDefault("CONSUL_HTTP_ADDR", "http://127.0.0.1:8500"));
    private final String token = System.getenv("CONSUL_HTTP_TOKEN");
    private final HttpClient client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(2)).build();

    public HttpResponse<String> send(String method, String path, String json) throws IOException, InterruptedException {
        HttpRequest.Builder request = HttpRequest.newBuilder(agent.resolve(path))
                .timeout(Duration.ofSeconds(3)).header("Accept", "application/json");
        if (token != null && !token.isBlank()) {
            request.header("X-Consul-Token", token);
        }
        if (json != null) {
            request.header("Content-Type", "application/json");
        }
        request.method(method, json == null ? HttpRequest.BodyPublishers.noBody() : HttpRequest.BodyPublishers.ofString(json));
        return client.send(request.build(), HttpResponse.BodyHandlers.ofString());
    }
}
