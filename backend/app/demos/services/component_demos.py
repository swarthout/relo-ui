"""Session-isolated business flows for the component reference apps.

Amounts come from catalog data in integer cents. Quotes bind all reservation
inputs; booking/checkout retries are idempotent. Nothing takes a real payment.
"""
from copy import deepcopy
from datetime import date, timedelta
import hashlib
import json
import uuid
from ...errors import ServiceError


def state(session):
    return session.setdefault('componentDemo', {'bookings': [], 'cart': [], 'library': [], 'orders': {}, 'quotes': {}, 'completedBookings': {}, 'revision': 0})


def catalog(store, brand):
    seed = store.documents['airbnb-explore' if brand == 'airbnb' else 'steam-home']['data']
    sections = ('stays', 'banff', 'activities') if brand == 'airbnb' else ('featured', 'discounts', 'recommended')
    result = {}
    for section in sections:
        for item in seed[section]:
            result.setdefault(item['id'], item)
    return result


def item_for(store, brand, identifier):
    if not isinstance(identifier, str) or identifier not in catalog(store, brand):
        raise ServiceError('Unknown catalog item', 'unavailable', 404)
    return catalog(store, brand)[identifier]


def money(cents):
    return f'${cents // 100:,}.{cents % 100:02d}'


def snapshot(store, session, payload):
    current = state(session)
    games = catalog(store, 'steam')
    cart = [deepcopy(games[key]) for key in current['cart']]
    return {'bookings': deepcopy(current['bookings']), 'cart': cart, 'total': money(sum(g['priceCents'] for g in cart)), 'revision': current['revision'], 'library': deepcopy(current['library'])}


def search(store, session, payload):
    brand, query, kind = payload.get('brand'), payload.get('query', ''), payload.get('kind', 'all')
    if brand not in ('airbnb', 'steam') or not isinstance(query, str) or len(query) > 120:
        raise ServiceError('Invalid search')
    allowed = ('all', 'stay', 'activity') if brand == 'airbnb' else ('all', 'racing', 'adventure', 'space')
    if kind not in allowed:
        raise ServiceError('Invalid category')
    mode = payload.get('mode', 'all')
    if mode not in ('all', 'wishlist', 'library'):
        raise ServiceError('Invalid search mode')
    cap = payload.get('maxPrice', 500)
    if type(cap) not in (int, float) or not 0 <= cap <= 10000 or type(payload.get('cancellable', False)) is not bool:
        raise ServiceError('Invalid filters')
    values = []
    for item in catalog(store, brand).values():
        if kind != 'all' and item['kind' if brand == 'airbnb' else 'category'] != kind:
            continue
        if query.strip().casefold() not in (item['title'] + ' ' + item.get('destination', '') + ' ' + item.get('category', '')).casefold():
            continue
        if brand == 'airbnb' and (item['nightlyCents'] > cap * 100 or payload.get('cancellable') and not item['cancellable']):
            continue
        if mode == 'wishlist' and not session['favorites'].get(item['id'], {}).get('saved', False):
            continue
        if mode == 'library' and item['id'] not in state(session)['library']:
            continue
        values.append(deepcopy(item))
    return {'items': values}


