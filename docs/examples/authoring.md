# Shared document authoring

The runnable backend owns one set of templates for Android and iOS. Start with
[its catalog](../../backend/app/ui/catalog.json),
[assembler](../../backend/app/documents.py), and the `shared-explore` and
`shared-hotel-details` screens under [screens/](../../backend/app/ui/screens/).
They share Card, Rating, SaveHotel and other definitions under
[components/](../../backend/app/ui/components/).

Each catalog entry explicitly selects its component files. The assembler includes
those definitions once, followed by the screen root, in a self-contained `source`
string. The JSON envelope also contains initial `data`. XML has no import directive;
the client never resolves server paths. Changing server framework does not change
this delivery contract. Duplicate component names fail assembly; native registrations
and missing template references remain client preflight concerns.

For example, from the repository root:

```sh
PYTHONPATH=backend python3 - <<'PY'
import json
from app.documents import load_documents
print(json.dumps(load_documents()['shared-explore'], indent=2))
PY
scripts/backend test
```

Source graphs can be assembled once per release and combined with authorized
per-request data. Keep syntax-plan caching separate from HTTP caching: an ETag for
a complete response covers both source and data. A changed data record requires a
new response validator even when the XML is unchanged. Demo responses use private
revalidation and partition by `X-Demo-Session`; production hosts own account isolation.

A shared component definition creates independent instances. Local state, refs and
busy/error values belong to each instance. Cross-screen favorites use host bindings
and a service action; sharing an XML file does not create shared application state.
Host services own write ordering, authentication, transport and persistence. Native
view/action/binding registrations must exist before session creation.

A retained session can receive a complete new root data record with `updateData`.
A changed document source uses replacement after preparation. Cached syntax never
reuses session state or bypasses registration/theme-dependent validation.

For List examples, give the native renderer a finite viewport. Keep sessions for
their destination lifetime and close them on permanent removal. Real host bindings
are in the [Android app](../../android/examples-app/README.md) and
[iOS app](../../ios/ExamplesApp/). The [technical design](../design/native-ui-technical-design.md)
remains the detailed contract reference.
