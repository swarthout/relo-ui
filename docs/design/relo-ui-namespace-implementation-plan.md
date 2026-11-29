# Relo UI XML namespace implementation plan

**Status** Implementation design

Migrate every public Relo Components invocation in the repository to `ui:Name`. Use short names for definitions, filenames, and registry exports. One project-wide catalog pin applies to package imports. Editable copies stay in the application’s source tree and use their own namespace URI. Remove public `RcName` aliases and migrate repository producers and consumers in one coordinated change. [Namespace design proposal](relo-ui-imports-and-versioning-proposal.md#xml-namespace-imports)

## Target source format

```xml
<UI xmlns:ui="urn:relo:registry:relo"
    xmlns:local="urn:relo:local:ui/components">
  <ui:Theme>
    <Column>
      <Button title="Cancel" />
      <ui:Button label="Continue" />
      <local:Button label="Continue with custom styling" />
    </Column>
  </ui:Theme>
</UI>
```

- `urn:relo:registry:relo` maps to the project’s pinned catalog. `urn:relo:local:<directory>` maps to an application-owned directory relative to the authoring project root. Use the prefix `ui` for catalog references in repository sources. XML authors can choose another prefix, and resolution uses the URI and local name.
- A directory namespace indexes standalone component files in its tree, including the family subdirectories created by `relo-components add`. Export each file’s declared short name and report duplicate names with both paths. Separate directory roots can publish the same short name. A local path resolves inside the project, with a containment check after symlink resolution.
- Inside a source library, `<Component name="Button">` declares the short name. References to that library use its prefix. Unqualified `Button`, `Theme`, `Direction`, `Progress`, and `Toggle` remain built-ins. `UI`, `Component`, `Slot`, `Fill`, and directives stay unqualified. Apply XML’s usual prefix scoping in each file. Slot content keeps the caller’s bindings. [XML namespace scoping](https://www.w3.org/TR/xml-names/#scoping)
- `relo-components add` copies the requested families, assets, and transitive dependencies. On copy, rebind the catalog references in the copied XML to the destination library’s namespace so edits take effect throughout the copy. Keep app-owned names and external namespaces distinct. Continue to use the existing lock and base-file workflow for `diff` and `update`.

## Authoring and delivery boundary

The implementation uses namespace imports in authoring sources. The builder resolves library names and emits the current self-contained `{source, data}` document. Each template gets a stable, valid emitted identifier derived from its library and definition, distinct from built-in and native identifiers. Every invocation of that template uses the same emitted identifier. Prefix spelling and workspace location have no effect on emitted identity. Runtime validation and native registration lookup continue through the existing Rust core and host facades. [Document delivery contract](../../website/docs/reference/document.mdx)

Under this design, `ui:Name` is the public tag and `<Import>` is unnecessary. A file that needs both buttons uses `<Button>` and `<ui:Button>`. The naming change covers catalog XML, registry metadata, editable copies, and call sites. The two native implementation registrations and the existing host action keys are separate from public XML exports.

If delivered XML must preserve qualified tags, use the same build-time catalog resolver and embed resolved definitions under scoped names such as `<Component name="ui:Button">`. In the shared Rust core, resolve definition names and invocation tags to URI and local-name pairs, use that identity for lookup and cycle validation, and distinguish qualified components from unqualified built-ins. Keep package loading in the builder. Coordinate any document format change across Rust, the Swift and Kotlin facades, WASM, and download/preview tooling. This decision must be made before changing the core parser or generating migration fixtures.

## Phase 1. Define resolution and prove one component family

Use Button, Theme, and a multipart family such as Dialog as the first slice. Exercise packaged and editable Button in one screen, with a built-in Button and a caller-supplied slot child. This exposes public name collisions, packaged dependencies, copied dependencies, and scoping before the catalog-wide rename.

1. Give the registry one authoritative export lookup from short name to definition file and owner family. Resolve references to a canonical definition identity consisting of source library and definition path. The same component reached through different prefixes has one identity. A packaged component and an edited copy have distinct identities.
2. Use a namespace-aware parser and retain source locations. Reject an unbound prefix, unknown namespace or export, qualified attributes, and duplicate exports. Read the exact installed catalog version from registry metadata and compare it to the configured pin before assembly. Resolve imports from the artifact or local project files. Reject paths that escape the project and keep the existing XML size and complexity limits.
3. Give `build`, `check`, and `prune` one resolver for recognized catalog and local-directory URIs. Track canonical identities through conditions, repetition, fills, and fallback slots. Emit only reachable definitions in deterministic order. Record source file and export in the origin map. Validate the resulting document with the shared core. An unused namespace declaration itself adds no dependencies.

## Phase 2. Port the catalog and copy tooling

1. Update `components/tools/build_registry.py` before regenerating tracked templates. Rename public declarations and files such as `xml/button/RcButton.xml` to `xml/button/Button.xml`. Emit `<ui:Button>` references with a declaration on each independently parseable source file. Leave built-in tags and unrelated literals intact. Update icon generation and import commands to use `IconCheck`, `IconHeart`, and other short definition names.
2. Regenerate `components/registry/index.json`, hashes, public-parts inventory, example XML, and export samples. Update `audit_public_parts.py` and compare the old and new catalog inventories by family. The current baseline has 409 public exports across 60 families, plus generated icon definitions. Compare props, events, slots, dependencies, and visual behavior for renamed parts.
3. Bump the incompatible registry/schema release as appropriate. Remove `--prefix`, the `prefix` project setting, and the old string-based rename helper. Use the existing exact `registry` setting and an installed artifact or vendored snapshot. Rebuild checked-in reference copies and their manifests in the same change. Preserve the review and local edit checks in `add`, `diff`, `update`, and `prune`.

## Phase 3. Port every repository producer and consumer

| Area | Migration |
| --- | --- |
| Shared backend and reference apps | Route `backend/app/documents.py`, the controls gallery sync, and the Airbnb and Steam reference sync/prune scripts through the resolver. Port catalog paths, screens, and copied definitions. Keep app recipes in their owning namespace. Package the resolver with backend authoring tools and compile static screen graphs once on startup or when preparing the standalone distribution. Preserve the shared server entry point and offline startup. |
| Assistant backend | Migrate `backend/app/assistant/ui.py`, repairs, response fixtures, chrome, skills, evaluation inputs, and tests. Replace `startswith("Rc")` and raw tag allowlists with URI-and-local-name checks against an explicit trusted export set. Give assistant-only recipes such as `TaskList` an application namespace. Resolve only approved sources and verify the assembled document as today. Port namespace handling where assistant fragments are normalized, persisted, or replayed. |
| Examples and fixtures | Port `components/examples`, `examples/docs`, `examples/playground`, and `examples/motion`, including embedded XML in JSON, source strings, and motion bundle inputs. Migrate `examples/motion/bundle.py` to the shared graph. Treat material generated from these sources as build output. |
| Android, iOS, and web tests | Replace concatenation of raw definition files and sample fragments with generated self-contained test documents from the authoring builder. Generate the same catalog batches for Android and UIKit and preserve the bounded batch size. Port browser alignment, interaction, and accessibility cases to real namespace-authored input. |
| Playground and documentation | Update `web/tools/export_examples.py`, `website/tools/prepare.py`, component metadata, search, and live editors. Carry authored source, prebundled definitions, origins, and an export-to-emitted-name lookup in demo data. For the build-only option, use the lookup to lower edited tags in the preview and download paths. The browser only resolves against its prebundled inputs. Update guides, component tables, and snippets to `ui:Name`. |

## Phase 4. Verify and cut over

- Add regression fixtures for built-in versus catalog names, same local name in two libraries, namespace prefix changes and nested scoping, packaged and edited copies in the same document, transitive and cyclic references, invalid or missing exports, pin mismatch, paths outside the project, and deterministic graph output. Verify that props, slots, state, styles, and event forwarding behave the same after the rename.
- Build every exported component sample and repository entry point. Compare the generated export inventory and origin maps, and exercise `add`, `diff`, `update`, and `prune` with a locally edited copy. Verify that no active XML, generators, registry data, prompts, docs examples, or fixtures use old public names. Treat negative tests and historical prose as explicit exceptions, and avoid sweeping changes to unrelated `rc-*` styling tokens or lockfile integrity strings.
- Run the component CLI tests, `scripts/backend test`, `scripts/rust test`, `scripts/android test`, `scripts/android examples-test`, `scripts/ios core-test`, `scripts/ios components-test`, `scripts/ios examples-test`, `scripts/web test`, and the docs validation, build, and browser checks. Use Android’s tested behavior as the parity baseline for UIKit. Keep the Android and iOS deployment targets and renderer boundaries in place.
- Land the resolver, catalog schema, generated sources, migrated consumers, and release metadata together. Confirm a clean-checkout build regenerates tracked catalog assets consistently. Publish the catalog and matching tools as one release. If the delivered XML changes, release the client parsers and validate that the backend targets the new client build before switching the served format.
