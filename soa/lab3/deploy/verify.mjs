import assert from 'node:assert/strict';
import { randomBytes, randomInt } from 'node:crypto';

const ticketUrl = new URL(process.env.TICKET_API_URL ?? 'https://localhost:28256');
const bookingUrl = new URL(process.env.BOOKING_API_URL ?? 'https://localhost:29256');
const publicTicketUrl = new URL(process.env.TICKET_PUBLIC_URL ?? ticketUrl);
const name = `soa-verify-${randomBytes(8).toString('hex')}`;
const personId = randomInt(1_000_000_000, 2_000_000_000);
const price = randomInt(500_000, 800_000);
const input = {
    name,
    coordinates: { x: -7, y: 1.5 },
    price,
    comment: 'проверка',
    type: 'USUAL',
    venue: { name, capacity: 63, type: 'CINEMA' },
    personId: null
};
let checked = 0;
const created = new Set();

async function request(base, path, status, method = 'GET', body, contentType = 'application/json') {
    const response = await fetch(new URL(path, base), {
        method,
        headers: body === undefined ? undefined : { 'Content-Type': contentType },
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: AbortSignal.timeout(25_000)
    });
    const text = await response.text();
    assert.equal(response.status, status, `${method} ${path}: ${text}`);
    assert.equal(response.headers.get('cache-control'), 'no-store');
    const data = text && response.headers.get('content-type')?.includes('application/json')
        ? JSON.parse(text) : text;
    checked++;
    return { data, location: response.headers.get('location') };
}

try {
    assert.match((await request(ticketUrl, '/', 200)).data, /<html/i);
    await request(ticketUrl, '/app.js', 200);
    await request(ticketUrl, '/style.css', 200);
    await request(ticketUrl, '/tickets/health/ready', 200);
    await request(bookingUrl, '/booking/health/ready', 200);
    assert.equal((await request(ticketUrl, '/tickets?page=1&page=2', 400)).data.path, '/tickets');
    await request(ticketUrl, '/tickets', 415, 'POST', {}, 'text/plain');
    assert.equal((await request(ticketUrl, '/tickets', 422, 'POST', {})).data.violations[0].field, 'name');
    assert.equal((await request(ticketUrl, `/tickets?personId=${personId}&size=1`, 200)).data.totalElements, 0,
        'Test person already has bookings');
    assert.equal((await request(ticketUrl, `/tickets?price=${price * 2}&size=1`, 200)).data.totalElements, 0,
        'Test price already exists');

    const original = await request(ticketUrl, '/tickets', 201, 'POST', input);
    const id = original.data.id;
    created.add(id);
    assert.ok(original.location);
    assert.equal(new URL(original.location, ticketUrl).pathname, `/tickets/${id}`);
    assert.deepEqual((await request(ticketUrl, `/tickets/${id}`, 200)).data, original.data);
    const changed = await request(ticketUrl, `/tickets/${id}`, 200, 'PUT', { ...input, comment: 'обновлено' });
    assert.equal(changed.data.creationDate, original.data.creationDate);
    assert.equal(changed.data.venue.id, original.data.venue.id);
    const page = await request(ticketUrl, `/tickets?nameContains=${name.toUpperCase()}&sort=-price&size=1&page=1`, 200);
    assert.equal(page.data.items[0].id, id);
    assert.ok(Number.isFinite((await request(ticketUrl, '/tickets/price/average', 200)).data.average));
    assert.equal(typeof (await request(ticketUrl, '/tickets/comment/min', 200)).data.comment, 'string');

    await request(bookingUrl, '/booking/person/0/cancel', 400, 'POST');
    const vip = await request(ticketUrl, `/client-api/booking/sell/vip/${id}/${personId}`, 201, 'POST');
    const vipId = vip.data.id;
    created.add(vipId);
    assert.equal(vip.data.type, 'VIP');
    assert.equal(vip.data.price, price * 2);
    assert.equal(vip.location, new URL(`/tickets/${vipId}`, publicTicketUrl).href);
    await request(ticketUrl, `/tickets/${vipId}`, 409, 'DELETE');
    const cancel = await request(bookingUrl, `/booking/person/${personId}/cancel`, 200, 'POST');
    assert.deepEqual(cancel.data, { personId, cancelledCount: 1, cancelledTicketIds: [vipId] });
    assert.equal((await request(ticketUrl, `/tickets/${vipId}`, 200)).data.personId, null);
    assert.equal((await request(ticketUrl, `/tickets/price/${price * 2}`, 200, 'DELETE')).data.id, vipId);
    created.delete(vipId);
    await request(ticketUrl, `/tickets/${id}`, 204, 'DELETE');
    created.delete(id);
    await request(bookingUrl, `/booking/sell/vip/${id}/${personId}`, 404, 'POST');
    console.log(`${checked} HTTPS requests passed`);

    if (process.argv.includes('--load')) {
        const path = `/booking/person/${personId}/cancel`;
        await Promise.all(Array.from({ length: 60 }, async () => {
            const result = await request(bookingUrl, path, 200, 'POST');
            assert.equal(result.data.cancelledCount, 0);
        }));
        console.log('60 concurrent requests passed');
    }
} finally {
    for (const id of created) {
        try {
            const { data: ticket } = await request(ticketUrl, `/tickets/${id}`, 200);
            if (ticket.personId !== null) {
                const { id: ticketId, creationDate, venue: { id: venueId, ...venue }, ...fields } = ticket;
                await request(ticketUrl, `/tickets/${id}`, 200, 'PUT', { ...fields, venue, personId: null });
            }
            await request(ticketUrl, `/tickets/${id}`, 204, 'DELETE');
        } catch (error) {
            console.error(`Could not remove test ticket ${id}: ${error.message}`);
            process.exitCode = 1;
        }
    }
}
