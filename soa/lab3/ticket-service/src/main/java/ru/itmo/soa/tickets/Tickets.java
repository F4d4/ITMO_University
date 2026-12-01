package ru.itmo.soa.tickets;

import jakarta.ejb.EJB;
import jakarta.ws.rs.*;
import jakarta.ws.rs.core.*;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import ru.itmo.soa.Api;
import ru.itmo.soa.TicketOperations;

@Path("/") @Produces("application/json")
public class Tickets {
    @EJB TicketOperations tickets;

    @GET @Path("/health/ready")
    public Response ready() {
        tickets.ready();
        return Response.ok().build();
    }

    @GET public Response list(@Context UriInfo uri) {
        Map<String, List<String>> query = new LinkedHashMap<>();
        uri.getQueryParameters().forEach((name, values) -> query.put(name, new ArrayList<>(values)));
        return Api.json(200, tickets.list(query));
    }
    @POST public Response create(String body, @HeaderParam("Content-Type") String type) {
        return Api.created(tickets.create(body, type));
    }
    @GET @Path("/{id}") public Response get(@PathParam("id") String id) {
        return Api.json(200, tickets.get(id));
    }
    @PUT @Path("/{id}") public Response update(@PathParam("id") String raw, String body, @HeaderParam("Content-Type") String type) {
        return Api.json(200, tickets.update(raw, body, type));
    }
    @DELETE @Path("/{id}") public Response delete(@PathParam("id") String id) {
        tickets.delete(id);
        return Response.noContent().build();
    }
    @DELETE @Path("/price/{price}") public Response deletePrice(@PathParam("price") String price) {
        return Api.json(200, tickets.deletePrice(price));
    }
    @GET @Path("/price/average") public Response average() {
        return Api.json(200, tickets.average());
    }
    @GET @Path("/comment/min") public Response minimum() {
        return Api.json(200, tickets.minimum());
    }
}
