import { getEngine } from '../core/engine.js';
import type { Plan } from './motion-plan.js';

// DOM paint channels map once to the shared ABI. Padding uses physical
// left/top/right/bottom in the ABI and CSS top/right/bottom/left here.
const channels = [
  0, 1, 2, 3, 4, 5, 9, 10, 11, 12, 17, 18, 19, 20, 13, 14, 15, 16, 6, 7, 8, 27, 28, 22, 23, 24, 21,
  25, 26, 30, 31, 29, 29,
];
export function transition(
  plan: Plan,
  state: {
    initialized: boolean;
    shown: boolean;
    phaseActive?: boolean;
    requested: boolean;
    running: boolean;
    visible: boolean;
  },
) {
  const prior = (state.initialized ? 1 : 0) | (state.shown ? 2 : 0) | (state.phaseActive ? 4 : 0);
  const features =
    (state.requested ? 1 : 0) |
    (!plan.disabled ? 2 : 0) |
    (state.running ? 4 : 0) |
    (state.visible ? 8 : 0) |
    (plan.enter.length ? 16 : 0) |
    (plan.exit.length ? 32 : 0) |
    (plan.enter_target.width !== null || plan.exit_target.width !== null ? 64 : 0) |
    (plan.enter_target.height !== null || plan.exit_target.height !== null ? 128 : 0);
  const words = getEngine().motion_transition(prior, features, plan.mask);
  return {
    phaseActive: !!(words[0] & 4),
    seedEnter: !!(words[1] & 1),
    resetVelocity: !!(words[1] & 2),
    useExit: !!(words[1] & 4),
    settings:
      words[1] & 16 ? plan.exit_settings : words[1] & 8 ? plan.enter_settings : plan.settings,
    selects: (channel: number) => channels[channel] < 30 && !!(words[2] & (1 << channels[channel])),
    animates: (channel: number) =>
      channels[channel] < 30 && !!(words[3] & (1 << channels[channel])),
  };
}
