# AI chat implementation plan

Agreed scope: iOS first; one shared Python backend; general-purpose assistant;
curated shopping catalog and simulated checkout; persistent local conversations;
preserve earlier cards and append new UI responses. Start GPT-6 Luna at low reasoning.
Test shopping, todo/shopping-list mini apps, and restaurant/travel maps.

1. Add an optional LangGraph/OpenAI backend extension with SQLite conversation,
   card-data, list, cart and checkout persistence under artifacts/. Keep the
   existing Android/demo endpoints working without AI dependencies.
2. Add a headless Swift validation executable that uses ReloCore's real parser,
   preflight and interpreter. Validate generated XML after shared Rc definitions
   are assembled; return actionable diagnostics and run specified interaction
   traces with mock actions. Do not create a second script grammar in Python.
3. Give the agent catalog/place lookup, list/cart services, UI validation and
   behavior verification tools. Run a bounded generation/repair graph before
   publishing an interactive card. Use Responses API, gpt-6-luna, low reasoning.
4. Supply backend-owned UI-authoring skills, component signatures and examples.
   Require semantic theme tokens, Rc components, content-sized mobile layouts,
   stable keys, native accessibility, explicit state and handled action failures.
5. Add a UIKit chat host to the iOS example's AI chat destination. Render chrome
   and assistant cards with ReloUIKit and shared Rc XML. Keep one logical session
   per card; host transcript scrolling and transport. Persist card application data
   through explicit actions, retain sessions while switching chats, and use MapKit
   through a bounded host-owned Map registration. Keep credentials on the server.
6. Verify backend isolation/restart/idempotency/failure semantics, generated UI
   fixtures and script interactions, multi-turn live model flows, and native iOS
   interactions/layouts in light/dark, narrow widths and larger text. Capture
   reproducible evaluation reports and screenshots in artifacts/.

Complete when the iOS example can create/resume chats, accept text and card
interactions, display different validated UI layouts in successive messages,
persist mini-app/cart state and history across restarts, and the shopping,
mini-app and map scenarios pass meaningful behavior and native checks.
