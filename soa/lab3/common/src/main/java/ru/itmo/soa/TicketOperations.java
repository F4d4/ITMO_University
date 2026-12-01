package ru.itmo.soa;

import jakarta.ejb.Remote;
import java.util.List;
import java.util.Map;

@Remote
public interface TicketOperations {
    void ready();
    String list(Map<String, List<String>> query);
    CreatedTicket create(String body, String contentType);
    String get(String id);
    String update(String id, String body, String contentType);
    void delete(String id);
    String deletePrice(String price);
    String average();
    String minimum();
}
