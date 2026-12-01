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

async function request(base, path, status, method = 'GET', body, contentType = 'application/json', options = {}) {
    const response = await fetch(new URL(path, base), {
        method,
        headers: body === undefined ? undefined : { 'Content-Type': contentType },
        body: body === undefined || options.raw ? body : JSON.stringify(body),
        signal: AbortSignal.timeout(25_000)
    });
    const text = await response.text();
    const expected = Array.isArray(status) ? status : [status];
    assert.ok(expected.includes(response.status), `${method} ${path}: expected ${expected}, got ${response.status} ${text}`);
    assert.equal(response.headers.get('cache-control'), 'no-store');
    const data = text && response.headers.get('content-type')?.includes('application/json')
        ? JSON.parse(text) : text;
    checked++;
    return { data, location: response.headers.get('location'), status: response.status };
}

function assertError(result, path) {
    assert.equal(result.data.status, result.status);
    assert.equal(result.data.path, path.split('?')[0]);
    assert.match(result.data.timestamp, /^\d{2}\.\d{2}\.\d{4} \d{2}:\d{2}:\d{2}$/);
    assert.ok(result.data.error);
    assert.ok(result.data.message);
}

function list(params = {}) {
    const query = new URLSearchParams(params);
    return request(ticketUrl, `/tickets?${query}`, 200);
}

async function create(body) {
    const result = await request(ticketUrl, '/tickets', 201, 'POST', body);
    created.add(result.data.id);
    return result;
}

async function remove(id) {
    await request(ticketUrl, `/tickets/${id}`, 204, 'DELETE');
    created.delete(id);
}

