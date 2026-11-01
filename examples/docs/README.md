# Focused documentation examples

Each XML file teaches one API or closely related behavior. `catalog.json` records
its title, topic, initial data, lesson, and reference destination. The documents
are shared source, not copies of backend/platform templates. Fieldtrip and Sidequest
remain the complete application examples.

Prefer primitives until a library component is the subject. Use one primary
interaction and keep prerequisite code small. Define local teaching components
inline in a self-contained UI document; examples using Rc* components are assembled
with the existing Components CLI during web export. Host actions use bundled
preview mocks (account.save echoes a valid name).

The website expands static snippets from these same files. XML edits reset local
state; Data.json edits retain compatible instances. Definitions.xml exposes the
included definitions separately. The playground groups examples by catalog topic.

From the repository root:

```sh
scripts/docs build
scripts/docs validate
scripts/docs test
scripts/docs browser-test
scripts/ios core-test --filter DocumentationExamplesTests
scripts/android test
```

Portable validation checks all exported examples. The browser suite mounts every
example and checks representative interactions; core facade tests prepare and
interact with the primitive-only corpus on Android/Apple. Library assembly and
rendering are covered in browser checks. These checks do not replace native
layout/accessibility review for new platform-specific behavior.
