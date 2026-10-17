import React, {
  Component,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  useSyncExternalStore,
  type ReactNode,
  type CSSProperties,
} from 'react';
import { createPortal } from 'react-dom';
import { createRoot } from 'react-dom/client';
import {
  RemoteSurface,
  asError,
  type ReloRuntime,
  type RemoteDocument,
  type RemoteSession,
  type ActionError,
  type PropsDecoder,
  type ComponentContext,
  type ComponentDefinition,
  type ComponentHost,
  type DomAdapter,
  type MountOptions,
} from '@relo-ui/web';

export const reactHostKey = Symbol.for('relo-ui.react-host');
let nextPortal = 0;
interface PortalItem {
  id: number;
  element: HTMLElement;
  props: unknown;
  render: (props: any, context: ComponentContext) => ReactNode;
  context: ComponentContext;
}
class PortalStore {
  private items: readonly PortalItem[] = [];
  private listeners = new Set<() => void>();
  snapshot = () => this.items;
  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  };
  set(item: PortalItem) {
    const previous = this.items.find((value) => value.id === item.id);
    if (previous?.props === item.props) return;
    this.items = [...this.items.filter((value) => value.id !== item.id), item];
    this.listeners.forEach((listener) => listener());
  }
  remove(id: number) {
    this.items = this.items.filter((item) => item.id !== id);
    this.listeners.forEach((listener) => listener());
  }
}
class AdapterBoundary extends Component<
  { children: ReactNode; context: ComponentContext },
  { failed: boolean }
> {
  state = { failed: false };
  static getDerivedStateFromError() {
    return { failed: true };
  }
  componentDidCatch(error: unknown) {
    this.props.context.report(error);
  }
  render() {
    return this.state.failed ? (
      <span role="alert">Unable to render component</span>
    ) : (
      this.props.children
    );
  }
}
function AdapterRender({ item }: { item: PortalItem }) {
  useLayoutEffect(() => {
    item.context.requestLayout();
  });
  return item.render(item.props, item.context);
}
function PortalOutlet({ store }: { store: PortalStore }) {
  const items = useSyncExternalStore(store.subscribe, store.snapshot, store.snapshot);
  return (
    <>
      {items.map((item) =>
        createPortal(
          <AdapterBoundary context={item.context}>
            <AdapterRender item={item} />
          </AdapterBoundary>,
          item.element,
          item.id,
        ),
      )}
    </>
  );
}
/** For imperative DOM hosts: one React root per surface, with explicit providers. */
export function createReactHost(
  options: { wrap?: (children: ReactNode) => ReactNode } = {},
): ComponentHost {
  const store = new PortalStore();
  const root = createRoot(document.createElement('div'));
  const outlet = <PortalOutlet store={store} />;
  root.render(options.wrap ? options.wrap(outlet) : outlet);
  return { context: store, dispose: () => root.unmount() };
}
export function reactComponent<P>(options: {
  props: PropsDecoder<P>;
  render: (props: P, context: ComponentContext) => ReactNode;
}): ComponentDefinition<P, DomAdapter<P>> {
  return {
    props: options.props,
    host: { key: reactHostKey, create: createReactHost },
    create(context) {
      const store = context.host as PortalStore,
        element = document.createElement('div'),
        id = ++nextPortal;
      return {
        element,
        update(props) {
          store.set({ id, element, props, render: options.render, context });
        },
        dispose() {
          store.remove(id);
        },
      };
    },
  };
}

export interface RemoteViewProps extends Omit<MountOptions, 'componentHosts'> {
  className?: string;
  style?: CSSProperties;
  onError?: (error: ActionError) => void;
}
export function RemoteView({ session, className, style, onError, ...options }: RemoteViewProps) {
  const container = useRef<HTMLDivElement>(null),
    surface = useRef<RemoteSurface>(null);
  const [store] = useState(() => new PortalStore());
  const callback = useRef(onError);
  callback.current = onError;
  useLayoutEffect(() => {
    let mounted: RemoteSurface;
    try {
      mounted = new RemoteSurface(container.current!, {
        ...options,
        session,
        componentHosts: new Map([[reactHostKey, store]]),
      });
      surface.current = mounted;
    } catch (error) {
      if (callback.current) callback.current(asError(error));
      else session.report(error);
      return;
    }
    return () => {
      mounted.detach();
      surface.current = null;
    };
  }, [session, store]);
  useLayoutEffect(() => {
    if (surface.current) {
      Object.assign(surface.current.options, options);
      surface.current.element.dir = options.direction ?? 'ltr';
      surface.current.render(session.graph);
    }
  }, [
    session,
    options.sizing,
    options.theme,
    options.tokens,
    options.direction,
    options.imageAllowed,
    options.imageLoader,
    options.imageBaseUrl,
  ]);
  return (
    <>
      <div ref={container} className={className} style={style} />
      <PortalOutlet store={store} />
    </>
  );
}

export function useRemoteSession(
  runtime: ReloRuntime,
  options: { document: RemoteDocument },
): { session?: RemoteSession; error?: ActionError } {
  const [state, setState] = useState<{
    owner?: ReloRuntime;
    session?: RemoteSession;
    error?: ActionError;
  }>({});
  useEffect(() => {
    let session: RemoteSession;
    try {
      session = runtime.session(options.document);
    } catch (error) {
      setState({ owner: runtime, error: asError(error) });
      return;
    }
    const unsubscribe = session.onError((error) =>
      setState((previous) => ({ ...previous, error })),
    );
    setState({ owner: runtime, session });
    return () => {
      unsubscribe();
      session.close();
    };
  }, [runtime]);
  useEffect(() => {
    const session = state.session;
    if (
      !session ||
      session.isClosed ||
      state.owner !== runtime ||
      session.document === options.document
    )
      return;
    try {
      session.replace(options.document);
      setState({ owner: runtime, session });
    } catch (error) {
      setState({ owner: runtime, session, error: asError(error) });
    }
  }, [runtime, options.document, state.session]);
  return state.owner === runtime ? { session: state.session, error: state.error } : {};
}