async function edgeCases() {
    const initial = (await list()).data;
    if (initial.totalElements === 0) {
        assert.deepEqual(initial, { items: [], page: 1, size: 20, totalElements: 0, totalPages: 0 });
        assert.deepEqual((await request(ticketUrl, '/tickets/price/average', 200)).data, { average: 0, count: 0 });
        assertError(await request(ticketUrl, '/tickets/comment/min', 404), '/tickets/comment/min');
    }

    for (const query of [
        'page=0', 'page=2147483648', 'size=0', 'size=101', 'sort=price,', 'sort=unknown',
        'unknown=1', 'typeContains=VIP', 'type=none', 'venueType=none', 'personId=0',
        'coordinateY=NaN', 'coordinateY=0x1p0', 'creationDate=31.02.2026%2000:00:00',
        'priceFrom=0', 'venueCapacityTo=-1', 'nameContains='
    ]) {
        assertError(await request(ticketUrl, `/tickets?${query}`, 400), '/tickets');
    }
    for (const id of ['0', '-1', '2147483648', 'abc']) {
        for (const method of ['GET', 'PUT', 'DELETE']) {
            const path = `/tickets/${id}`;
            assertError(await request(ticketUrl, path, 400, method, method === 'PUT' ? input : undefined), path);
        }
    }
    for (const value of ['0', '-1', 'NaN', '1e-100', '0x1p0']) {
        const path = `/tickets/price/${value}`;
        assertError(await request(ticketUrl, path, 400, 'DELETE'), path);
    }
    for (const body of ['', ' ', '[1,2]', '{}{}', '{"name":']) {
        assertError(await request(ticketUrl, '/tickets', 400, 'POST', body, 'application/json', { raw: true }), '/tickets');
    }
    for (const [field, body] of [
        ['name', { ...input, name: '' }],
        ['coordinates.x', { ...input, coordinates: { ...input.coordinates, x: 2147483648 } }],
        ['coordinates.y', { ...input, coordinates: { x: 1, y: '0' } }],
        ['price', { ...input, price: 0 }],
        ['price', { ...input, price: 1e-100 }],
        ['type', { ...input, type: 'INVALID' }],
        ['personId', { ...input, personId: -1 }],
        ['venue.capacity', { ...input, venue: { ...input.venue, capacity: 0 } }],
        ['venue.type', { ...input, venue: { ...input.venue, type: 'INVALID' } }],
        ['venue.id', { ...input, venue: { ...input.venue, id: 1 } }],
        ['id', { ...input, id: 1 }],
        ['creationDate', { ...input, creationDate: '01.12.2026 10:00:00' }]
    ]) {
        const result = await request(ticketUrl, '/tickets', 422, 'POST', body);
        assertError(result, '/tickets');
        assert.ok(result.data.violations.some(violation => violation.field === field), field);
    }

    const occupiedPerson = personId + 1;
    assert.equal((await list({ personId: occupiedPerson })).data.totalElements, 0);
    assert.equal((await list({ price: price + 50 })).data.totalElements, 0);
    const alphaInput = {
        ...input,
        name: `${name} Zulu`,
        coordinates: { x: -2147483648, y: -0.125 },
        type: 'CHEAP',
        comment: 'ПЕРВЫЙ ряд',
        price: price + 50,
        venue: { name: `ПАРТЕР ${name}`, capacity: 77, type: 'BAR' },
        personId: occupiedPerson
    };
    const alpha = (await create(alphaInput)).data;
    const beta = (await create({
        ...input,
        name: `${name} Alpha`,
        type: 'BUDGETARY',
        comment: null,
        price: price + 50,
        venue: { ...input.venue, type: null }
    })).data;
    const gamma = (await create({
        ...input, name: `${name} Beta`, price: price + 20, comment: '', venue: { ...input.venue, type: 'MALL' }
    })).data;
    for (const [params, ids] of [
        [{ id: alpha.id }, [alpha.id]],
        [{ name: alpha.name }, [alpha.id]],
        [{ nameContains: `${name.toUpperCase()} ZULU` }, [alpha.id]],
        [{ comment: alpha.comment }, [alpha.id]],
        [{ comment: '' }, [gamma.id]],
        [{ commentContains: 'первый РЯД' }, [alpha.id]],
        [{ type: 'BUDGETARY' }, [beta.id]],
        [{ price: alpha.price }, [alpha.id, beta.id]],
        [{ priceFrom: alpha.price, priceTo: alpha.price }, [alpha.id, beta.id]],
        [{ priceFrom: alpha.price, type: 'USUAL' }, []],
        [{ id: alpha.id, creationDate: alpha.creationDate }, [alpha.id]],
        [{ id: alpha.id, creationDateFrom: alpha.creationDate, creationDateTo: alpha.creationDate }, [alpha.id]],
        [{ coordinateX: alpha.coordinates.x }, [alpha.id]],
        [{ coordinateY: alpha.coordinates.y }, [alpha.id]],
        [{ venueId: alpha.venue.id }, [alpha.id]],
        [{ venueName: alpha.venue.name }, [alpha.id]],
        [{ venueNameContains: 'партер' }, [alpha.id]],
        [{ venueCapacity: alpha.venue.capacity }, [alpha.id]],
        [{ venueCapacityFrom: alpha.venue.capacity, venueCapacityTo: alpha.venue.capacity }, [alpha.id]],
        [{ venueType: 'MALL' }, [gamma.id]],
        [{ personId: occupiedPerson }, [alpha.id]]
    ]) {
        assert.deepEqual((await list({ nameContains: name, ...params })).data.items.map(ticket => ticket.id), ids, JSON.stringify(params));
    }
    const sorted = { nameContains: name, sort: '-price,name', size: 2 };
    const first = (await list(sorted)).data;
    assert.deepEqual(first.items.map(ticket => ticket.id), [beta.id, alpha.id]);
    assert.deepEqual([first.totalElements, first.totalPages], [3, 2]);
    assert.deepEqual((await list({ ...sorted, page: 2 })).data.items.map(ticket => ticket.id), [gamma.id]);
    assert.deepEqual((await list({ ...sorted, page: 2147483647 })).data.items, []);
    assert.equal((await request(ticketUrl, '/tickets/comment/min', 200)).data.comment, '');
    if (initial.totalElements === 0) {
        assert.deepEqual((await request(ticketUrl, '/tickets/price/average', 200)).data,
            { average: (alpha.price + beta.price + gamma.price) / 3, count: 3 });
    }
    const alphaPath = `/tickets/${alpha.id}`;
    assertError(await request(ticketUrl, alphaPath, 409, 'DELETE'), alphaPath);
    assertError(await request(ticketUrl, alphaPath, 415, 'PUT', alphaInput, 'text/plain'), alphaPath);
    assertError(await request(ticketUrl, alphaPath, 422, 'PUT', { ...alphaInput, price: 0 }), alphaPath);
    assert.deepEqual((await request(ticketUrl, alphaPath, 200)).data, alpha);
    const pricePath = `/tickets/price/${alpha.price}`;
    assert.equal((await request(ticketUrl, pricePath, 200, 'DELETE')).data.id, beta.id);
    created.delete(beta.id);
    assertError(await request(ticketUrl, pricePath, 409, 'DELETE'), pricePath);
    for (const method of ['GET', 'PUT', 'DELETE']) {
        const absentPath = `/tickets/${beta.id}`;
        assertError(await request(ticketUrl, absentPath, 404, method, method === 'PUT' ? input : undefined), absentPath);
    }

    for (const [base, prefix] of [[bookingUrl, ''], [ticketUrl, '/client-api']]) {
        for (const route of ['/booking/person/-1/cancel', '/booking/sell/vip/0/1', '/booking/sell/vip/1/2147483648']) {
            const result = await request(base, prefix + route, 400, 'POST');
            assertError(result, route);
        }
        await request(base, `${prefix}/booking/sell/vip/${beta.id}/${personId}`, 404, 'POST');
    }
    const expensive = (await create({ ...input, price: 2e38 })).data;
    const overflow = await request(bookingUrl, `/booking/sell/vip/${expensive.id}/${personId}`, 422, 'POST');
    assert.equal(overflow.data.violations[0].field, 'price');
    assert.deepEqual((await request(ticketUrl, `/tickets/${expensive.id}`, 200)).data, expensive);
    await remove(expensive.id);
    const cancelled = await request(ticketUrl, `/client-api/booking/person/${occupiedPerson}/cancel`, 200, 'POST');
    assert.deepEqual(cancelled.data, { personId: occupiedPerson, cancelledCount: 1, cancelledTicketIds: [alpha.id] });
    assert.deepEqual((await request(ticketUrl, alphaPath, 200)).data, { ...alpha, personId: null });
    await remove(alpha.id);
    assertError(await request(ticketUrl, pricePath, 404, 'DELETE'), pricePath);

    const gammaPath = `/tickets/${gamma.id}`;
    const updates = await Promise.all(Array.from({ length: 16 }, (_, index) =>
        request(ticketUrl, gammaPath, [200, 409], 'PUT', { ...input, name: `${name} race ${index}` })
    ));
    for (const conflict of updates.filter(result => result.status === 409)) assertError(conflict, gammaPath);
    const final = (await request(ticketUrl, gammaPath, 200)).data;
    assert.ok(updates.some(result => result.status === 200 && result.data.name === final.name));
    assert.equal(final.venue.id, gamma.venue.id);
    assert.equal(final.creationDate, gamma.creationDate);
    await remove(gamma.id);
    console.log(`Update contention: ${updates.filter(result => result.status === 409).length} conflicts out of 16 requests`);
}

