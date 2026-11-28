// SPDX-License-Identifier: GPL-3.0-only
#include "mfl_pacer.h"

#include <assert.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

static uint64_t NowNS(void) {
    struct timespec value;
    assert(clock_gettime(CLOCK_MONOTONIC_RAW, &value) == 0);
    return (uint64_t)value.tv_sec * 1000000000ULL +
           (uint64_t)value.tv_nsec;
}

static void TestNominalCadence(void) {
    MFLPacer *pacer = MFLPacerCreate(50.0);
    assert(pacer != NULL);

    uint64_t started = NowNS();
    for (int index = 0; index < 11; index++) {
        (void)MFLPacerWait(pacer);
    }
    uint64_t elapsed = NowNS() - started;

    assert(elapsed >= 160000000ULL);
    assert(elapsed <= 330000000ULL);
    assert(fabs(MFLPacerGetTarget(pacer) - 50.0) < 0.01);
    printf("nominal_50hz elapsed_ms=%.3f PASS\n", elapsed / 1000000.0);
    MFLPacerDestroy(pacer);
}

static void TestDriftRecovery(void) {
    MFLPacer *pacer = MFLPacerCreate(100.0);
    assert(pacer != NULL);

    uint64_t started = NowNS();
    for (int index = 0; index < 21; index++) {
        (void)MFLPacerWait(pacer);
    }
    uint64_t elapsed = NowNS() - started;

    assert(elapsed >= 160000000ULL);
    assert(elapsed <= 310000000ULL);
    printf("drift_100hz elapsed_ms=%.3f PASS\n", elapsed / 1000000.0);
    MFLPacerDestroy(pacer);
}

static void TestDynamicDisable(void) {
    MFLPacer *pacer = MFLPacerCreate(120.0);
    assert(pacer != NULL);

    (void)MFLPacerWait(pacer);
    MFLPacerSetTarget(pacer, 0.0);
    assert(MFLPacerGetTarget(pacer) == 0.0);

    uint64_t started = NowNS();
    uint64_t waited = MFLPacerWait(pacer);
    uint64_t elapsed = NowNS() - started;
    assert(waited == 0);
    assert(elapsed < 30000000ULL);

    MFLPacerSetTarget(pacer, 10.0);
    assert(fabs(MFLPacerGetTarget(pacer) - 10.0) < 0.01);
    printf("dynamic_disable elapsed_us=%.3f PASS\n", elapsed / 1000.0);
    MFLPacerDestroy(pacer);
}

typedef struct {
    MFLPacer *pacer;
    uint64_t elapsedNS;
} InterruptTestContext;

static void *RunInterruptTest(void *argument) {
    InterruptTestContext *context = argument;
    uint64_t started = NowNS();
    (void)MFLPacerWait(context->pacer);
    context->elapsedNS = NowNS() - started;
    return NULL;
}

static void TestTargetChangeInterruptsWait(void) {
    MFLPacer *pacer = MFLPacerCreate(10.0);
    assert(pacer != NULL);

    InterruptTestContext context = {
        .pacer = pacer,
        .elapsedNS = 0
    };
    pthread_t thread;
    assert(pthread_create(&thread, NULL, RunInterruptTest, &context) == 0);
    usleep(50000);

    MFLPacerSetTarget(pacer, 0.0);
    assert(pthread_join(thread, NULL) == 0);

    assert(context.elapsedNS >= 30000000ULL);
    assert(context.elapsedNS < 100000000ULL);
    printf("interrupt_10_to_off elapsed_ms=%.3f PASS\n",
           context.elapsedNS / 1000000.0);
    MFLPacerDestroy(pacer);
}

static void TestFirstFrameAnchor(void) {
    MFLPacer *pacer = MFLPacerCreate(0.0);
    assert(pacer != NULL);
    (void)MFLPacerWait(pacer);
    MFLPacerNoteDrawableReturned(pacer);
    usleep(5000);
    MFLPacerSetTarget(pacer, 10.0);
    uint64_t started = NowNS();
    (void)MFLPacerWait(pacer);
    uint64_t elapsed = NowNS() - started;
    /* A 10 FPS period is 100 ms.  Anchoring to the previous drawable
       should wait roughly 95 ms, not a fresh 100 ms. */
    assert(elapsed >= 70000000ULL);
    assert(elapsed <= 99000000ULL);
    printf("first_frame_anchor elapsed_ms=%.3f PASS\n", elapsed / 1000000.0);
    MFLPacerDestroy(pacer);
}

static void *RetargetThread(void *context) {
    MFLPacer *pacer = (MFLPacer *)context;
    usleep(5000);
    MFLPacerSetTarget(pacer, 20.0);
    return NULL;
}

static void TestRetargetDuringWait(void) {
    MFLPacer *pacer = MFLPacerCreate(10.0);
    assert(pacer != NULL);
    pthread_t thread;
    assert(pthread_create(&thread, NULL, RetargetThread, pacer) == 0);
    uint64_t started = NowNS();
    (void)MFLPacerWait(pacer);
    uint64_t elapsed = NowNS() - started;
    /* 10 FPS -> 20 FPS after 5 ms should finish around 50 ms, not 100 ms. */
    assert(elapsed >= 30000000ULL);
    assert(elapsed <= 90000000ULL);
    printf("retarget_10_to_20 elapsed_ms=%.3f PASS\n", elapsed / 1000000.0);
    pthread_join(thread, NULL);
    MFLPacerDestroy(pacer);
}

int main(void) {
    TestNominalCadence();
    TestDriftRecovery();
    TestDynamicDisable();
    TestTargetChangeInterruptsWait();
    TestFirstFrameAnchor();
    TestRetargetDuringWait();
    puts("mfl_pacer_tests: all tests passed");
    return 0;
}
