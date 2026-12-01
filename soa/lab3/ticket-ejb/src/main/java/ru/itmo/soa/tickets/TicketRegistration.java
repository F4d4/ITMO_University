package ru.itmo.soa.tickets;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import jakarta.ejb.Schedule;
import jakarta.ejb.Singleton;
import jakarta.ejb.Startup;
import jakarta.ejb.TransactionAttribute;
import jakarta.ejb.TransactionAttributeType;
import jakarta.json.Json;
import java.io.IOException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.http.HttpResponse;
import java.util.logging.Logger;
import ru.itmo.soa.ConsulClient;

@Singleton
@Startup
@TransactionAttribute(TransactionAttributeType.NOT_SUPPORTED)
public class TicketRegistration {
    private static final Logger LOG = Logger.getLogger(TicketRegistration.class.getName());

    private final ConsulClient consul = new ConsulClient();
    private final String serviceId = System.getenv().getOrDefault("TICKET_SERVICE_ID", ConsulClient.TICKET_SERVICE);
    private String registration;
    private boolean registered;
    private boolean unavailable;

    @PostConstruct
    void start() {
        if (!serviceId.matches("[a-zA-Z0-9._-]+")) {
            throw new IllegalArgumentException("Некорректный TICKET_SERVICE_ID");
        }
        String host = System.getenv().getOrDefault("TICKET_ADVERTISE_HOST", "localhost");
        int port = Integer.parseInt(System.getenv().getOrDefault("TICKET_ADVERTISE_PORT", "8443"));
        try {
            URI check = new URI("https", null, host, port, "/tickets/health/ready", null, null);
            if (check.getHost() == null || port < 1 || port > 65535) {
                throw new IllegalArgumentException("Некорректный адрес Ticket Service для Consul");
            }
            registration = Json.createObjectBuilder()
                    .add("ID", serviceId)
                    .add("Name", ConsulClient.TICKET_SERVICE)
                    .add("Address", check.getHost())
                    .add("Port", port)
                    .add("Check", Json.createObjectBuilder()
                            .add("HTTP", check.toString())
                            .add("Interval", "3s")
                            .add("Timeout", "2s")
                            .add("DeregisterCriticalServiceAfter", "1m"))
                    .build().toString();
        } catch (URISyntaxException e) {
            throw new IllegalArgumentException("Некорректный адрес Ticket Service для Consul", e);
        }
        sync();
    }

    @Schedule(hour = "*", minute = "*", second = "*/10", persistent = false)
    public void sync() {
        try {
            if (registered) {
                HttpResponse<String> result = consul.send("GET", "/v1/agent/service/" + serviceId, null);
                if (result.statusCode() == 404) {
                    registered = false;
                } else {
                    requireSuccess(result);
                }
            }
            if (!registered) {
                requireSuccess(consul.send("PUT", "/v1/agent/service/register", registration));
                registered = true;
                LOG.info("Ticket Service зарегистрирован в Consul: " + serviceId);
            }
            unavailable = false;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (IOException e) {
            if (!unavailable) {
                LOG.warning("Не удалось обновить регистрацию Ticket Service в Consul: " + e.getMessage());
                unavailable = true;
            }
        }
    }

    @PreDestroy
    void stop() {
        if (!registered) {
            return;
        }
        try {
            requireSuccess(consul.send("PUT", "/v1/agent/service/deregister/" + serviceId, null));
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (IOException e) {
            LOG.warning("Не удалось снять регистрацию Ticket Service в Consul: " + e.getMessage());
        }
    }

    private static void requireSuccess(HttpResponse<String> response) throws IOException {
        if (response.statusCode() < 200 || response.statusCode() >= 300) {
            throw new IOException("Consul вернул HTTP " + response.statusCode());
        }
    }
}
