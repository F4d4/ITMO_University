package ru.itmo.soa;

import java.io.Serializable;

public final class CreatedTicket implements Serializable {
    private static final long serialVersionUID = 1L;

    private final String location;
    private final String body;

    public CreatedTicket(String location, String body) {
        this.location = location;
        this.body = body;
    }

    public String location() {
        return location;
    }

    public String body() {
        return body;
    }
}
