# Relo UI component imports and versioning

**Status** Historical design exploration. See the [implementation plan](relo-ui-namespace-implementation-plan.md) for the selected design.

Add file-scoped XML imports to Relo’s build tooling. A project pins one release of the component catalog and can use both read-only package components and editable copies. A screen can call the catalog `RcButton` `<Button>`. When it uses both buttons, `<Button>` is the Relo built-in and the catalog button gets a local alias.

The model follows shadcn/ui’s copy-and-own workflow and the named imports used in React projects. An import identifies a source, selects an export, and optionally gives it a name for the current file. The official catalog gets a conventional `@relo/` prefix. Application-owned definitions use ordinary relative paths. [shadcn/ui installation and imports](https://ui.shadcn.com/docs/new) · [shadcn/ui registry namespaces](https://ui.shadcn.com/docs/registry/namespace) · [React component imports](https://react.dev/learn/importing-and-exporting-components)

## Recommended XML syntax

```xml
<UI>
  <Import from="@relo/theme" name="RcTheme" />
  <Import from="@relo/button" name="RcButton" as="Button" />
  <RcTheme>
    <Button label="Continue" />
  </RcTheme>
</UI>
```

To use both buttons in the same file, bind the catalog export as `CatalogButton`. Built-ins are available by their usual names.

```xml
<UI>
  <Import from="@relo/theme" name="RcTheme" />
  <Import from="@relo/button" name="RcButton" as="CatalogButton" />
  <RcTheme>
    <Column>
      <Button title="Cancel" />
      <CatalogButton label="Continue" />
    </Column>
  </RcTheme>
</UI>
```

`name` selects the package export. `as` defaults to the exported name. An explicitly imported binding takes precedence over the implicit built-in of the same name in that file. Duplicate local bindings and aliases that use structural names such as `Slot` are build errors. Imports go before the rendered root in `<UI>` or a standalone `<Component>`. A component’s body resolves names in its own file. Content supplied to its slots resolves names in the file that supplies the content.

### Editable copies

Run `relo-components add button` to copy the XML and its dependencies into the project. With `ui/components` as the component directory, a screen under `ui/screens/` can import the copy using the same syntax.

```xml
<Import from="../components/xml/button/RcButton.xml" as="Button" />
```

For a single-definition XML file, `name` can be omitted and the definition’s declared name is used. If the project renames its copy to `<Component name="Button">`, it can omit `as` in a file that only uses that button. A file that uses both can set `as="CatalogButton"`. The import path makes the ownership explicit, and customizing a copy affects its local consumers. Existing `diff` and `update` commands continue to compare copied files against their recorded upstream bases. [Relo UI Components workflow](../../components/README.md)

## Versioning and upgrades

- **Pin a whole catalog release.** Use the existing `registry` setting in `relo-components.json` as the exact expected release. Install a matching immutable artifact through the project’s dependency manager, or vendor a pinned snapshot. `build` and `add` verify the expected release and use the same catalog. Imports such as `@relo/button` stay stable across upgrades. The first release supports one upstream catalog version per project, including its transitive components, themes, and assets.
- **Preserve reproducibility and ownership.** The installed artifact supplies package imports and the upstream inputs for `add` and `update`. Keep copied XML in version control. Its lock entries record upstream release and base hashes, so prior copies can stay checked in through a pin upgrade and be reviewed and merged separately. A pin upgrade changes package imports as a group. The build uses the checked-in bytes for local imports, including local edits.
- **Version the public contract.** Treat export names, props and their defaults, events, slots, and documented behavior as the catalog API. Once the catalog reaches 1.0, a compatible optional prop belongs in a minor release, a compatible fix in a patch release, and removing a slot or making a prop required in a major release. Keep the catalog release ID distinct from the SDK’s compatibility requirements. Check reachable requirements against the project’s target SDK and native support versions. [Semantic Versioning](https://semver.org/spec/v2.0.0.html)

## Build and migration

Resolve package exports and their dependencies inside the pinned artifact. Resolve local paths relative to the importing file, within the configured project root. Existing copied definitions can resolve their unqualified dependencies within their copy tree. The resolver identifies a definition by its source and declared name, so an installed component and its edited copy can appear together. It walks reachable components, including invocations inside slot fills and conditional branches, and assigns deterministic names to emitted definitions when their authored names would collide. It rewrites resolved invocation tags and leaves binding expressions, event scripts, and literal values intact. For example, the catalog button is emitted under an available template name, while a built-in button reaches the renderer as `Button`.

Extend `relo-components build`, `check`, and `prune` to share the resolver. Report a missing source or export, a cycle, or a duplicate binding at the authored location. Include resolved source and export in the existing origins sidecar. Keep import-free screens on the legacy lookup path and reserve built-in names there. For example, a copied definition named `Button` is available through an explicit import path, and legacy screens still resolve `<Button>` to the built-in. The shared Python backend can use the resolver for migrated screens. Builds emit one self-contained XML document for the existing `{source, data}` envelope, so Android, iOS, and web use the same runtime preflight and rendering paths. [Relo UI delivery contract](../../website/docs/reference/document.mdx) · [Component build design](../../components/README.md)

## Alternatives

| Alternative | How it works | Tradeoff |
| --- | --- | --- |
| Public catalog exports use short names | Export `Button` from `@relo/button` while keeping `RcButton` as a compatibility export. Use `name="Button"` for the common case and `as="CatalogButton"` when using both. | Removes an alias from most screens. Adds a public export naming and migration decision that can follow file imports. |
| XML namespace imports | Declare one `xmlns` prefix for a catalog or a directory of editable components. Use `<ui:Button>` alongside `<Button>`. See [XML namespace imports](#xml-namespace-imports). | Gives every use a visible source prefix and scales to files with many components from one source. Arbitrary unqualified aliases require a named import. |
| XInclude over vendored files | Use `<xi:include href="../components/xml/button/RcButton.xml" />` and keep the included definition’s name. The project pins source through its existing dependency or vendoring tooling. | Uses a standard XML inclusion mechanism. Aliases, duplicate-name handling, and component dependency resolution still need a Relo layer. [XInclude](https://www.w3.org/TR/xinclude/) |
| Pin individual items | Add version-qualified import sources and lock each item and its dependency graph. | Supports independent upgrades and parallel versions. Adds dependency resolution for shared themes, assets, and native requirements. Revisit when a project needs to migrate different screens independently. |

Start with named imports and the project-wide pin. Keep `RcButton` as the existing export so adding imports is independent of renaming the catalog. XML namespace imports can use the same resolver if qualifying component tags proves more useful than listing them individually.

## XML namespace imports

Declare a prefix once and use it on any public component from that source. This follows WPF XAML’s convention of using an XML namespace to expose types from a referenced library. XML defines how prefixes are scoped and resolved. Relo defines which catalog or directory a namespace URI identifies. [WPF namespace mapping](https://learn.microsoft.com/en-us/dotnet/desktop/wpf/advanced/xaml-namespaces-and-namespace-mapping-for-wpf-xaml) · [XML namespace scoping](https://www.w3.org/TR/xml-names/#scoping)

### Import a pinned catalog

```xml
<UI xmlns:ui="urn:relo:registry:relo">
  <ui:Theme>
    <Column>
      <Button title="Cancel" />
      <ui:Button label="Continue" />
    </Column>
  </ui:Theme>
</UI>
```

`urn:relo:registry:relo` identifies the same catalog as `@relo/` in a named import. The project pin selects the installed release, so the namespace URI and tags stay the same across upgrades. The build looks up `Button` in the catalog’s public namespace exports, which map `Button` to `RcButton`, `Theme` to `RcTheme`, and `DialogTrigger` to `RcDialogTrigger`. These are explicit catalog entries, so adding the namespace API can preserve existing definition names and legacy named exports. Each public name must be unique within the catalog namespace. One namespace per catalog keeps it to one declaration, even for multipart components like Dialog.

### Import editable copies

```xml
<UI xmlns:ui="urn:relo:registry:relo"
    xmlns:local="urn:relo:local:ui/components/xml/button">
  <ui:Theme>
    <Column>
      <Button title="Cancel" />
      <ui:Button label="Continue with catalog" />
      <local:RcButton label="Continue with custom styling" />
    </Column>
  </ui:Theme>
</UI>
```

After `relo-components add button`, the local namespace points to the project-relative directory containing the copied `RcButton.xml`. Each standalone `<Component>` directly in that directory exports its declared name. Use `<local:Button>` if the application renames its copy to `Button`. A team can put related templates in one directory and use one prefix for all of them. Subdirectories can have their own namespaces, so two directories can each export `Button`. A project-relative URI keeps the same meaning when a screen moves between directories. Both example URI forms are identifiers interpreted by the build, with local directories constrained to the project root. [Namespaces in XML](https://www.w3.org/TR/xml-names/#ns-decl)

### Names and scope

- **Bind the prefix in the file that uses it.** A root declaration covers the whole file’s XML tree. A narrower declaration covers its subtree. `ui` and `vendor` are interchangeable if they bind the same URI. Component bodies and caller-supplied slot content resolve prefixes in their own source files. [XML namespace scoping](https://www.w3.org/TR/xml-names/#scoping)
- **Keep component namespaces prefixed.** Unqualified built-ins and structural tags retain their ordinary meanings. A default namespace would also qualify unprefixed `UI`, `Column`, and `Fill` in its scope. Component props and directives keep their ordinary unqualified attribute names. [XML namespace defaulting](https://www.w3.org/TR/xml-names/#defaulting)
- **Use a named import for an arbitrary local tag.** A namespace lets a file change `ui:Button` to `catalog:Button` by choosing a different prefix. To call the catalog button plain `<Button>` or `<PrimaryAction>`, use a named import. A hybrid can offer both forms through the same resolver if teams routinely need both.

### Bundle and diagnose

Resolve each qualified tag by its namespace URI and local name, then follow the same dependency graph as named imports. A declaration makes names available. Only used components and their transitive dependencies enter the bundle. If the file uses both the packaged and editable `RcButton`, the bundler treats them as distinct definitions and gives them different emitted names. The emitted XML uses ordinary tag names, so existing clients can render it. `check` reports unknown namespaces or exports at the authored tag and duplicate exports in the source catalog or directory. `prune` follows qualified references so it retains edited copies that screens use.

This option is strongest when a screen uses several components from one catalog or when the reader needs to see the source at each invocation. Named imports are shorter for a single editable file and give the author direct control over the local tag. Both use the same project-wide version pin.
