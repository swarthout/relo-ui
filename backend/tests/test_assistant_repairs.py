import json
import unittest
from app.assistant.repairs import decode_json, repair_source, repair_mocks


class LocalRepairTests(unittest.TestCase):
    def test_missing_final_delimiters_and_flat_result_envelopes_preserve_content(self):
        value, rules = decode_json('{"action":{"items":[{"text":"Tea"}]}',"mocks_json")
        self.assertEqual({"action":{"items":[{"text":"Tea"}]}},value)
        self.assertEqual("json_closing_delimiters",rules[0]["rule"])
        wrapped, rules = repair_mocks(value)
        self.assertEqual({"action":{"result":{"items":[{"text":"Tea"}]}}},wrapped)
        self.assertEqual((wrapped,[]),repair_mocks(wrapped))
        self.assertEqual(({"action":{"error":"offline"}},[]),repair_mocks({"action":{"error":"offline"}}))
        for source in ['{"a":', '{"a":[1,', '{"a":"unfinished', '{"a":[1}', '{"a":NaN', '{"a":1,"a":2']:
            with self.subTest(source=source), self.assertRaises(ValueError): decode_json(source,"data_json")
    def test_json_literal_repairs_preserve_values_and_reject_ambiguous_input(self):
        value, repairs = decode_json("{'app':{'caption':'Coffee,} & walks', 'done':true, 'price':-1.5,},}", "data_json")
        self.assertEqual({"app":{"caption":"Coffee,} & walks", "done":True, "price":-1.5}}, value)
        self.assertEqual("json_literal_syntax", repairs[0]["rule"])
        for source in ['{"a":1 "b":2}', '{"a":"He said "hello""}', "{'x':call()}", "{'x':1+2}",
                       "{'x':(1,2)}", "{'x':{1,2}}", "{'x':1,'x':2}", "{'x':1e999}", "{'x':foo}", "{'x':{**data}}"]:
            with self.subTest(source=source), self.assertRaises((ValueError, json.JSONDecodeError)):
                decode_json(source, "data_json")
        for source in ['["one" "two"]', "{'a' 'b':1}", "{'x':r'\\n'}", "{'x':1, # comment\n}"]:
            with self.subTest(source=source), self.assertRaises(ValueError): decode_json(source, "data_json")
        for source in ['{"x":1,"x":2}', '{"x":NaN}', '{"x":1e999}', '{"x":-1e999}']:
            with self.assertRaises(ValueError): decode_json(source, "data_json")

    def test_source_repairs_are_idempotent_and_preserve_quoted_copy(self):
        source = '''<Column xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app}"><Image source="{data.photo.image}" label="{data.photo.imageLabel}"/>
          <ui:PhotoOption item="{data.photo}"/>
          <Text>Coffee &amp; walks</Text>
          <ui:Button label="A && B !" on-press="if !app.done &amp;&amp; app.ready || false then call assistant.save {value:app,caption:'A &amp;&amp; B ! call assistant.save {'} end"/>
          <Text if="app.count != 1" text="Not equal"/></Column>'''
        repaired, rules = repair_source(source)
        self.assertIn('bind-source="data.photo.image"', repaired)
        self.assertIn('bind-item="data.photo"', repaired)
        self.assertIn("not app.done  and  app.ready  or  false", repaired)
        self.assertIn("'A &amp;&amp; B ! call assistant.save {'", repaired)
        self.assertIn('label="A &amp;&amp; B !"', repaired)
        self.assertIn("app.count != 1", repaired)
        self.assertTrue(rules)
        self.assertEqual((repaired, []), repair_source(repaired))

    def test_structural_errors_and_missing_state_are_not_invented(self):
        with self.assertRaises(Exception): repair_source('<Column><Text text="Open"/></Wrong>')
        source = '<ui:Button xmlns:ui="urn:relo:local:components/relo-components" label="Choose" on-press="set missing to true"/>'
        self.assertEqual((source, []), repair_source(source))
        for source in ['<Column><Text id="detail" bind-text="true ? \'Yes\' : \'No\'"/></Column>',
                       '<Column><Text bind-text="true ? (false ? \'Yes\' : \'No\') : \'Maybe\'"/></Column>']:
            self.assertEqual((source, []), repair_source(source))
        source = '<Text text="{app.name}"/>'  # Ordinary copy is left literal.
        self.assertEqual((source, []), repair_source(source))
