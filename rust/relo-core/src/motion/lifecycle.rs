//! Presence and channel policy, independent of native appearance and clocks.
//! Hosts pass measured targets to the existing allocation-free sampler. They
//! never implement enter/exit eligibility or decide how an interruption seeds.

/// Stable channel ordering for the native sampler ABI. DOM adapts its paint
/// ordering at its boundary; adding a channel does not change utility masks.
pub const CHANNEL_MASKS: [u32; 30] = [
    2, 4, 4, 4, 4, 4, 8, 16, 32, 1, 1, 1, 1, 17, 17, 17, 17, 1, 1, 1, 1, 128, 128, 128, 128, 128,
    128, 64, 64, 256,
];

/// Small value-state ABI. These bits are internal to the SDKs, not documents.
pub const INITIALIZED: u32 = 1;
pub const SHOWN: u32 = 2;
pub const PHASE_ACTIVE: u32 = 4;
pub const REQUESTED: u32 = 1;
pub const ENABLED: u32 = 2;
pub const RUNNING: u32 = 4;
pub const VISIBLE: u32 = 8;
pub const ENTER: u32 = 16;
pub const EXIT: u32 = 32;
pub const WIDTH_ENDPOINT: u32 = 64;
pub const HEIGHT_ENDPOINT: u32 = 128;

pub const SEED_ENTER: u32 = 1;
pub const RESET_VELOCITY: u32 = 2;
pub const USE_EXIT: u32 = 4;
pub const ENTER_SETTINGS: u32 = 8;
pub const EXIT_SETTINGS: u32 = 16;
pub const HEIGHT_REVEAL: u32 = 32;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Decision {
    pub state: u32,
    pub actions: u32,
    pub eligible: u32,
    pub animated: u32,
}
impl Decision {
    pub fn words(self) -> [u32; 4] {
        [self.state, self.actions, self.eligible, self.animated]
    }
}

pub fn transition(state: u32, features: u32, mask: u32) -> Decision {
    let first = state & INITIALIZED == 0;
    let requested = features & REQUESTED != 0;
    let changed = !first && (state & SHOWN != 0) != requested;
    let enabled = features & ENABLED != 0;
    let enter = features & ENTER != 0;
    let exit = features & EXIT != 0;
    let lifecycle = enter || exit;
    let phase = state & PHASE_ACTIVE != 0 || first && requested && enter || changed && lifecycle;
    let seed = enabled && requested && enter && (first || changed && features & RUNNING == 0);
    let mut actions = 0;
    if seed {
        actions |= SEED_ENTER;
    }
    if seed && !first {
        actions |= RESET_VELOCITY;
    }
    if !requested && exit {
        actions |= USE_EXIT;
    }
    if !requested {
        actions |= EXIT_SETTINGS;
    } else if first || changed || phase {
        actions |= ENTER_SETTINGS;
    }
    if first && !requested || changed {
        actions |= HEIGHT_REVEAL;
    }
    let mut eligible = 0;
    let mut animated = 0;
    for (channel, bit) in CHANNEL_MASKS.iter().enumerate() {
        let selected = mask & bit != 0;
        let lifecycle_channel = lifecycle
            && (channel <= 20
                || channel == 27 && features & WIDTH_ENDPOINT != 0
                || channel == 28 && features & HEIGHT_ENDPOINT != 0);
        if selected || lifecycle_channel {
            eligible |= 1 << channel;
            if enabled
                && (selected || phase)
                && (!first || lifecycle)
                && (features & VISIBLE != 0 || changed || phase && !requested)
            {
                animated |= 1 << channel;
            }
        }
    }
    Decision {
        state: INITIALIZED
            | if requested { SHOWN } else { 0 }
            | if phase { PHASE_ACTIVE } else { 0 },
        actions,
        eligible,
        animated,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn ordinary_initial_mount_snaps_and_updates_animate_selected_channels() {
        assert_eq!(transition(0, REQUESTED | ENABLED | VISIBLE, 64).animated, 0);
        let next = transition(INITIALIZED | SHOWN, REQUESTED | ENABLED | VISIBLE, 64);
        assert_eq!(next.animated, (1 << 27) | (1 << 28));
    }
    #[test]
    fn interrupted_exit_preserves_samples_and_velocity() {
        let hide = transition(INITIALIZED | SHOWN, ENABLED | EXIT, 64);
        assert_ne!(hide.actions & USE_EXIT, 0);
        assert_ne!(hide.state & PHASE_ACTIVE, 0);
        let reverse = transition(
            hide.state,
            REQUESTED | ENABLED | ENTER | RUNNING | VISIBLE,
            64,
        );
        assert_eq!(reverse.actions & (SEED_ENTER | RESET_VELOCITY), 0);
        assert_ne!(reverse.animated & (1 << 28), 0);
        let settled = transition(INITIALIZED, REQUESTED | ENABLED | ENTER | VISIBLE, 64);
        assert_eq!(
            settled.actions & (SEED_ENTER | RESET_VELOCITY),
            SEED_ENTER | RESET_VELOCITY
        );
    }
    #[test]
    fn reduced_motion_snaps_every_channel_without_losing_presence() {
        for state in 0..8 {
            for requested in [0, REQUESTED] {
                let next = transition(state, requested | ENTER | EXIT | VISIBLE, 511);
                assert_eq!(next.animated, 0);
                assert_eq!(next.actions & SEED_ENTER, 0);
                assert_eq!(next.state & SHOWN != 0, requested != 0);
            }
        }
    }
    #[test]
    fn lifecycle_size_endpoints_do_not_select_spacing_or_control_values() {
        let next = transition(
            0,
            REQUESTED | ENABLED | VISIBLE | ENTER | HEIGHT_ENDPOINT,
            0,
        );
        assert_ne!(next.animated & (1 << 28), 0);
        assert_eq!(next.eligible & ((1 << 27) | (1 << 29) | (1 << 21)), 0);
    }
}
