import copy
import json
import unittest
import xml.etree.ElementTree as ET
from app.component_source import COPIED_COMPONENTS
from app.documents import CATALOG, screen_bundle
from app.errors import ServiceError
from app.demos.store import DemoStore


class ComponentDemoTests(unittest.TestCase):
    def setUp(self):
        self.store = DemoStore()

    def call(self, name, payload=None, session='a'):
        return self.store.action('demo.' + name, payload or {}, session)

    def test_search_filters_empty_and_isolated_wishlist(self):
        items = self.call('search', {'brand': 'airbnb', 'query': 'tahoe', 'kind': 'stay', 'maxPrice': 150})['items']
        self.assertEqual(['granlibakken'], [item['id'] for item in items])
        self.assertEqual([], self.call('search', {'brand': 'airbnb', 'query': 'Atlantis'})['items'])
        self.store.action('favorites.save', {'id': 'forza', 'saved': True}, 'a')
        self.assertEqual(['forza'], [g['id'] for g in self.call('search', {'brand': 'steam', 'mode': 'wishlist'})['items']])
        self.assertEqual([], self.call('search', {'brand': 'steam', 'mode': 'wishlist'}, 'b')['items'])
        for payload in [{'brand': 'steam', 'query': 3}, {'brand': 'airbnb', 'maxPrice': True}, {'brand': 'steam', 'kind': 'unknown'}]:
            with self.assertRaises(ServiceError): self.call('search', payload)

    def test_quote_book_retry_cancel_and_input_binding(self):
        payload = {'id': 'granlibakken', 'kind': 'stay', 'range': {'start': '2026-11-06', 'end': '2026-11-08'}, 'room': 'standard', 'guests': '2'}
        quote = self.call('quote', payload)
        self.assertEqual(26800, quote['totalCents'])
        booking = dict(payload, agreed=True, requestId=quote['requestId'])
        first = self.call('book', booking)
        self.assertEqual(first, self.call('book', booking))
        self.assertEqual(1, len(self.call('snapshot')['bookings']))
        self.assertEqual([], self.call('snapshot', session='b')['bookings'])
        for invalid in [dict(booking, guests='6'), dict(booking, agreed=False), dict(booking, requestId='forged')]:
            with self.assertRaises(ServiceError): self.call('book', invalid)
        self.assertEqual([], self.call('cancel', {'id': first['id']})['bookings'])
        with self.assertRaises(ServiceError): self.call('cancel', {'id': first['id']}, 'b')
        for interval in [{'start': 'bad', 'end': None}, {'start': '2026-11-08', 'end': '2026-11-06'}, {'start': '2026-01-01', 'end': '2026-01-02'}]:
            with self.assertRaises(ServiceError): self.call('quote', dict(payload, range=interval))
        ticket = self.call('quote', dict(payload, id='rock', kind='activity', guests='3'))
        self.assertEqual(12900, ticket['totalCents'])

    def test_cart_totals_checkout_retry_and_stale_revision(self):
        first = self.call('cart', {'id': 'forza', 'operation': 'add'})
        self.assertEqual(first, self.call('cart', {'id': 'forza', 'operation': 'add'}))
        second = self.call('cart', {'id': 'talos', 'operation': 'add'})
        self.assertEqual('$58.98', second['total'])
        for payload in [{'agreed': False, 'revision': second['revision']}, {'agreed': True, 'revision': first['revision']}, {'agreed': True, 'revision': True}]:
            with self.assertRaises(ServiceError): self.call('checkout', payload)
        payload = {'agreed': True, 'revision': float(second['revision'])}
        receipt = self.call('checkout', payload)
        self.assertEqual(receipt, self.call('checkout', payload))
        self.assertEqual([], self.call('snapshot')['cart'])
        self.assertEqual(['forza', 'talos'], self.call('snapshot')['library'])
        self.assertEqual([], self.call('snapshot', session='b')['library'])
        self.assertEqual(2, len(self.call('search', {'brand': 'steam', 'mode': 'library'})['items']))
        with self.assertRaises(ServiceError): self.call('cart', {'id': 'forza', 'operation': 'add'})
        with self.assertRaises(ServiceError): self.call('checkout', payload, 'b')

    def test_resource_data_and_all_app_copy_are_parameterized(self):
        for slug in ['airbnb-explore', 'airbnb-stay', 'airbnb-activity', 'airbnb-saved', 'steam-home', 'steam-game']:
            document = self.store.document(slug, 'a')
            root = ET.fromstring(document['source'])
            self.assertNotIn('SteamChromeAdapter', document['source'])
            screen = next(screen for screen in CATALOG if screen["id"] == slug)
            _, origins = screen_bundle(screen)
            library = {name for name, source in origins.items() if source["namespace"] == COPIED_COMPONENTS}
            for definition in list(root):
                # Standard library chrome retains its defaults. App recipes bind copy.
                if definition.get('name') in library: continue
                for node in definition.iter():
                    for attr in ('text', 'label', 'title', 'description', 'placeholder'):
                        self.assertNotIn(attr, node.attrib, (slug, node.tag, attr))
            self.assertIn('ReferenceTheme', document['source'])
            self.assertIn('rc-photo-button', document['data']['theme']['colors'])
        stay = self.store.document('airbnb-stay', 'a', 'tahoe-cabin')['data']
        self.assertEqual('tahoe-cabin', stay['id'])
        self.assertEqual('Cabin in Tahoe City', stay['title'])
        game = self.store.document('steam-game', 'a', 'stellar')['data']['game']
        self.assertEqual('Independent studio', game['developer'])
        # Catalog edits drive search prices; native code contains no price source.
        seed = self.store.documents['steam-home']['data']['featured'][0]
        seed['priceCents'] = 1234; seed['price'] = '$12.34'
        self.assertEqual('$12.34', self.call('cart', {'id': 'forza', 'operation': 'add'})['total'])


if __name__ == '__main__': unittest.main()
