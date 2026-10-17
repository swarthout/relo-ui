import React, { StrictMode, createContext, useContext, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { ReloUI, RemoteDocument, nativeProps, literal } from '@relo-ui/web';
import { RemoteView, useRemoteSession, reactComponent } from '@relo-ui/react';
import { z } from 'zod';

const runtime = await ReloUI.create();
const AccountContext = createContext('missing provider');
const RatingProps = nativeProps({ value: literal.number(z.number().min(0).max(5)) });
function StarRating({ value, onChange }: { value: number; onChange: (value: number) => void }) {
  const account = useContext(AccountContext);
  return (
    <label>
      Rating for {account}
      <input
        aria-label="React rating"
        type="range"
        min="0"
        max="5"
        value={value}
        onChange={(event) => onChange(event.currentTarget.valueAsNumber)}
      />
    </label>
  );
}
runtime
  .component(
    'Rating',
    reactComponent({
      props: RatingProps,
      render: (props, context) => (
        <StarRating {...props} onChange={(value) => context.emit('change', { value })} />
      ),
    }),
  )
  .event('change');
const document = RemoteDocument.create({
  source: `<Column state="{rating:3}" class="p-4 gap-3"><Text text="Custom React component"/><Rating model="rating"/><Text bind-text="rating == 3 ? 'Initial rating' : 'Rating changed'"/></Column>`,
});
const sessions: import('@relo-ui/web').RemoteSession[] = [];
const original = runtime.session.bind(runtime);
runtime.session = (value) => {
  const session = original(value);
  sessions.push(session);
  return session;
};
function Settings() {
  const { session, error } = useRemoteSession(runtime, { document });
  if (error) return <p role="alert">{error.message}</p>;
  return session ? <RemoteView session={session} style={{ width: 480 }} /> : <p>Loading</p>;
}
function App() {
  const [shown, setShown] = useState(true),
    [count, setCount] = useState(0);
  return (
    <AccountContext.Provider value="Scott">
      <h1>React hosting</h1>
      <button onClick={() => setCount(count + 1)}>Host rerender {count}</button>
      <button onClick={() => setShown(!shown)}>Toggle route</button>
      {shown && <Settings />}
    </AccountContext.Provider>
  );
}
createRoot(window.document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
Object.assign(window, { reactDemo: { runtime, sessions } });
