package ru.itmo.soa.tickets;

import jakarta.ejb.Stateless;
import jakarta.ejb.TransactionAttribute;
import jakarta.ejb.TransactionAttributeType;
import jakarta.inject.Inject;
import jakarta.json.Json;
import jakarta.json.JsonObject;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import ru.itmo.soa.Api;
import ru.itmo.soa.CreatedTicket;
import ru.itmo.soa.Fault;
import ru.itmo.soa.TicketOperations;
import ru.itmo.soa.Validation;

@Stateless
@TransactionAttribute(TransactionAttributeType.NOT_SUPPORTED)
public class TicketBean implements TicketOperations {
    @Inject TicketStore store;

    @Override public void ready() {
        store.checkDatabase();
    }

    @Override public String list(Map<String, List<String>> query) {
        return Selection.page(store.all(), query).toString();
    }

    @Override public CreatedTicket create(String body, String contentType) {
        Api.contentType(contentType);
        JsonObject ticket = store.create(Validation.ticket(Api.object(body)));
        return new CreatedTicket("/tickets/" + ticket.getInt("id"), ticket.toString());
    }

    @Override public String get(String id) {
        return store.get(Api.positiveId(id, "id")).toString();
    }

    @Override public String update(String rawId, String body, String contentType) {
        Api.contentType(contentType);
        int id = Api.positiveId(rawId, "id");
        JsonObject expected = store.get(id);
        JsonObject input = Validation.ticket(Api.object(body));
        return store.update(id, expected, input).toString();
    }

    @Override public void delete(String id) {
        store.delete(Api.positiveId(id, "id"));
    }

    @Override public String deletePrice(String price) {
        return store.deletePrice(Api.price(price)).toString();
    }

    @Override public String average() {
        List<JsonObject> all = store.all();
        double average = all.stream().mapToDouble(ticket -> ticket.getJsonNumber("price").doubleValue())
                .average().orElse(0);
        return Json.createObjectBuilder().add("average", average).add("count", all.size()).build().toString();
    }

    @Override public String minimum() {
        return store.all().stream().filter(ticket -> !ticket.isNull("comment"))
                .min(Comparator.comparing(ticket -> ticket.getString("comment")))
                .orElseThrow(() -> new Fault(404, "В коллекции нет билетов с ненулевым полем comment"))
                .toString();
    }
}
