// SPDX-License-Identifier: GPL-3.0-only
#include "mfl_pacer.h"

#include <mach/mach_time.h>
#include <stdatomic.h>
#include <stdlib.h>

#define MFL_WAIT_SLICE_NS 1000000ULL

struct MFLPacer {
    _Atomic(uint64_t) targetPeriodNS;
    uint64_t observedPeriodNS;
    uint64_t nextDeadlineTicks;
    uint64_t lastDrawableReturnTicks;
    mach_timebase_info_data_t timebase;
};

static uint64_t MFLNSFromTick(const MFLPacer *pacer, uint64_t ticks) {
    long double value =
        (long double)ticks * (long double)pacer->timebase.numer /
        (long double)pacer->timebase.denom;
    return value > 0 ? (uint64_t)(value + 0.5L) : 0;
}

static uint64_t MFLTickFromNS(const MFLPacer *pacer, uint64_t nanoseconds) {
    long double value =
        (long double)nanoseconds * (long double)pacer->timebase.denom /
        (long double)pacer->timebase.numer;
    return value > 0 ? (uint64_t)(value + 0.5L) : 0;
}

static uint64_t MFLPeriodFromFPS(double targetFPS) {
    if (!(targetFPS > 0.0)) {
        return 0;
    }

    /* Keep absurd controller input from creating a zero-duration deadline. */
    if (targetFPS > 1000000.0) {
        targetFPS = 1000000.0;
    }

    long double period = 1000000000.0L / (long double)targetFPS;
    if (period < 1.0L) {
        return 1;
    }
    return (uint64_t)(period + 0.5L);
}

MFLPacer *MFLPacerCreate(double targetFPS) {
    MFLPacer *pacer = calloc(1, sizeof(*pacer));
    if (pacer == NULL) {
        return NULL;
    }

    mach_timebase_info(&pacer->timebase);
    atomic_init(&pacer->targetPeriodNS, MFLPeriodFromFPS(targetFPS));
    return pacer;
}

void MFLPacerDestroy(MFLPacer *pacer) {
    free(pacer);
}

void MFLPacerSetTarget(MFLPacer *pacer, double targetFPS) {
    if (pacer == NULL) {
        return;
    }
    atomic_store_explicit(
        &pacer->targetPeriodNS,
        MFLPeriodFromFPS(targetFPS),
        memory_order_release
    );
}

double MFLPacerGetTarget(const MFLPacer *pacer) {
    if (pacer == NULL) {
        return 0.0;
    }

    uint64_t period = atomic_load_explicit(
        &pacer->targetPeriodNS,
        memory_order_acquire
    );
    return period == 0 ? 0.0 : 1000000000.0 / (double)period;
}

uint64_t MFLPacerWait(MFLPacer *pacer) {
    if (pacer == NULL) {
        return 0;
    }

    uint64_t periodNS = atomic_load_explicit(
        &pacer->targetPeriodNS,
        memory_order_acquire
    );
    if (periodNS == 0) {
        pacer->observedPeriodNS = 0;
        pacer->nextDeadlineTicks = 0;
        return 0;
    }

    uint64_t periodTicks = MFLTickFromNS(pacer, periodNS);
    if (periodTicks == 0) {
        periodTicks = 1;
    }

    uint64_t now = mach_absolute_time();

    /*
     * A target change starts a fresh cadence. This avoids carrying a deadline
     * from 60 FPS into 10 FPS (or vice versa) and producing one bad interval.
     */
    if (pacer->observedPeriodNS != periodNS ||
        pacer->nextDeadlineTicks == 0) {
        pacer->observedPeriodNS = periodNS;
        uint64_t base = pacer->lastDrawableReturnTicks;
        if (base == 0 || base > now) {
            base = now;
        }
        uint64_t deadline = base + periodTicks;
        if (deadline <= now) {
            deadline = now;
        }
        pacer->nextDeadlineTicks = deadline;
    }

    uint64_t scheduled = pacer->nextDeadlineTicks;
    const uint64_t lateTolerance = periodTicks / 8;
    if (now > scheduled + lateTolerance) {
        /* Only a substantial lateness resets the cadence; small jitter
           should not shift the phase and create a longer interval. */
        scheduled = now + periodTicks;
    }

    uint64_t waitStarted = mach_absolute_time();
    while (1) {
        uint64_t currentPeriod = atomic_load_explicit(
            &pacer->targetPeriodNS,
            memory_order_acquire
        );
        if (currentPeriod != periodNS) {
            if (currentPeriod == 0) {
                pacer->observedPeriodNS = 0;
                pacer->nextDeadlineTicks = 0;
                return MFLNSFromTick(
                    pacer,
                    mach_absolute_time() - waitStarted
                );
            }
            periodNS = currentPeriod;
            periodTicks = MFLTickFromNS(pacer, periodNS);
            if (periodTicks == 0) periodTicks = 1;
            uint64_t base = pacer->lastDrawableReturnTicks;
            uint64_t nowAfterChange = mach_absolute_time();
            if (base == 0 || base > nowAfterChange) {
                base = nowAfterChange;
            }
            uint64_t deadline = base + periodTicks;
            if (deadline <= nowAfterChange) {
                deadline = nowAfterChange;
            }
            pacer->observedPeriodNS = periodNS;
            pacer->nextDeadlineTicks = deadline;
            scheduled = deadline;
            uint64_t tolerance = periodTicks / 8;
            if (nowAfterChange > scheduled + tolerance) {
                scheduled = nowAfterChange + periodTicks;
            }
            continue;
        }

        uint64_t now = mach_absolute_time();
        if (now >= scheduled) {
            break;
        }
        uint64_t remainingNS = MFLNSFromTick(pacer, scheduled - now);
        uint64_t sliceNS =
            remainingNS < MFL_WAIT_SLICE_NS ? remainingNS : MFL_WAIT_SLICE_NS;
        uint64_t sliceTicks = MFLTickFromNS(pacer, sliceNS);
        uint64_t wakeAt = now + (sliceTicks > 0 ? sliceTicks : 1);
        if (wakeAt > scheduled) {
            wakeAt = scheduled;
        }
        (void)mach_wait_until(wakeAt);
    }
    uint64_t waitFinished = mach_absolute_time();

    uint64_t next = scheduled + periodTicks;
    if (waitFinished > next) {
        next = waitFinished + periodTicks;
    }
    pacer->nextDeadlineTicks = next;

    if (waitFinished <= waitStarted) {
        return 0;
    }
    return MFLNSFromTick(pacer, waitFinished - waitStarted);
}

void MFLPacerNoteDrawableReturned(MFLPacer *pacer) {
    if (pacer != NULL) {
        pacer->lastDrawableReturnTicks = mach_absolute_time();
    }
}

void MFLPacerReset(MFLPacer *pacer) {
    if (pacer == NULL) {
        return;
    }
    pacer->observedPeriodNS = 0;
    pacer->nextDeadlineTicks = 0;
    pacer->lastDrawableReturnTicks = 0;
}
