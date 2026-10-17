import { z } from 'zod';
import { type ReloUI, nativeProps, literal } from '@relo-ui/web';
import { reactComponent } from '@relo-ui/react';

// Compile-time API checks; this function is never invoked by browser tests.
function checkInferredRegistrations(runtime: ReloUI) {
  runtime.action(
    'account.save',
    { input: z.strictObject({ name: z.string() }), output: z.string() },
    (input) => {
      const name: string = input.name;
      // @ts-expect-error Runtime validators must infer a concrete input, not any.
      input.missing;
      return name;
    },
  );
  const props = nativeProps({ value: literal.number(z.number()) });
  runtime.component(
    'Rating',
    reactComponent({
      props,
      render: (input) => {
        const value: number = input.value;
        // @ts-expect-error Native props must retain their inferred numeric type.
        const wrong: string = input.value;
        return value;
      },
    }),
  );
}
void checkInferredRegistrations;
