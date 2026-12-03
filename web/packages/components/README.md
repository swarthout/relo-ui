# @relo-ui/components

Browser support services and native adapters for the existing copied XML library.

```sh
npm install --save-exact @relo-ui/web@0.1.0-rc.1 @relo-ui/components@0.1.0-rc.1
```

```ts
import { installComponents } from '@relo-ui/components';
installComponents(runtime); // before creating sessions
```

Registers calendar projection, selection, query matching, toast reducers, a
single-buffer OTP editor and visibility-aware notification timers. XML definitions
remain shared and application-owned through the existing Components copy/build
CLI; this package does not fork or automatically install those definitions.
Calendar inputs explicitly supply month, locale, week start, today and optional
bounds; no hidden device timezone is used. Localized labels follow browser Intl,
while date identities and selection/reducer behavior follow native contracts.

`ReloUIComponents.install(runtime)` is an alias for `installComponents(runtime)`.
`validator(decode)` wraps a synchronous decoder as Standard Schema. A decoder
returns a value or throws on invalid input. `jsonSchema` validates and snapshots
a JSON value for a host action's input or output.
