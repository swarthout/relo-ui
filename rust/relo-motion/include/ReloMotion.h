#ifndef RELO_MOTION_H
#define RELO_MOTION_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
char *relo_motion_compile(const char *source, uint32_t states, uint32_t reduced);
void relo_motion_free(char *value);
/* Trusted native-owned storage: count <= 1024, each row contains 32 doubles.
 * Row layout is documented in relo-core/src/motion.rs; seconds and logical units.
 * Sampling/retargeting allocate nothing. Caller samples the previous trajectory
 * before writing new settings and retargeting at the same monotonic timestamp.
 */
uint32_t relo_motion_sample(double *rows, uint32_t count, double now);
void relo_motion_transition(uint32_t state, uint32_t features, uint32_t mask, uint32_t *output);
void relo_motion_retarget(double *row, double target, double now, uint32_t animated);
void relo_motion_rebase(double *row, double delta, double now, uint32_t animated);
void relo_motion_color(double *rgba);
#ifdef __cplusplus
}
#endif
#endif
