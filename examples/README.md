# ReloUI examples

Each example contains a complete XML template (a bare rendered root, or `<UI>` containing definitions plus one rendered root), sample envelope data, and a small host integration contract. Put the JSON under the envelope’s `data` field and the XML string under `source`; use ordinary JSON serialization. These are design examples for the proposed SDK, not runnable applications. The shared-components example also includes a runnable Python bundler and generated documents.

| Example | Demonstrates |
| --- | --- |
| [Settings](settings.md) | Local draft, slots, model bindings, saving and host navigation |
| [Map](map.md) | Native adapter, validation, local refs and commands |
| [Social feed](social-feed.md) | Keyed virtualized posts, per-item state and service mutations |
| [Ecommerce](ecommerce.md) | Variants, quantities, add-to-cart and reusable layout |
| [Travel and hotels](travel-hotels.md) | Search, filters, expandable hotel cards and booking routes |
| [AI chat](ai-chat.md) | Stable messages with structured cards, host streaming and local composer state |
| [Shared components](shared-components/README.md) | Multi-file authoring, native bindings, shared host state, bundling and HTTP caching |

Register the listed actions/routes before creating a session; preflight checks dependencies even in currently hidden branches. Action input/output examples describe ordinary JSON values, not additional schema declarations. Host services own authentication, authorization, transport, persistence and error mapping. Prices/counts shown as text are formatted strings from the service.

Mount List examples in a finite viewport (`RemoteViewController`/`RemoteView` with viewport sizing on Apple; `RemoteView`/`RemoteSurface` with viewport sizing on Android). Content-sized examples use the host’s existing scrolling arrangement or their explicit Scroll root. Keep the session for the destination lifetime and close it on permanent removal.

The settings template and its service registration are extracted from the [technical design](../native-ui-technical-design.md#4-complete-settings-template). The map adapter is extracted from its [native component example](../native-ui-technical-design.md#13-custom-native-component-example), with a complete document wrapper added here. The design remains the API reference.

## Animation studio

The iOS Examples app includes [seven offline motion demos](motion/README.md), covering the transition API, library defaults and custom XML/UIKit components.
