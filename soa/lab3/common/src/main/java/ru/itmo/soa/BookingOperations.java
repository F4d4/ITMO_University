package ru.itmo.soa;

import jakarta.ejb.Remote;

@Remote
public interface BookingOperations {
    CreatedTicket sell(String ticketId, String personId);
    String cancel(String personId);
}
