package ru.itmo.soa.booking;

import jakarta.ejb.EJB;
import jakarta.ws.rs.GET;
import jakarta.ws.rs.POST;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.PathParam;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.Response;
import ru.itmo.soa.Api;
import ru.itmo.soa.BookingOperations;

@Path("/booking")
@Produces("application/json")
public class Booking {
    @EJB BookingOperations booking;

    @GET
    @Path("/health/ready")
    public Response ready() {
        booking.ready();
        return Response.ok().build();
    }

    @POST
    @Path("/sell/vip/{ticket-id}/{person-id}")
    public Response sell(@PathParam("ticket-id") String ticketId, @PathParam("person-id") String personId) {
        return Api.created(booking.sell(ticketId, personId));
    }

    @POST
    @Path("/person/{person-id}/cancel")
    public Response cancel(@PathParam("person-id") String personId) {
        return Api.json(200, booking.cancel(personId));
    }
}
