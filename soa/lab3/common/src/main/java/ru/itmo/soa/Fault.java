package ru.itmo.soa;

import jakarta.ejb.ApplicationException;

@ApplicationException
public class Fault extends RuntimeException {
    private static final long serialVersionUID = 1L;

    public final int status;
    public final String violations;
    public Fault(int status, String message) { this(status, message, null); }
    public Fault(int status, String message, String violations) {
        super(message);
        this.status = status;
        this.violations = violations;
    }
}