async function cancelAcrossPages() {
    const ids = [];
    const original = new Map();
    for (let offset = 0; offset < 103; offset += 10) {
        const batch = await Promise.all(Array.from({ length: Math.min(10, 103 - offset) }, (_, index) =>
            create({ ...input, personId, name: `${name} booking ${offset + index}` })
        ));
        ids.push(...batch.map(result => result.data.id));
        for (const result of batch) original.set(result.data.id, result.data);
    }
    const first = (await list({ personId, size: 100 })).data;
    const second = (await list({ personId, size: 100, page: 2 })).data;
    assert.deepEqual([first.totalElements, first.totalPages, first.items.length, second.items.length], [103, 2, 100, 3]);
    const path = `/booking/person/${personId}/cancel`;
    const cancelled = await request(bookingUrl, path, 200, 'POST');
    assert.equal(cancelled.data.cancelledCount, 103);
    assert.deepEqual(cancelled.data.cancelledTicketIds, ids.sort((left, right) => left - right));
    assert.equal((await list({ personId })).data.totalElements, 0);
    const refreshed = [(await list({ nameContains: name, size: 100 })).data, (await list({ nameContains: name, size: 100, page: 2 })).data];
    const items = refreshed.flatMap(page => page.items);
    assert.equal(items.length, 103);
    for (const ticket of items) {
        assert.ok(original.has(ticket.id));
        assert.deepEqual(ticket, { ...original.get(ticket.id), personId: null });
    }
    assert.deepEqual((await request(bookingUrl, path, 200, 'POST')).data,
        { personId, cancelledCount: 0, cancelledTicketIds: [] });
    for (let offset = 0; offset < ids.length; offset += 10) {
        await Promise.all(ids.slice(offset, offset + 10).map(remove));
    }
    console.log('Cancellation across two pages: 103 bookings, followed by an idempotent retry');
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

    const original = await create(input);
    const id = original.data.id;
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
    assert.equal(vip.data.personId, personId);
    for (const field of ['name', 'coordinates', 'comment']) {
        assert.deepEqual(vip.data[field], changed.data[field]);
    }
    assert.notEqual(vip.data.id, id);
    assert.notEqual(vip.data.venue.id, changed.data.venue.id);
    assert.deepEqual(vip.data.venue, { ...changed.data.venue, id: vip.data.venue.id });
    assert.deepEqual((await request(ticketUrl, `/tickets/${id}`, 200)).data, changed.data);
    assert.equal(vip.location, new URL(`/tickets/${vipId}`, publicTicketUrl).href);
    await request(ticketUrl, `/tickets/${vipId}`, 409, 'DELETE');
    const cancel = await request(bookingUrl, `/booking/person/${personId}/cancel`, 200, 'POST');
    assert.deepEqual(cancel.data, { personId, cancelledCount: 1, cancelledTicketIds: [vipId] });
    assert.equal((await request(ticketUrl, `/tickets/${vipId}`, 200)).data.personId, null);
    assert.equal((await request(ticketUrl, `/tickets/price/${price * 2}`, 200, 'DELETE')).data.id, vipId);
    created.delete(vipId);
    await remove(id);
    await request(bookingUrl, `/booking/sell/vip/${id}/${personId}`, 404, 'POST');
    if (process.argv.includes('--full')) {
        await edgeCases();
        await cancelAcrossPages();
    }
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
