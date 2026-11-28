// SPDX-License-Identifier: GPL-3.0-only
#ifndef MFL_PACER_H
#define MFL_PACER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MFLPacer MFLPacer;

/*
 * Creates a present-boundary pacer. A target of 0 disables pacing.
 * Wait calls must be serialized on one rendering thread; SetTarget may be
 * called from a controller thread.
 */
MFLPacer *MFLPacerCreate(double targetFPS);
void MFLPacerDestroy(MFLPacer *pacer);

void MFLPacerSetTarget(MFLPacer *pacer, double targetFPS);
double MFLPacerGetTarget(const MFLPacer *pacer);

/*
 * Blocks until the next presentation deadline and returns the number of
 * nanoseconds spent waiting. SetTarget(0) makes subsequent calls return
 * immediately.
 */
uint64_t MFLPacerWait(MFLPacer *pacer);

/*
 * Records when the present hook actually handed a drawable to the game.
 * This lets a new target anchor its first deadline to the previous frame
 * instead of starting a full period after the next drawable request.
 */
void MFLPacerNoteDrawableReturned(MFLPacer *pacer);

/* Clears deadline history, for example after focus returns to a game. */
void MFLPacerReset(MFLPacer *pacer);

#ifdef __cplusplus
}
#endif

#endif
