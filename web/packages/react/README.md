# @relo-ui/react

Optional React integration for `@relo-ui/web`. Built-in Relo primitives use the
same DOM renderer as framework-independent applications.

```sh
npm install --save-exact @relo-ui/web@0.1.0-rc.1 @relo-ui/react@0.1.0-rc.1
```

```tsx
const { session, error } = useRemoteSession(runtime, { document });
if (error) return <ErrorPanel error={error}/>;
return session ? <RemoteView session={session}/> : <Loading/>;
```

Initialize the runtime and register capabilities before rendering your routes.
Keep compiled documents stable in route loaders/query owners. The hook owns the
session and closes it on final unmount. Changing the document explicitly replaces
it; data refreshes use `session.updateData`. `RemoteView` alone only attaches and
detaches an externally owned session, allowing navigation/back-stack retention.
All resource creation uses committed lifecycle work and supports Strict Mode.

`reactComponent({props, render})` adapts ordinary React props/callbacks to declared
Relo events. Portals under `RemoteView` retain surrounding React context. An
imperative DOM mount gets one isolated adapter root per surface. Use
`createReactHost({wrap})` and `reactHostKey` in `componentHosts` for explicit
providers; dispose that externally supplied host when its owner is discarded.
Do not mutate DOM subtrees owned by React. Hooks belong inside your normal
components, not the registration's render callback. Imports are server-safe;
live surfaces render on the client and are not remotely hydrated.

For an SSR framework, keep the document envelope as plain data on the server,
initialize `ReloUI.create({wasmUrl})` in a client effect, and only then call
`RemoteDocument.create` and render the session owner. The package test exercises
this pattern in an Astro `client:load` island under a server-rendered shell.
