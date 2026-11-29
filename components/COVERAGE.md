# Implementation coverage

The registry includes the 57 approved catalog entries, plus theme initialization
and Form/Sonner compatibility recipes. The implementation targets the pinned
shadcn `base-nova` neutral reference in `registry/index.json`. It is a development
release; installing from this checkout is supported, public distribution is not
published by these changes.

| Area | Implementation | Validation |
| --- | --- | --- |
| Catalog / anatomy | 409 editable XML exports; root overrides, variants, sizes, named slots, light/dark theme | Every export preflights in bounded documents on both cores; 320 upstream public exports audited in `registry/public-parts.json` |
| Controls / editing | Controlled values, synchronous transparent forwarding, checkable/radio state, horizontal/vertical/grid focus groups, manual activation, typeahead, range, meters | Core forwarding tests; UIKit and Android device editing, radio, range and split checks |
| Control alignment | All 80 Pressable/Checkable instances use a full-height, growing content row; fixed checkbox/radio marks and switch tracks retain their dimensions | UIKit geometry checks across every button recipe, choices and item controls; Chromium/Firefox/WebKit label geometry at narrow and wide widths, including wrapped text and height overrides |
| Presentations | Attachment-owned retained content, anchors, modal/edge/notification modes, dismissal intent, keyboard avoidance, focus return, drawer detents | UIKit retained editor/anchor test; gallery dialog interaction; native lifecycle teardown |
| Icons | Generic geometry-only Icon primitive; 1,870 individually importable Lucide definitions; finite paint, clipped drawing, bounded successful-only cache | All pinned paths parsed by both cores; hostile-path cases, per-icon and per-document limits, Swift fuzzing, native patch/mount checks |
| Calendar / query | Gregorian UTC projection, locale/week start, limits, single/multiple/range reducers, seven-column navigation, stable local ranking | Package service tests and XML select/calendar controlled-value test |
| Menus / selects | Trigger/popup wiring, labels, disabled items, checked/radio recipes, close-on-selection, explicit submenu anchors | Catalog preflight and XML selection forwarding; shared gallery Select |
| Notifications | Controlled queue, caller IDs, 64-item limit, three active rows, nonmodal viewport, pauseable duration timer, live announcements | Queue/service validation, reversed simultaneous-expiration regressions on both cores, one-expiration timer tests on both platforms |
| Scroll / carousel | Follow-end, keyed top-anchor restoration, explicit jump, viewport pages, logical RTL page numbering, styleable controlled scrollbar | Native paging and scrollbar checks; gallery scrolling |
| Resizable | Three-child controlled Split, constrained drag, keyboard/accessibility adjustment, RTL layout | UIKit adjustment test and Android mounting; gallery controlled panels |
| Table / labels | Shared equal tracks, rows/cells/headers, native table relationships, local editor-label refs | UIKit and Android device track, header, label and viewport tests |
| OTP | One buffer, paste/autofill, selection caret, XML slot chrome; bounded generic layout-part markers align glyphs with actual slots | UIKit and Android single-buffer/paste/timing tests, slot-marker checks |
| Message / questionnaire / sidebar | XML anatomy, controlled choices, safe rich runs and link intent, explicit sidebar expanded/icon/hidden modes | Catalog preflight and native rich-text fallback test |
| Copy / packaging | Editable XML/theme/assets/licenses, dependency assembly, namespace resolution, hashes, safe paths, edit-preserving updates, reviewable diffs, wheel and one native package per platform | CLI integration tests, isolated installed-wheel smoke check, SPM checks, Android AAR publication and lint |

Native adaptations are explicit: React context is replaced by controlled props,
slots and events; portal/backdrop parts are owned by `Popup`; carousel and table
anatomy use native layout rather than CSS/DOM. App navigation, remote search,
validation rules, questionnaire progression and persistence remain application
state/services. Read `README.md` for the portable API conventions.

Remaining visual/release validation: a screenshot comparison for every component
and state, broad VoiceOver/TalkBack walkthroughs, physical-device OTP autofill,
and the full locale/RTL/large-text presentation matrix. Existing simulator and
emulator checks do not establish pixel parity for the whole catalog. The geometry
contract intentionally supports simple SVG paths rather than arbitrary SVG files.