def reservation(store, payload):
    item = item_for(store, 'airbnb', payload.get('id'))
    if payload.get('kind') != item['kind'] or payload.get('room') not in ('standard', 'suite'):
        raise ServiceError('Invalid reservation')
    guests = payload.get('guests')
    if guests not in [str(i) for i in range(1, 7)]:
        raise ServiceError('Invalid guest count')
    interval = payload.get('range')
    if item['kind'] == 'activity' and 'date' in payload:
        try:
            visit = date.fromisoformat(payload['date'])
            interval = {'start': visit.isoformat(), 'end': (visit + timedelta(days=1)).isoformat()}
        except (TypeError, ValueError):
            raise ServiceError('Invalid visit date')
    if not isinstance(interval, dict):
        raise ServiceError('Select arrival and departure')
    try:
        start, end = date.fromisoformat(interval['start']), date.fromisoformat(interval['end'])
    except (TypeError, ValueError, KeyError):
        raise ServiceError('Select arrival and departure')
    booking_seed = store.documents['airbnb-' + item['kind']]['data']['booking']
    nights = (end - start).days
    if not 1 <= nights <= 30 or start < date.fromisoformat(booking_seed['min']) or end > date.fromisoformat(booking_seed['max']):
        raise ServiceError('Invalid dates')
    amount = item['nightlyCents'] * (int(guests) if item['kind'] == 'activity' else nights)
    if payload['room'] == 'suite':
        amount = (amount * 125 + 50) // 100
    # Summary format is application data, ready to localize with other copy.
    copy = store.documents['airbnb-' + item['kind']]['data']['booking']
    summary = copy['summaryFormat'].format(start=start.isoformat(), end=end.isoformat(), guests=guests, total=money(amount))
    canonical = {'id': item['id'], 'kind': item['kind'], 'range': {'start': start.isoformat(), 'end': end.isoformat()}, 'guests': guests, 'room': payload['room']}
    fingerprint = hashlib.sha256(json.dumps(canonical, sort_keys=True).encode()).hexdigest()
    return {'title': item['title'], 'summary': summary, 'total': money(amount), 'totalCents': amount, 'fingerprint': fingerprint}


def quote(store, session, payload):
    value = reservation(store, payload)
    current = state(session)
    if len(current['quotes']) >= 64:
        oldest = next(iter(current['quotes']))
        current['quotes'].pop(oldest)
        current['completedBookings'].pop(oldest, None)
    request_id = uuid.uuid4().hex
    current['quotes'][request_id] = value['fingerprint']
    return dict(value, requestId=request_id)


def book(store, session, payload):
    if payload.get('agreed') is not True:
        raise ServiceError('Agreement required')
    value = reservation(store, payload)
    current = state(session)
    request_id = payload.get('requestId')
    if not isinstance(request_id, str) or current['quotes'].get(request_id) != value['fingerprint']:
        raise ServiceError('Review this reservation again')
    if request_id in current['completedBookings']:
        return deepcopy(current['completedBookings'][request_id])
    if len(current['bookings']) >= 20:
        raise ServiceError('Demo reservation limit')
    receipt = {'id': 'RELO-' + uuid.uuid4().hex[:8].upper(), **value}
    current['bookings'].append(receipt)
    current['completedBookings'][request_id] = receipt
    return deepcopy(receipt)


def cancel(store, session, payload):
    current = state(session)
    identifier = payload.get('id')
    if not isinstance(identifier, str) or not any(b['id'] == identifier for b in current['bookings']):
        raise ServiceError('Unknown reservation', 'unavailable', 404)
    current['bookings'] = [b for b in current['bookings'] if b['id'] != identifier]
    return snapshot(store, session, {})


def cart(store, session, payload):
    item = item_for(store, 'steam', payload.get('id'))
    operation = payload.get('operation')
    if operation not in ('add', 'remove'):
        raise ServiceError('Invalid cart operation')
    current = state(session)
    if operation == 'add' and item['id'] not in current['cart']:
        if item['id'] in current['library']:
            raise ServiceError('Already in library')
        current['cart'].append(item['id']); current['revision'] += 1
    if operation == 'remove' and item['id'] in current['cart']:
        current['cart'].remove(item['id']); current['revision'] += 1
    return snapshot(store, session, {})


def checkout(store, session, payload):
    current = state(session)
    revision = payload.get('revision')
    if payload.get('agreed') is not True or type(revision) not in (int, float) or not 0 <= revision <= 10000 or int(revision) != revision:
        raise ServiceError('Invalid checkout')
    revision = int(revision)
    if revision in current['orders']:
        return deepcopy(current['orders'][revision])
    if not current['cart'] or revision != current['revision']:
        raise ServiceError('Cart changed; review it again')
    value = snapshot(store, session, {})
    receipt = {'id': 'DEMO-' + uuid.uuid4().hex[:8].upper(), 'total': value['total'], 'games': deepcopy(current['cart'])}
    current['orders'][revision] = receipt
    current['library'] += [key for key in current['cart'] if key not in current['library']]
    current['cart'] = []; current['revision'] += 1
    return deepcopy(receipt)
