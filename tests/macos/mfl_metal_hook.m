// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <GameController/GameController.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <Carbon/Carbon.h>
#import <objc/runtime.h>

#include <errno.h>
#include <dlfcn.h>
#include <math.h>
#include <limits.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <time.h>
#include <unistd.h>

#include "mfl_pacer.h"
#include "mfl_paths.h"
#import "mfl_control.h"
#import <ApplicationServices/ApplicationServices.h>


static MFLPacer *gPacer;
static MFLControlServer *gControlServer;
static dispatch_source_t gStatsTimer;
static _Atomic(uint64_t) gControlSeq;
static _Atomic(uint64_t) gLastAppliedCommandSeq;
static _Atomic(uint64_t) gGamepadEventCount;
static dispatch_source_t gConfigWatchSource;
static dispatch_source_t gConfigHealthTimer;
static uint64_t gConfigSelfWriteUntilNS;
static time_t gConfigMtimeSec;
static long gConfigMtimeNSec;
static int gHasConfigMtime;
static _Atomic(int) gDiagnosticsEnabled;
static int gApplyingConfig;
static NSString *gPluginConfigPath;
static IMP gOriginalNextDrawable;
static double gMinimumWidth;
static double gMinimumHeight;
static char gControlPath[PATH_MAX];
static pthread_mutex_t gStatusMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t gStatusSourceMutex = PTHREAD_MUTEX_INITIALIZER;
static char gPendingStatusSource[128] = "unknown";
static _Atomic(int) gStatusWriteScheduled;
static pthread_mutex_t gGamepadMutex = PTHREAD_MUTEX_INITIALIZER;
static dispatch_queue_t gTelemetryQueue;
static _Atomic(uint64_t) gNextDrawableCalls;
static _Atomic(uint64_t) gLimitedCalls;
static _Atomic(uint64_t) gTotalWaitNS;
static _Atomic(uint64_t) gLastWaitNS;
static _Atomic(uint64_t) gLastWidth;
static _Atomic(uint64_t) gLastHeight;
static uint64_t gLastStatusWriteNS;
static _Atomic(uint64_t) gGamepadLimitOnCount;
static _Atomic(uint64_t) gGamepadLimitOffCount;
static _Atomic(uint64_t) gGamepadShortLimitCount;
static _Atomic(uint64_t) gGamepadEdgeCount;
static _Atomic(uint64_t) gGamepadPollEdgeCount;
static int gGamepadConnected;
static int gBoundButtonAvailable;
static _Atomic(int) gGamepadCaptureMode;
static _Atomic(uint64_t) gGamepadCaptureDeadlineNS;
static _Atomic(int) gGamepadShortcutEnabled = 0;
static _Atomic(int) gKeyboardShortcutEnabled = 0;
static _Atomic(int) gKeyboardPermissionRequested = 0;
typedef struct {
    _Atomic(int) pending;
    _Atomic(int) persistent;
    _Atomic(uint64_t) maxDeadlineNS;
    _Atomic(uint64_t) longDeadlineNS;
} MFLPressBehaviorState;

static MFLPressBehaviorState gGamepadBehavior;
static MFLPressBehaviorState gKeyboardBehavior;
static _Atomic(int) gPressBehaviorMode;
static _Atomic(uint64_t) gMaxPressDurationNS;
static _Atomic(int) gLongHoldEnabled;
static _Atomic(uint64_t) gLongHoldDurationNS;
static _Atomic(int) gBoundWasPressed;
static uint64_t gLastBoundEdgeNS;
static double gLastEdgeIntervalMS;
static double gAverageEdgeIntervalMS;
static double gMinimumEdgeIntervalMS;
static double gMaximumEdgeIntervalMS;
static uint64_t gEdgeIntervalSamples;
static uint64_t gLastOnEdgeNS;
static uint64_t gLastOffEdgeNS;
static double gLastOnDurationMS;
static double gLastOffDurationMS;
static double gAverageOnDurationMS;
static double gAverageOffDurationMS;
static uint64_t gOnDurationSamples;
static uint64_t gOffDurationSamples;
static char gGamepadName[256];
static char gGamepadBoundButton[256] = "(none)";
static GCController *gCachedController;
static NSDictionary<NSString *, GCControllerButtonInput *> *gCachedButtons;
static GCControllerButtonInput *gCachedMappedButton;
static id<GCButtonElement> gCachedUnmappedButton;
static int gControllerCacheDirty = 1;
static GCController *gGamepadEventController;
static GCControllerLiveInput *gGamepadEventInput;
static dispatch_queue_t gGamepadEventQueue;
static dispatch_source_t gGamepadBehaviorTimer;
static char gGamepadEventStatus[64] = "inactive";
static id gGamepadNotificationTokens[3];
static _Atomic(int) gBoundPressedAtomic;
static double gGamepadFallbackPollMS = 10.0;
static double gSelectedFPS = 10.0;
static UInt32 gKeyboardKeyCode = 0;
static UInt32 gKeyboardCarbonModifiers = 0;
static char gKeyboardShortcutDisplay[128] = "(none)";
static char gKeyboardEventStatus[64] = "disabled";
static _Atomic(int) gKeyboardCaptureMode;
static _Atomic(int) gKeyboardShortcutHeld;
static id gKeyboardCaptureMonitor;
static CFMachPortRef gCGEventTap;
static CFRunLoopRef gCGEventTapRunLoop;
static pthread_t gKeyboardTapThread;
static int gKeyboardTapThreadRunning;

static void MFLInstallCGEventTap(void);
static void MFLCancelAllPressBehaviors(void);
static void MFLHandleBoundButtonState(BOOL pressed, uint64_t now);
static void MFLCheckShortPressDeadlines(uint64_t now);
static void MFLSetGamepadMonitoringEnabled(int enabled);
static void MFLSetKeyboardMonitoringEnabled(int enabled);
static void MFLAttachGamepadEventSource(GCController *controller);
static void MFLDetachGamepadEventSource(void);
static void MFLEnsureGamepadBehaviorTimer(void);
static void MFLStopGamepadBehaviorTimer(void);
static void MFLInstallGamepadNotifications(void);
static void MFLToggleLimit(const char *source);
static void MFLControlStart(void);
static void MFLControlBroadcastState(NSString *source);
static void MFLApplyControlCommand(NSDictionary *message);
static void MFLSetGamepadBinding(NSString *name);
static void MFLSetKeyboardShortcut(UInt32 keyCode, UInt32 modifiers,
                                  NSString *display);
static void MFLoadConfigFromDisk(void);
static void MFLPersistConfig(void);

static uint64_t MFLNowNS(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static void MFLWriteStatus(const char *source) {
    char path[MFL_CONTROL_PATH_LENGTH];
    char legacyPath[MFL_CONTROL_PATH_LENGTH];
    if (!MFLDiagnosticsPath(path, sizeof(path))) {
        return;
    }
    if (MFLStatusPath(legacyPath, sizeof(legacyPath))) {
        unlink(legacyPath);
    }
    if (atomic_load(&gDiagnosticsEnabled) == 0) {
        return;
    }
    char logDirectory[MFL_CONTROL_PATH_LENGTH];
    if (MFLDiagnosticsDirectoryPath(logDirectory, sizeof(logDirectory))) {
        mkdir(logDirectory, 0700);
    }

    pthread_mutex_lock(&gStatusMutex);
    pthread_mutex_lock(&gGamepadMutex);
    int gamepadConnected = gGamepadConnected;
    int boundButtonAvailable = gBoundButtonAvailable;
    int captureMode = atomic_load(&gGamepadCaptureMode);
    int momentaryLimitActive =
        atomic_load(&gGamepadBehavior.pending) ||
        atomic_load(&gGamepadBehavior.persistent);
    int keyboardMomentaryActive =
        atomic_load(&gKeyboardBehavior.pending) ||
        atomic_load(&gKeyboardBehavior.persistent);
    int behaviorMode = atomic_load(&gPressBehaviorMode);
    int longHoldEnabled = atomic_load(&gLongHoldEnabled);
    double maxPressDurationMS =
        (double)atomic_load(&gMaxPressDurationNS) / 1000000.0;
    double longHoldDurationMS =
        (double)atomic_load(&gLongHoldDurationNS) / 1000000.0;
    double selectedFPS = gSelectedFPS;
    double lastEdgeIntervalMS = gLastEdgeIntervalMS;
    double averageEdgeIntervalMS = gAverageEdgeIntervalMS;
    double minimumEdgeIntervalMS = gMinimumEdgeIntervalMS;
    double maximumEdgeIntervalMS = gMaximumEdgeIntervalMS;
    double lastOnDurationMS = gLastOnDurationMS;
    double lastOffDurationMS = gLastOffDurationMS;
    double averageOnDurationMS = gAverageOnDurationMS;
    double averageOffDurationMS = gAverageOffDurationMS;
    char gamepadName[sizeof(gGamepadName)];
    char gamepadBoundButton[sizeof(gGamepadBoundButton)];
    char keyboardShortcut[sizeof(gKeyboardShortcutDisplay)];
    snprintf(gamepadName, sizeof(gamepadName), "%s", gGamepadName);
    snprintf(
        gamepadBoundButton,
        sizeof(gamepadBoundButton),
        "%s",
        gGamepadBoundButton
    );
    snprintf(
        keyboardShortcut,
        sizeof(keyboardShortcut),
        "%s",
        gKeyboardShortcutDisplay
    );
    pthread_mutex_unlock(&gGamepadMutex);

    char text[1536];
    time_t now = time(NULL);
    snprintf(
        text,
        sizeof(text),
        "app=MFL\n"
        "target_fps=%.3f\n"
        "limit_enabled=%d\n"
        "selected_fps=%.3f\n"
        "source=%s\n"
        "pid=%ld\n"
        "updated_unix=%lld\n"
        "next_drawable_calls=%llu\n"
        "pacer_calls=%llu\n"
        "total_wait_ms=%.3f\n"
        "last_wait_us=%.3f\n"
        "last_layer=%.0fx%.0f\n"
        "gamepad_connected=%d\n"
        "gamepad_shortcut_enabled=%d\n"
        "gamepad_name=%s\n"
        "gamepad_bound_button=%s\n"
        "gamepad_bound_button_available=%d\n"
        "gamepad_capture_mode=%d\n"
        "gamepad_momentary_limit_active=%d\n"
        "keyboard_momentary_limit_active=%d\n"
        "press_behavior_mode=%d\n"
        "max_press_duration_ms=%.3f\n"
        "long_hold_enabled=%d\n"
        "long_hold_duration_ms=%.3f\n"
        "gamepad_debounce_ms=30\n"
        "gamepad_limit_on_count=%llu\n"
        "gamepad_limit_off_count=%llu\n"
        "gamepad_short_limit_count=%llu\n"
        "gamepad_edge_count=%llu\n"
        "gamepad_poll_edge_count=%llu\n"
        "gamepad_last_edge_interval_ms=%.3f\n"
        "gamepad_average_edge_interval_ms=%.3f\n"
        "gamepad_min_edge_interval_ms=%.3f\n"
        "gamepad_max_edge_interval_ms=%.3f\n"
        "gamepad_last_on_duration_ms=%.3f\n"
        "gamepad_last_off_duration_ms=%.3f\n"
        "gamepad_average_on_duration_ms=%.3f\n"
        "gamepad_average_off_duration_ms=%.3f\n"
        "gamepad_input_mode=event_driven\n"
        "gamepad_event_status=%s\n"
        "gamepad_fallback_poll_ms=%.3f\n"
        "gamepad_event_count=%llu\n"
        "keyboard_shortcut=%s\n"
        "keyboard_event_status=%s\n"
        "keyboard_capture_mode=%d\n",
        MFLPacerGetTarget(gPacer),
        MFLPacerGetTarget(gPacer) > 0.0 ? 1 : 0,
        selectedFPS,
        source == NULL ? "unknown" : source,
        (long)getpid(),
        (long long)now,
        (unsigned long long)atomic_load(&gNextDrawableCalls),
        (unsigned long long)atomic_load(&gLimitedCalls),
        atomic_load(&gTotalWaitNS) / 1000000.0,
        atomic_load(&gLastWaitNS) / 1000.0,
        (double)atomic_load(&gLastWidth),
        (double)atomic_load(&gLastHeight),
        gamepadConnected,
        atomic_load(&gGamepadShortcutEnabled),
        gamepadName[0] == '\0' ? "(none)" : gamepadName,
        gamepadBoundButton,
        boundButtonAvailable,
        captureMode,
        momentaryLimitActive,
        keyboardMomentaryActive,
        behaviorMode,
        maxPressDurationMS,
        longHoldEnabled,
        longHoldDurationMS,
        (unsigned long long)atomic_load(&gGamepadLimitOnCount),
        (unsigned long long)atomic_load(&gGamepadLimitOffCount),
        (unsigned long long)atomic_load(&gGamepadShortLimitCount),
        (unsigned long long)atomic_load(&gGamepadEdgeCount),
        (unsigned long long)atomic_load(&gGamepadPollEdgeCount),
        lastEdgeIntervalMS,
        averageEdgeIntervalMS,
        minimumEdgeIntervalMS,
        maximumEdgeIntervalMS,
        lastOnDurationMS,
        lastOffDurationMS,
        averageOnDurationMS,
        averageOffDurationMS,
        gGamepadEventStatus,
        gGamepadFallbackPollMS,
        (unsigned long long)atomic_load(&gGamepadEventCount),
        keyboardShortcut,
        gKeyboardEventStatus,
        atomic_load(&gKeyboardCaptureMode)
    );
    char stamp[64];
    time_t stampNow = time(NULL);
    struct tm local;
    localtime_r(&stampNow, &local);
    strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", &local);
    char record[2048];
    snprintf(record, sizeof(record),
             "=== %s source=%s ===\n%s\n",
             stamp,
             source == NULL ? "unknown" : source,
             text);

    struct stat logInfo;
    if (stat(path, &logInfo) == 0 && logInfo.st_size > 4 * 1024 * 1024) {
        char oldPath[MFL_CONTROL_PATH_LENGTH + 2];
        snprintf(oldPath, sizeof(oldPath), "%s.1", path);
        unlink(oldPath);
        rename(path, oldPath);
    }
    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd >= 0) {
        size_t remaining = strlen(record);
        const char *cursor = record;
        while (remaining > 0) {
            ssize_t written = write(fd, cursor, remaining);
            if (written <= 0) break;
            cursor += written;
            remaining -= (size_t)written;
        }
        close(fd);
    }
    pthread_mutex_unlock(&gStatusMutex);
}

static void MFLMaybeWritePeriodicStatus(void) {
    if (atomic_load(&gDiagnosticsEnabled) == 0) return;
    uint64_t now = MFLNowNS();
    if (gLastStatusWriteNS != 0 &&
        now - gLastStatusWriteNS < 5000000000ULL) {
        return;
    }
    gLastStatusWriteNS = now;
    dispatch_async(gTelemetryQueue, ^{
        MFLWriteStatus("periodic");
    });
}

static void MFLQueueStatus(const char *source) {
    const char *safeSource = source == NULL ? "unknown" : source;
    NSString *message = [NSString stringWithUTF8String:safeSource];
    /* Fast path: push state immediately; the file write is only a fallback. */
    MFLControlBroadcastState(message);
    pthread_mutex_lock(&gStatusSourceMutex);
    snprintf(gPendingStatusSource, sizeof(gPendingStatusSource),
             "%s", safeSource);
    pthread_mutex_unlock(&gStatusSourceMutex);
    if (atomic_exchange(&gStatusWriteScheduled, 1) != 0) {
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC),
                   gTelemetryQueue, ^{
        char pending[sizeof(gPendingStatusSource)];
        pthread_mutex_lock(&gStatusSourceMutex);
        snprintf(pending, sizeof(pending), "%s", gPendingStatusSource);
        pthread_mutex_unlock(&gStatusSourceMutex);
        atomic_store(&gStatusWriteScheduled, 0);
        MFLWriteStatus(pending);
    });
}

static NSString *MFLConfigFilePath(void) {
    char directory[MFL_CONTROL_DIRECTORY_LENGTH];
    if (!MFLGetControlDirectory(directory, sizeof(directory))) return nil;
    return [NSString stringWithFormat:@"%s/config.json", directory];
}

static void MFLoadConfigFromDisk(void) {
    if (gPluginConfigPath == nil) gPluginConfigPath = MFLConfigFilePath();
    struct stat configStat;
    if (stat(gPluginConfigPath.fileSystemRepresentation, &configStat) == 0) {
        gConfigMtimeSec = configStat.st_mtimespec.tv_sec;
        gConfigMtimeNSec = configStat.st_mtimespec.tv_nsec;
        gHasConfigMtime = 1;
    }
    NSData *data = [NSData dataWithContentsOfFile:gPluginConfigPath];
    if (data == nil) return;
    NSDictionary *config = [NSJSONSerialization JSONObjectWithData:data
                                                           options:0
                                                             error:NULL];
    if (![config isKindOfClass:[NSDictionary class]]) return;
    gApplyingConfig = 1;
    if (config[@"selected_fps"] != nil) {
        double fps = [config[@"selected_fps"] doubleValue];
        if (isfinite(fps) && fps > 0.0) {
            gSelectedFPS = MIN(1000.0, MAX(1.0, fps));
        }
    }
    if (config[@"behavior_mode"] != nil) {
        atomic_store(&gPressBehaviorMode,
                     MIN(2, MAX(0, [config[@"behavior_mode"] intValue])));
    }
    if (config[@"max_ms"] != nil) {
        double ms = MIN(60000.0, MAX(20.0, [config[@"max_ms"] doubleValue]));
        atomic_store(&gMaxPressDurationNS, (uint64_t)(ms * 1000000.0));
    }
    if (config[@"long_hold"] != nil) {
        atomic_store(&gLongHoldEnabled, [config[@"long_hold"] boolValue] ? 1 : 0);
    }
    if (config[@"long_hold_ms"] != nil) {
        double ms = MIN(60000.0, MAX(20.0, [config[@"long_hold_ms"] doubleValue]));
        atomic_store(&gLongHoldDurationNS, (uint64_t)(ms * 1000000.0));
    }
    if ([config[@"gamepad"] isKindOfClass:[NSString class]]) {
        MFLSetGamepadBinding(config[@"gamepad"]);
    }
    if (config[@"gamepad_shortcut_enabled"] != nil) {
        atomic_store(&gGamepadShortcutEnabled,
                     [config[@"gamepad_shortcut_enabled"] boolValue] ? 1 : 0);
    }
    if (config[@"keyboard_shortcut_enabled"] != nil) {
        atomic_store(&gKeyboardShortcutEnabled,
                     [config[@"keyboard_shortcut_enabled"] boolValue] ? 1 : 0);
    }
    if ([config[@"keyboard"] isKindOfClass:[NSString class]]) {
        MFLSetKeyboardShortcut([config[@"keyboard_code"] unsignedIntValue],
                              [config[@"keyboard_mods"] unsignedIntValue],
                              config[@"keyboard"]);
    }
    if (config[@"diagnostics"] != nil) {
        atomic_store(&gDiagnosticsEnabled,
                     [config[@"diagnostics"] boolValue] ? 1 : 0);
    }
    gApplyingConfig = 0;
    MFLPersistConfig();
    MFLControlBroadcastState(@"config_load");
}

static void MFLPersistConfig(void) {
    if (gApplyingConfig) return;
    if (gPluginConfigPath == nil) gPluginConfigPath = MFLConfigFilePath();
    NSString *path = [gPluginConfigPath copy];
    NSDictionary *config = @{
        @"schemaVersion": @2,
        @"selected_fps": @(gSelectedFPS),
        @"behavior_mode": @(atomic_load(&gPressBehaviorMode)),
        @"max_ms": @((double)atomic_load(&gMaxPressDurationNS) / 1000000.0),
        @"long_hold": @(atomic_load(&gLongHoldEnabled) != 0),
        @"long_hold_ms": @((double)atomic_load(&gLongHoldDurationNS) / 1000000.0),
        @"gamepad": @(gGamepadBoundButton),
        @"gamepad_shortcut_enabled": @(atomic_load(&gGamepadShortcutEnabled) != 0),
        @"keyboard": @(gKeyboardShortcutDisplay),
        @"keyboard_shortcut_enabled": @(atomic_load(&gKeyboardShortcutEnabled) != 0),
        @"keyboard_event_status": @(gKeyboardEventStatus),
        @"keyboard_code": @(gKeyboardKeyCode),
        @"keyboard_mods": @(gKeyboardCarbonModifiers),
        @"diagnostics": @(atomic_load(&gDiagnosticsEnabled) != 0),
    };
    gConfigSelfWriteUntilNS = MFLNowNS() + 1000000000ULL;
    dispatch_async(gTelemetryQueue, ^{
        NSData *data = [NSJSONSerialization dataWithJSONObject:config
                                                       options:NSJSONWritingPrettyPrinted
                                                         error:NULL];
        if (data != nil) [data writeToFile:path atomically:YES];
    });
}

static void MFLStartConfigWatch(void) {
    if (gConfigWatchSource != nil) return;
    char directory[MFL_CONTROL_PATH_LENGTH];
    if (!MFLGetControlDirectory(directory, sizeof(directory))) return;
    int fd = open(directory, O_EVTONLY);
    if (fd < 0) return;
    gConfigWatchSource = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd,
        DISPATCH_VNODE_WRITE | DISPATCH_VNODE_DELETE |
        DISPATCH_VNODE_RENAME | DISPATCH_VNODE_EXTEND,
        gTelemetryQueue);
    dispatch_source_set_event_handler(gConfigWatchSource, ^{
        if (MFLNowNS() < gConfigSelfWriteUntilNS) return;
        if (gPluginConfigPath == nil) gPluginConfigPath = MFLConfigFilePath();
        struct stat configStat;
        if (stat(gPluginConfigPath.fileSystemRepresentation, &configStat) != 0) {
            MFLPersistConfig();
            MFLControlBroadcastState(@"config_recreated");
            return;
        }
        if (gHasConfigMtime &&
            configStat.st_mtimespec.tv_sec == gConfigMtimeSec &&
            configStat.st_mtimespec.tv_nsec == gConfigMtimeNSec) {
            return;
        }
        MFLoadConfigFromDisk();
        MFLPersistConfig();
        MFLSetKeyboardMonitoringEnabled(
            atomic_load(&gKeyboardShortcutEnabled));
        MFLSetGamepadMonitoringEnabled(
            atomic_load(&gGamepadShortcutEnabled));
        MFLControlBroadcastState(@"config_file");
    });
    dispatch_source_set_cancel_handler(gConfigWatchSource, ^{
        close(fd);
    });
    dispatch_resume(gConfigWatchSource);

    if (gConfigHealthTimer == nil) {
        gConfigHealthTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,
                                                    0, 0, gTelemetryQueue);
        dispatch_source_set_timer(gConfigHealthTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                                  2 * NSEC_PER_SEC,
                                  500 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(gConfigHealthTimer, ^{
            if (gPluginConfigPath == nil) gPluginConfigPath = MFLConfigFilePath();
            struct stat info;
            BOOL missing = stat(gPluginConfigPath.fileSystemRepresentation, &info) != 0;
            BOOL invalid = NO;
            if (!missing) {
                NSData *data = [NSData dataWithContentsOfFile:gPluginConfigPath];
                if (data == nil ||
                    ![NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]) {
                    invalid = YES;
                }
            }
            if (missing || invalid) {
                MFLPersistConfig();
                MFLControlBroadcastState(@"config_recreated");
            }
        });
        dispatch_resume(gConfigHealthTimer);
    }
}

static NSDictionary *MFLControlStateDictionary(NSString *source) {
    pthread_mutex_lock(&gGamepadMutex);
    char boundButton[sizeof(gGamepadBoundButton)];
    snprintf(boundButton, sizeof(boundButton), "%s", gGamepadBoundButton);
    pthread_mutex_unlock(&gGamepadMutex);

    uint64_t seq = atomic_fetch_add(&gControlSeq, 1) + 1;
    NSMutableDictionary *state = [@{
        @"t": @"state",
        @"seq": @(seq),
        @"applied_seq": @(atomic_load(&gLastAppliedCommandSeq)),
        @"pid": @(getpid()),
        @"target": @(MFLPacerGetTarget(gPacer)),
        @"selected": @(gSelectedFPS),
        @"mode": @(atomic_load(&gPressBehaviorMode)),
        @"max_ms": @((double)atomic_load(&gMaxPressDurationNS) / 1000000.0),
        @"long": @(atomic_load(&gLongHoldEnabled) != 0),
        @"long_ms": @((double)atomic_load(&gLongHoldDurationNS) / 1000000.0),
        @"gamepad_shortcut_enabled": @(atomic_load(&gGamepadShortcutEnabled) != 0),
        @"gamepad_bound": @(boundButton),
        @"keyboard": @(gKeyboardShortcutDisplay),
        @"keyboard_shortcut_enabled": @(atomic_load(&gKeyboardShortcutEnabled) != 0),
        @"keyboard_event_status": @(gKeyboardEventStatus),
        @"keyboard_capture": @(atomic_load(&gKeyboardCaptureMode) != 0),
        @"gamepad_capture": @(atomic_load(&gGamepadCaptureMode) != 0),
        @"source": source ?: @"unknown",
        @"diagnostics": @(atomic_load(&gDiagnosticsEnabled) != 0),
    } mutableCopy];
    if (atomic_load(&gDiagnosticsEnabled)) {
        pthread_mutex_lock(&gGamepadMutex);
        state[@"gamepad_connected"] = @(gGamepadConnected != 0);
        state[@"gamepad_available"] = @(gBoundButtonAvailable != 0);
        pthread_mutex_unlock(&gGamepadMutex);
        state[@"gamepad_event_status"] = @(gGamepadEventStatus);
        state[@"gamepad_event_count"] = @(atomic_load(&gGamepadEventCount));
        state[@"keyboard_event_status"] = @(gKeyboardEventStatus);
    }
    return state;
}

static void MFLControlBroadcastState(NSString *source) {
    if (gControlServer == nil || !gControlServer.hasClient) {
        return;
    }
    [gControlServer send:MFLControlStateDictionary(source)];
}

static void MFLControlBroadcastStats(void) {
    if (atomic_load(&gDiagnosticsEnabled) == 0) return;
    if (gControlServer == nil || !gControlServer.hasClient) {
        return;
    }
    uint64_t calls = atomic_load(&gNextDrawableCalls);
    uint64_t limited = atomic_load(&gLimitedCalls);
    uint64_t totalWait = atomic_load(&gTotalWaitNS);
    double averageWaitMS = limited > 0
        ? (double)totalWait / (double)limited / 1000000.0
        : 0.0;
    [gControlServer send:@{
        @"t": @"stats",
        @"target": @(MFLPacerGetTarget(gPacer)),
        @"calls": @(calls),
        @"limited": @(limited),
        @"avg_wait_ms": @(averageWaitMS),
        @"last_wait_us": @((double)atomic_load(&gLastWaitNS) / 1000.0),
        @"gamepad_on": @(atomic_load(&gGamepadLimitOnCount)),
        @"gamepad_off": @(atomic_load(&gGamepadLimitOffCount)),
        @"gamepad_edges": @(atomic_load(&gGamepadEdgeCount)),
        @"gamepad_poll_edges": @(atomic_load(&gGamepadPollEdgeCount)),
    }];
}

static void MFLSetGamepadBinding(NSString *name) {
    if (name == nil || name.length == 0) return;
    pthread_mutex_lock(&gGamepadMutex);
    snprintf(gGamepadBoundButton,
             sizeof(gGamepadBoundButton),
             "%s",
             name.UTF8String);
    pthread_mutex_unlock(&gGamepadMutex);
    gControllerCacheDirty = 1;
    MFLPersistConfig();
    MFLControlBroadcastState(@"binding");
}

static void MFLSetKeyboardShortcut(UInt32 keyCode,
                                  UInt32 modifiers,
                                  NSString *display) {
    if (keyCode == 0 || display.length == 0 ||
        [display isEqualToString:@"(none)"]) {
        keyCode = 0;
        modifiers = 0;
        display = @"(none)";
    } else if ([display containsString:@"|"]) {
        NSArray<NSString *> *parts = [display componentsSeparatedByString:@"|"];
        if (parts.count >= 3) {
            keyCode = (UInt32)parts[0].intValue;
            modifiers = (UInt32)parts[1].intValue;
            display = parts.lastObject;
        }
    }
    gKeyboardKeyCode = keyCode;
    gKeyboardCarbonModifiers = modifiers;
    if (display.length > 0) {
        snprintf(gKeyboardShortcutDisplay,
                 sizeof(gKeyboardShortcutDisplay),
                 "%s",
                 display.UTF8String);
    }
    MFLPersistConfig();
    MFLControlBroadcastState(@"shortcut");
}

static void MFLApplyControlCommand(NSDictionary *message) {
    uint64_t commandSeq = [message[@"seq"] unsignedLongLongValue];
    if (commandSeq != 0) {
        uint64_t previous = atomic_load(&gLastAppliedCommandSeq);
        while (commandSeq > previous &&
               !atomic_compare_exchange_weak(&gLastAppliedCommandSeq,
                                              &previous, commandSeq)) {
        }
    }
    NSString *command = message[@"cmd"] ?: message[@"name"];
    if (![command isKindOfClass:[NSString class]]) return;

    if ([command isEqualToString:@"set_target"]) {
        double fps = [message[@"fps"] doubleValue];
        if (isfinite(fps) && fps >= 0.0) {
            MFLCancelAllPressBehaviors();
            MFLPacerSetTarget(gPacer, fps);
            if (fps > 0.0) {
                gSelectedFPS = MIN(1000.0, MAX(1.0, fps));
            }
            MFLPersistConfig();
            MFLControlBroadcastState(@"command");
        }
        return;
    }
    if ([command isEqualToString:@"toggle"]) {
        MFLToggleLimit("socket");
        return;
    }
    if ([command isEqualToString:@"set_selected"]) {
        double fps = [message[@"fps"] doubleValue];
        if (isfinite(fps) && fps > 0.0) {
            gSelectedFPS = MIN(1000.0, MAX(1.0, fps));
            if (MFLPacerGetTarget(gPacer) > 0.0) {
                MFLPacerSetTarget(gPacer, gSelectedFPS);
            }
            MFLPersistConfig();
            MFLControlBroadcastState(@"command");
        }
        return;
    }
    if ([command isEqualToString:@"set_behavior"]) {
        if (message[@"mode"] != nil) {
            atomic_store(&gPressBehaviorMode,
                         MIN(2, MAX(0, [message[@"mode"] intValue])));
        }
        if (message[@"max_ms"] != nil) {
            double ms = MIN(60000.0, MAX(20.0, [message[@"max_ms"] doubleValue]));
            atomic_store(&gMaxPressDurationNS,
                         (uint64_t)(ms * 1000000.0));
        }
        if (message[@"long"] != nil) {
            atomic_store(&gLongHoldEnabled, [message[@"long"] boolValue] ? 1 : 0);
        }
        if (message[@"long_ms"] != nil) {
            double ms = MIN(60000.0, MAX(20.0, [message[@"long_ms"] doubleValue]));
            atomic_store(&gLongHoldDurationNS,
                         (uint64_t)(ms * 1000000.0));
        }
        MFLPersistConfig();
        MFLControlBroadcastState(@"command");
        return;
    }
    if ([command isEqualToString:@"set_keyboard_enabled"]) {
        MFLSetKeyboardMonitoringEnabled([message[@"enabled"] boolValue] ? 1 : 0);
        MFLPersistConfig();
        MFLControlBroadcastState(@"command");
        return;
    }
    if ([command isEqualToString:@"set_binding"]) {
        if ([message[@"gamepad"] isKindOfClass:[NSString class]]) {
            MFLSetGamepadBinding(message[@"gamepad"]);
        }
        if ([message[@"keyboard"] isKindOfClass:[NSString class]]) {
            UInt32 code = [message[@"keyboard_code"] unsignedIntValue];
            UInt32 mods = [message[@"keyboard_mods"] unsignedIntValue];
            MFLSetKeyboardShortcut(code, mods, message[@"keyboard"]);
        }
        return;
    }
    if ([command isEqualToString:@"key"]) {
        BOOL down = [message[@"action"] isEqualToString:@"down"];
        atomic_store(&gKeyboardShortcutHeld, down ? 1 : 0);
        if (down) MFLToggleLimit("keyboard_remote");
        return;
    }
    if ([command isEqualToString:@"capture"]) {
        BOOL start = [message[@"start"] boolValue];
        atomic_store(&gGamepadCaptureMode, start ? 1 : 0);
        if (start) {
            atomic_store(&gGamepadCaptureDeadlineNS, MFLNowNS() + 10000000000ULL);
        }
        MFLControlBroadcastState(@"capture");
        return;
    }
    if ([command isEqualToString:@"set_config"]) {
        NSDictionary *config = message[@"config"];
        if ([config isKindOfClass:[NSDictionary class]]) {
            id selected = config[@"selected_fps"];
            if (selected != nil) {
                double fps = [selected doubleValue];
                if (isfinite(fps) && fps > 0.0) {
                    gSelectedFPS = MIN(1000.0, MAX(1.0, fps));
                }
            }
            if (config[@"behavior_mode"] != nil) {
                atomic_store(&gPressBehaviorMode,
                             MIN(2, MAX(0, [config[@"behavior_mode"] intValue])));
            }
            if (config[@"max_ms"] != nil) {
                double ms = MIN(60000.0, MAX(20.0, [config[@"max_ms"] doubleValue]));
                atomic_store(&gMaxPressDurationNS, (uint64_t)(ms * 1000000.0));
            }
            if (config[@"long_hold"] != nil) {
                atomic_store(&gLongHoldEnabled,
                             [config[@"long_hold"] boolValue] ? 1 : 0);
            }
            if (config[@"long_hold_ms"] != nil) {
                double ms = MIN(60000.0, MAX(20.0, [config[@"long_hold_ms"] doubleValue]));
                atomic_store(&gLongHoldDurationNS, (uint64_t)(ms * 1000000.0));
            }
            if (config[@"gamepad_shortcut_enabled"] != nil) {
                int enabled = [config[@"gamepad_shortcut_enabled"] boolValue] ? 1 : 0;
                atomic_store(&gGamepadShortcutEnabled, enabled);
                MFLSetGamepadMonitoringEnabled(enabled);
            }
            id gamepad = config[@"gamepad"];
            if ([gamepad isKindOfClass:[NSString class]]) {
                MFLSetGamepadBinding(gamepad);
            }
            id keyboard = config[@"keyboard"];
            if ([keyboard isKindOfClass:[NSString class]]) {
                MFLSetKeyboardShortcut([config[@"keyboard_code"] unsignedIntValue],
                                      [config[@"keyboard_mods"] unsignedIntValue],
                                      keyboard);
            }
            if (config[@"keyboard_shortcut_enabled"] != nil) {
                MFLSetKeyboardMonitoringEnabled(
                    [config[@"keyboard_shortcut_enabled"] boolValue] ? 1 : 0);
            }
            id diagnostics = config[@"diagnostics"];
            if (diagnostics != nil) {
                atomic_store(&gDiagnosticsEnabled, [diagnostics boolValue] ? 1 : 0);
            }
        }
        MFLControlBroadcastState(@"config");
        return;
    }
    if ([command isEqualToString:@"set_gamepad_enabled"]) {
        int enabled = [message[@"enabled"] boolValue] ? 1 : 0;
        atomic_store(&gGamepadShortcutEnabled, enabled);
        MFLSetGamepadMonitoringEnabled(enabled);
        MFLPersistConfig();
        MFLControlBroadcastState(@"command");
        return;
    }
    if ([command isEqualToString:@"set_diagnostics"]) {
        atomic_store(&gDiagnosticsEnabled,
                     [message[@"enabled"] boolValue] ? 1 : 0);
        MFLPersistConfig();
        MFLWriteStatus("diagnostics");
        MFLControlBroadcastState(@"diagnostics");
        return;
    }
    if ([command isEqualToString:@"request_state"]) {
        MFLControlBroadcastState(@"request");
        return;
    }
}

static double MFLEnvDouble(const char *name, double fallback) {
    const char *value = getenv(name);
    if (value == NULL || *value == '\0') return fallback;
    char *end = NULL;
    double parsed = strtod(value, &end);
    return end != value && isfinite(parsed) ? parsed : fallback;
}

static void MFLControlStart(void) {
    if (gControlServer != nil) return;
    char directory[PATH_MAX];
    if (!MFLGetControlDirectory(directory, sizeof(directory))) return;
    NSString *path = [NSString stringWithFormat:@"%s/game.sock", directory];
    gControlServer = [[MFLControlServer alloc] initWithPath:path];
    __weak MFLControlServer *weakServer = gControlServer;
    gControlServer.messageHandler = ^(NSDictionary *message) {
        (void)weakServer;
        MFLApplyControlCommand(message);
    };
    gControlServer.connectionHandler = ^(BOOL connected) {
        if (connected) MFLControlBroadcastState(@"connected");
    };
    if (![gControlServer start]) {
        if (atomic_load(&gDiagnosticsEnabled)) fprintf(stderr, "MFL_CONTROL server_start_failed path=%s\n",
                path.UTF8String);
        gControlServer = nil;
        return;
    }
    gStatsTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,
                                         0, 0, gTelemetryQueue);
    dispatch_source_set_timer(gStatsTimer,
                              dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC),
                              500 * NSEC_PER_MSEC,
                              100 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(gStatsTimer, ^{
        MFLControlBroadcastStats();
    });
    dispatch_resume(gStatsTimer);
    MFLControlBroadcastState(@"startup");
}

static void MFLCancelPressBehavior(MFLPressBehaviorState *state) {
    atomic_store(&state->pending, 0);
    atomic_store(&state->persistent, 0);
    atomic_store(&state->maxDeadlineNS, 0);
    atomic_store(&state->longDeadlineNS, 0);
}

static void MFLCancelAllPressBehaviors(void) {
    MFLCancelPressBehavior(&gGamepadBehavior);
    MFLCancelPressBehavior(&gKeyboardBehavior);
}

static void MFLBeginPressBehavior(MFLPressBehaviorState *state,
                                 uint64_t now) {
    int mode = atomic_load(&gPressBehaviorMode);
    if (mode == 0) {
        MFLCancelPressBehavior(state);
        return;
    }

    uint64_t longDuration = atomic_load(&gLongHoldDurationNS);
    uint64_t maxDuration = atomic_load(&gMaxPressDurationNS);
    int longHold = atomic_load(&gLongHoldEnabled) != 0;

    atomic_store(&state->persistent, 0);
    atomic_store(
        &state->longDeadlineNS,
        longHold ? now + longDuration : 0
    );
    atomic_store(
        &state->maxDeadlineNS,
        mode == 2 ? now + maxDuration : 0
    );
    atomic_store(&state->pending, 1);
    MFLEnsureGamepadBehaviorTimer();
}

static NSString *MFLPrimaryAliasForButton(id<GCButtonElement> button) {
    NSArray<NSString *> *aliases = [button.aliases.allObjects
        sortedArrayUsingSelector:@selector(compare:)];
    return aliases.firstObject ?: button.localizedName;
}

static void MFLHandleGamepadEventElement(__kindof id<GCPhysicalInputElement> element) {
    if (element == nil || atomic_load(&gGamepadShortcutEnabled) == 0) return;
    if (![element conformsToProtocol:@protocol(GCButtonElement)]) return;
    atomic_fetch_add(&gGamepadEventCount, 1);
    id<GCButtonElement> button = (id<GCButtonElement>)element;
    BOOL pressed = button.pressedInput.isPressed;
    NSString *primary = MFLPrimaryAliasForButton(button);
    if (primary.length == 0) return;

    if (atomic_load(&gGamepadCaptureMode) && pressed) {
        pthread_mutex_lock(&gGamepadMutex);
        snprintf(gGamepadBoundButton,
                 sizeof(gGamepadBoundButton),
                 "%s",
                 primary.UTF8String);
        gGamepadConnected = 1;
        gBoundButtonAvailable = 1;
        pthread_mutex_unlock(&gGamepadMutex);
        gControllerCacheDirty = 1;

        atomic_store(&gGamepadCaptureMode, 0);
        atomic_store(&gGamepadCaptureDeadlineNS, 0);
        atomic_store(&gBoundWasPressed, 1);
        atomic_store(&gBoundPressedAtomic, 1);
        MFLQueueStatus("gamepad_capture_complete");
        return;
    }

    char bound[sizeof(gGamepadBoundButton)];
    pthread_mutex_lock(&gGamepadMutex);
    snprintf(bound, sizeof(bound), "%s", gGamepadBoundButton);
    pthread_mutex_unlock(&gGamepadMutex);
    NSString *boundName = [NSString stringWithUTF8String:bound];
    if (boundName.length == 0) return;
    if (![element.aliases containsObject:boundName] &&
        ![primary isEqualToString:boundName]) {
        return;
    }

    atomic_store(&gBoundPressedAtomic, pressed ? 1 : 0);
    MFLHandleBoundButtonState(pressed, MFLNowNS());
}

static void MFLDetachGamepadEventSource(void) {
    if (gGamepadEventInput != nil) {
        gGamepadEventInput.elementValueDidChangeHandler = nil;
    }
    gGamepadEventInput = nil;
    gGamepadEventController = nil;
    pthread_mutex_lock(&gGamepadMutex);
    gGamepadConnected = 0;
    gBoundButtonAvailable = 0;
    pthread_mutex_unlock(&gGamepadMutex);
    snprintf(gGamepadEventStatus, sizeof(gGamepadEventStatus), "%s", "inactive");
    MFLStopGamepadBehaviorTimer();
    MFLCancelAllPressBehaviors();
    if (MFLPacerGetTarget(gPacer) > 0.0) {
        MFLPacerSetTarget(gPacer, 0.0);
    }
    MFLQueueStatus("gamepad_event_inactive");
}

static void MFLAttachGamepadEventSource(GCController *controller) {
    if (atomic_load(&gGamepadShortcutEnabled) == 0) return;
    if (gGamepadEventController == controller && gGamepadEventInput != nil) return;
    if (controller == nil) {
        controller = GCController.current ?: GCController.controllers.firstObject;
    }
    if (controller == nil) {
        snprintf(gGamepadEventStatus, sizeof(gGamepadEventStatus), "%s", "no_controller");
        return;
    }
    if (@available(macOS 14.0, *)) {
        GCControllerLiveInput *input = controller.input;
        if (input == nil) {
            snprintf(gGamepadEventStatus, sizeof(gGamepadEventStatus), "%s", "input_nil");
            return;
        }
        if (input.elementValueDidChangeHandler != nil ||
            input.inputStateAvailableHandler != nil) {
            snprintf(gGamepadEventStatus, sizeof(gGamepadEventStatus), "%s", "handlers_busy");
            MFLQueueStatus("gamepad_event_busy");
            return;
        }
        MFLDetachGamepadEventSource();
        gGamepadEventController = controller;
        gGamepadEventInput = input;
        gGamepadEventQueue = dispatch_queue_create(
            "io.playcover.MetalFrameLimiter.gamepad-events",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                    QOS_CLASS_USER_INITIATED, 0));
        input.queue = gGamepadEventQueue;
        input.elementValueDidChangeHandler =
            ^(__kindof id<GCDevicePhysicalInput> physicalInput,
              __kindof id<GCPhysicalInputElement> element) {
                (void)physicalInput;
                MFLHandleGamepadEventElement(element);
            };
        NSString *boundName = [NSString stringWithUTF8String:gGamepadBoundButton];
        pthread_mutex_lock(&gGamepadMutex);
        gGamepadConnected = 1;
        gBoundButtonAvailable =
            boundName.length > 0 &&
            [input.buttons elementForAlias:(GCInputButtonName)boundName] != nil;
        snprintf(gGamepadName,
                 sizeof(gGamepadName),
                 "%s",
                 (controller.vendorName ?: @"Unknown controller").UTF8String);
        pthread_mutex_unlock(&gGamepadMutex);
        snprintf(gGamepadEventStatus, sizeof(gGamepadEventStatus), "%s", "active");
        gGamepadFallbackPollMS = 0.0;
        MFLEnsureGamepadBehaviorTimer();
        MFLQueueStatus("gamepad_event_ready");
    } else {
        snprintf(gGamepadEventStatus, sizeof(gGamepadEventStatus), "%s", "unsupported_os");
    }
}

static void MFLInstallGamepadNotifications(void) {
    static BOOL installed;
    if (installed) return;
    installed = YES;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    gGamepadNotificationTokens[0] =
        [center addObserverForName:GCControllerDidConnectNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
            MFLAttachGamepadEventSource(note.object);
        }];
    gGamepadNotificationTokens[1] =
        [center addObserverForName:GCControllerDidDisconnectNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
            if (note.object == gGamepadEventController) {
                MFLDetachGamepadEventSource();
            }
        }];
    gGamepadNotificationTokens[2] =
        [center addObserverForName:GCControllerDidBecomeCurrentNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
            MFLAttachGamepadEventSource(note.object);
        }];
}

static void MFLEnsureGamepadBehaviorTimer(void) {
    if (gGamepadBehaviorTimer != nil) return;
    gGamepadBehaviorTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,
                                                   0, 0, gTelemetryQueue);
    dispatch_source_set_timer(gGamepadBehaviorTimer,
                              dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC),
                              20 * NSEC_PER_MSEC,
                              5 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(gGamepadBehaviorTimer, ^{
        MFLCheckShortPressDeadlines(MFLNowNS());
    });
    dispatch_resume(gGamepadBehaviorTimer);
}

static void MFLStopGamepadBehaviorTimer(void) {
    if (gGamepadBehaviorTimer != nil) {
        dispatch_source_cancel(gGamepadBehaviorTimer);
        gGamepadBehaviorTimer = nil;
    }
}

static BOOL MFLRecordBoundEdge(uint64_t now) {
    pthread_mutex_lock(&gGamepadMutex);
    if (gLastBoundEdgeNS != 0 &&
        now >= gLastBoundEdgeNS &&
        now - gLastBoundEdgeNS < 30000000ULL) {
        pthread_mutex_unlock(&gGamepadMutex);
        return NO;
    }
    if (gLastBoundEdgeNS != 0 && now > gLastBoundEdgeNS) {
        double interval = (double)(now - gLastBoundEdgeNS) / 1000000.0;
        gLastEdgeIntervalMS = interval;
        if (gEdgeIntervalSamples == 0 ||
            interval < gMinimumEdgeIntervalMS) {
            gMinimumEdgeIntervalMS = interval;
        }
        if (gEdgeIntervalSamples == 0 ||
            interval > gMaximumEdgeIntervalMS) {
            gMaximumEdgeIntervalMS = interval;
        }
        gAverageEdgeIntervalMS =
            (gAverageEdgeIntervalMS * (double)gEdgeIntervalSamples + interval) /
            (double)(gEdgeIntervalSamples + 1);
        gEdgeIntervalSamples++;
    }
    gLastBoundEdgeNS = now;
    pthread_mutex_unlock(&gGamepadMutex);
    atomic_fetch_add(&gGamepadEdgeCount, 1);
    return YES;
}

static void MFLHandleBoundButtonState(BOOL pressed, uint64_t now) {
    if (atomic_load(&gGamepadCaptureMode)) {
        return;
    }
    BOOL wasPressed =
        atomic_exchange(&gBoundWasPressed, pressed ? 1 : 0) != 0;
    if (!pressed || wasPressed) {
        return;
    }
    if (!MFLRecordBoundEdge(now)) {
        return;
    }
    atomic_fetch_add(&gGamepadPollEdgeCount, 1);

    double current = MFLPacerGetTarget(gPacer);
    if (current > 0.0) {
        pthread_mutex_lock(&gGamepadMutex);
        if (gLastOnEdgeNS != 0 && now > gLastOnEdgeNS) {
            double duration = (double)(now - gLastOnEdgeNS) / 1000000.0;
            gLastOnDurationMS = duration;
            gAverageOnDurationMS =
                (gAverageOnDurationMS * (double)gOnDurationSamples +
                 duration) / (double)(gOnDurationSamples + 1);
            gOnDurationSamples++;
        }
        gLastOffEdgeNS = now;
        pthread_mutex_unlock(&gGamepadMutex);
        MFLCancelAllPressBehaviors();
        MFLPacerSetTarget(gPacer, 0.0);
        MFLQueueStatus("gamepad_limit_off");
        atomic_fetch_add(&gGamepadLimitOffCount, 1);
    } else {
        pthread_mutex_lock(&gGamepadMutex);
        if (gLastOffEdgeNS != 0 && now > gLastOffEdgeNS) {
            double duration = (double)(now - gLastOffEdgeNS) / 1000000.0;
            gLastOffDurationMS = duration;
            gAverageOffDurationMS =
                (gAverageOffDurationMS * (double)gOffDurationSamples +
                 duration) / (double)(gOffDurationSamples + 1);
            gOffDurationSamples++;
        }
        gLastOnEdgeNS = now;
        pthread_mutex_unlock(&gGamepadMutex);
        pthread_mutex_lock(&gGamepadMutex);
        double selected = gSelectedFPS;
        pthread_mutex_unlock(&gGamepadMutex);
        MFLCancelPressBehavior(&gKeyboardBehavior);
        MFLPacerSetTarget(gPacer, selected);
        MFLBeginPressBehavior(&gGamepadBehavior, now);
        atomic_fetch_add(&gGamepadLimitOnCount, 1);
        atomic_fetch_add(&gGamepadShortLimitCount, 1);
        MFLQueueStatus("gamepad_limit_on");
    }
}

static void MFLEndBehaviorWithOff(MFLPressBehaviorState *state,
                                 const char *source) {
    atomic_store(&state->pending, 0);
    atomic_store(&state->persistent, 0);
    atomic_store(&state->maxDeadlineNS, 0);
    atomic_store(&state->longDeadlineNS, 0);
    MFLPacerSetTarget(gPacer, 0.0);
    MFLQueueStatus(source);
}

static void MFLCheckBehavior(MFLPressBehaviorState *state,
                            BOOL held,
                            uint64_t now,
                            const char *sourcePrefix) {
    if (!atomic_load(&state->pending) &&
        !atomic_load(&state->persistent)) {
        return;
    }

    int mode = atomic_load(&gPressBehaviorMode);
    if (mode == 0) {
        atomic_store(&state->pending, 0);
        return;
    }

    uint64_t longDeadline = atomic_load(&state->longDeadlineNS);
    uint64_t maxDeadline = atomic_load(&state->maxDeadlineNS);
    BOOL longEnabled = atomic_load(&gLongHoldEnabled) != 0;

    if (atomic_load(&state->pending) && longEnabled && held &&
        longDeadline != 0 && now >= longDeadline) {
        atomic_store(&state->pending, 0);
        atomic_store(&state->persistent, 1);
        MFLQueueStatus([NSString stringWithFormat:@"%s_long_hold",
            sourcePrefix].UTF8String);
    }

    if (!atomic_load(&state->pending)) {
        return;
    }

    if (mode == 1) {
        if (!held) {
            MFLEndBehaviorWithOff(
                state,
                [NSString stringWithFormat:@"%s_released",
                    sourcePrefix].UTF8String
            );
        }
        return;
    }

    if (mode != 2) {
        return;
    }

    int persistent = atomic_load(&state->persistent) != 0;
    if (maxDeadline != 0 && now >= maxDeadline) {
        if (!longEnabled) {
            MFLEndBehaviorWithOff(
                state,
                [NSString stringWithFormat:@"%s_max_duration",
                    sourcePrefix].UTF8String
            );
            return;
        }
        if (persistent) {
            atomic_store(&state->pending, 0);
            return;
        }
        if (!held) {
            MFLEndBehaviorWithOff(
                state,
                [NSString stringWithFormat:@"%s_max_released",
                    sourcePrefix].UTF8String
            );
            return;
        }
        if (longDeadline != 0 && longDeadline <= maxDeadline) {
            atomic_store(&state->pending, 0);
            atomic_store(&state->persistent, 1);
            MFLQueueStatus([NSString stringWithFormat:@"%s_long_hold",
                sourcePrefix].UTF8String);
            return;
        }
        /*
         * Gap case: maximum duration has elapsed, but the long-hold
         * threshold has not. Keep limiting while the key is held. A release
         * in this gap closes it; reaching the long threshold promotes it.
         */
        return;
    }

    if (!held) {
        /* A short release waits until maxDeadline before closing. */
        return;
    }
}

static void MFLCheckShortPressDeadlines(uint64_t now) {
    BOOL gamepadHeld = atomic_load(&gBoundPressedAtomic);
    MFLCheckBehavior(
        &gGamepadBehavior,
        gamepadHeld,
        now,
        "gamepad_behavior"
    );
    BOOL keyboardHeld = NO;
    if (atomic_load(&gKeyboardBehavior.pending) ||
        atomic_load(&gKeyboardBehavior.persistent)) {
        BOOL physicalKeyHeld = CGEventSourceKeyState(
            kCGEventSourceStateCombinedSessionState,
            (CGKeyCode)gKeyboardKeyCode
        );
        if (!physicalKeyHeld) {
            atomic_store(&gKeyboardShortcutHeld, 0);
        }
        keyboardHeld = atomic_load(&gKeyboardShortcutHeld);
    }
    MFLCheckBehavior(
        &gKeyboardBehavior,
        keyboardHeld,
        now,
        "keyboard_behavior"
    );
}

static void MFLToggleLimit(const char *source) {
    pthread_mutex_lock(&gGamepadMutex);
    double selected = gSelectedFPS;
    pthread_mutex_unlock(&gGamepadMutex);
    double current = MFLPacerGetTarget(gPacer);
    if (current > 0.0) {
        MFLCancelAllPressBehaviors();
        MFLPacerSetTarget(gPacer, 0.0);
    } else {
        MFLCancelPressBehavior(&gGamepadBehavior);
        MFLPacerSetTarget(gPacer, selected);
        atomic_store(&gKeyboardShortcutHeld, 1);
        MFLBeginPressBehavior(&gKeyboardBehavior, MFLNowNS());
    }
    MFLQueueStatus(source);
    if (atomic_load(&gDiagnosticsEnabled)) {
        fprintf(stderr,
                "MFL_METAL_HOOK toggle source=%s target_fps=%.3f\n",
                source == NULL ? "unknown" : source,
                MFLPacerGetTarget(gPacer));
    }
}

static CGEventFlags MFLCGFlagsForCarbonModifiers(UInt32 modifiers) {
    CGEventFlags flags = 0;
    if (modifiers & controlKey) flags |= kCGEventFlagMaskControl;
    if (modifiers & optionKey) flags |= kCGEventFlagMaskAlternate;
    if (modifiers & shiftKey) flags |= kCGEventFlagMaskShift;
    if (modifiers & cmdKey) flags |= kCGEventFlagMaskCommand;
    return flags;
}

static CGEventRef MFLKeyboardTapCallback(CGEventTapProxy proxy,
                                        CGEventType type,
                                        CGEventRef event,
                                        void *userInfo) {
    (void)proxy; (void)userInfo;
    if (gKeyboardKeyCode == 0) return event;
    if (type == kCGEventTapDisabledByTimeout ||
        type == kCGEventTapDisabledByUserInput) {
        if (gCGEventTap != NULL) CGEventTapEnable(gCGEventTap, true);
        return event;
    }
    if (type != kCGEventKeyDown && type != kCGEventKeyUp) {
        return event;
    }
    if (type == kCGEventKeyDown &&
        CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) != 0) {
        return event;
    }
    if (type == kCGEventKeyDown && atomic_load(&gKeyboardShortcutHeld) != 0) {
        return event;
    }
    CGKeyCode code = (CGKeyCode)CGEventGetIntegerValueField(
        event, kCGKeyboardEventKeycode);
    if ((UInt32)code != gKeyboardKeyCode) {
        return event;
    }
    CGEventFlags expected = MFLCGFlagsForCarbonModifiers(gKeyboardCarbonModifiers);
    CGEventFlags flags = CGEventGetFlags(event) &
        (kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
         kCGEventFlagMaskShift | kCGEventFlagMaskCommand);
    if (flags != expected) {
        return event;
    }
    if (type == kCGEventKeyDown) {
        atomic_store(&gKeyboardShortcutHeld, 1);
        MFLToggleLimit("keyboard_shortcut");
    } else {
        atomic_store(&gKeyboardShortcutHeld, 0);
    }
    return event;
}

static void *MFLKeyboardTapThreadMain(void *context) {
    (void)context;
    pthread_setname_np("MFL keyboard tap");
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) |
        CGEventMaskBit(kCGEventKeyUp);
    gCGEventTap = CGEventTapCreate(kCGSessionEventTap,
                                   kCGHeadInsertEventTap,
                                   kCGEventTapOptionListenOnly,
                                   mask,
                                   MFLKeyboardTapCallback,
                                   NULL);
    if (gCGEventTap == NULL) {
        snprintf(gKeyboardEventStatus, sizeof(gKeyboardEventStatus), "%s",
                 "create_failed");
        if (atomic_load(&gDiagnosticsEnabled)) fprintf(stderr,
                "MFL_METAL_HOOK cgeventtap_create_failed "
                "(check Input Monitoring/Accessibility for the game app)\n");
        gKeyboardTapThreadRunning = 0;
        atomic_store(&gKeyboardShortcutEnabled, 0);
        MFLPersistConfig();
        MFLControlBroadcastState(@"keyboard_permission_failed");
        return NULL;
    }
    snprintf(gKeyboardEventStatus, sizeof(gKeyboardEventStatus), "%s",
             "active");
    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(
        kCFAllocatorDefault, gCGEventTap, 0);
    gCGEventTapRunLoop = CFRunLoopGetCurrent();
    CFRunLoopAddSource(gCGEventTapRunLoop, source, kCFRunLoopCommonModes);
    CFRelease(source);
    CGEventTapEnable(gCGEventTap, true);
    CFRunLoopRun();
    return NULL;
}

static void MFLInstallCGEventTap(void) {
    if (atomic_load(&gKeyboardShortcutEnabled) == 0) return;
    if (gCGEventTap != NULL) {
        snprintf(gKeyboardEventStatus, sizeof(gKeyboardEventStatus), "%s", "active");
        CGEventTapEnable(gCGEventTap, true);
        return;
    }
    if (gKeyboardTapThreadRunning) return;
    snprintf(gKeyboardEventStatus, sizeof(gKeyboardEventStatus), "%s",
             "thread_started");
    gKeyboardTapThreadRunning = 1;
    int result = pthread_create(&gKeyboardTapThread, NULL,
                                MFLKeyboardTapThreadMain, NULL);
    if (result != 0) {
        gKeyboardTapThreadRunning = 0;
        snprintf(gKeyboardEventStatus, sizeof(gKeyboardEventStatus), "%s",
                 "thread_failed");
        if (atomic_load(&gDiagnosticsEnabled)) fprintf(stderr, "MFL_METAL_HOOK cgeventtap_thread_failed=%d\n", result);
    }
}

static void MFLSetKeyboardMonitoringEnabled(int enabled) {
    if (!enabled) {
        atomic_store(&gKeyboardShortcutEnabled, 0);
        if (gCGEventTap != NULL) CGEventTapEnable(gCGEventTap, false);
        snprintf(gKeyboardEventStatus, sizeof(gKeyboardEventStatus), "%s",
                 "disabled");
        MFLControlBroadcastState(@"keyboard_disabled");
        return;
    }
    atomic_store(&gKeyboardShortcutEnabled, 1);
    if (atomic_exchange(&gKeyboardPermissionRequested, 1) == 0) {
        if (!CGPreflightListenEventAccess()) {
            snprintf(gKeyboardEventStatus, sizeof(gKeyboardEventStatus), "%s",
                     "permission_pending");
            (void)CGRequestListenEventAccess();
        }
    }
    MFLInstallCGEventTap();
}

static void MFLSetGamepadMonitoringEnabled(int enabled) {
    atomic_store(&gGamepadShortcutEnabled, enabled ? 1 : 0);
    if (enabled) {
        MFLInstallGamepadNotifications();
        MFLAttachGamepadEventSource(GCController.current ?: GCController.controllers.firstObject);
    } else {
        MFLDetachGamepadEventSource();
    }
}


static void MFLaunchMenuApp(void) {
    const char *disabled = getenv("MFL_DISABLE_MENU_AUTOSTART");
    if (disabled != NULL && atoi(disabled) != 0) {
        return;
    }

    @autoreleasepool {
        NSString *bundleIdentifier =
            @"io.playcover.MetalFrameLimiterMenu";
        NSArray<NSRunningApplication *> *running =
            [NSRunningApplication runningApplicationsWithBundleIdentifier:
                bundleIdentifier];
        if (running.count > 0) {
            return;
        }

        char directory[MFL_CONTROL_DIRECTORY_LENGTH];
        char appPath[MFL_CONTROL_PATH_LENGTH];
        if (!MFLEnsureControlDirectory(directory, sizeof(directory))) {
            return;
        }
        int written = snprintf(
            appPath,
            sizeof(appPath),
            "%s/MetalFrameLimiterMenu.app",
            directory
        );
        if (written <= 0 || (size_t)written >= sizeof(appPath) ||
            access(appPath, R_OK) != 0) {
            if (atomic_load(&gDiagnosticsEnabled)) fprintf(stderr,
                    "MFL_METAL_HOOK menu_app_not_found path=%s\n",
                    appPath);
            fflush(stderr);
            return;
        }

        NSURL *url = [NSURL fileURLWithPath:
            [NSString stringWithUTF8String:appPath]];
        NSWorkspaceOpenConfiguration *configuration =
            [NSWorkspaceOpenConfiguration configuration];
        configuration.activates = NO;
        configuration.arguments = @[
            @"--auto-exit",
            [NSString stringWithFormat:@"%ld", (long)getpid()]
        ];
        [[NSWorkspace sharedWorkspace]
            openApplicationAtURL:url
                  configuration:configuration
              completionHandler:^(NSRunningApplication *application,
                                  NSError *error) {
            if (application == nil || error != nil) {
                if (atomic_load(&gDiagnosticsEnabled)) fprintf(stderr,
                        "MFL_METAL_HOOK menu_app_launch_failed error=%s\n",
                        (error.localizedDescription ?: @"unknown").UTF8String);
                fflush(stderr);
            }
        }];
    }
}

static id MFLNextDrawable(id self, SEL selector) {
    atomic_fetch_add(&gNextDrawableCalls, 1);

    CAMetalLayer *layer = (CAMetalLayer *)self;
    CGSize size = layer.drawableSize;
    atomic_store(&gLastWidth, (uint64_t)(size.width + 0.5));
    atomic_store(&gLastHeight, (uint64_t)(size.height + 0.5));
    if (size.width >= gMinimumWidth &&
        size.height >= gMinimumHeight) {
        uint64_t waited = MFLPacerWait(gPacer);
        atomic_fetch_add(&gLimitedCalls, 1);
        atomic_fetch_add(&gTotalWaitNS, waited);
        atomic_store(&gLastWaitNS, waited);
    }
    MFLMaybeWritePeriodicStatus();

    id drawable = ((id (*)(id, SEL))gOriginalNextDrawable)(self, selector);
    if (drawable != nil) {
        MFLPacerNoteDrawableReturned(gPacer);
    }
    return drawable;
}

__attribute__((constructor))
static void MFLInstallMetalLimiter(void) {
    const char *initialFPSEnv = getenv("MFL_LIMIT_FPS");
    double initialFPS = initialFPSEnv != NULL
        ? strtod(initialFPSEnv, NULL)
        : 0.0;
    gMinimumWidth = MFLEnvDouble("MFL_LAYER_MIN_WIDTH", 0.0);
    gMinimumHeight = MFLEnvDouble("MFL_LAYER_MIN_HEIGHT", 0.0);

    char controlDirectory[MFL_CONTROL_DIRECTORY_LENGTH];
    (void)MFLEnsureControlDirectory(
        controlDirectory,
        sizeof(controlDirectory)
    );
    (void)snprintf(
        gControlPath,
        sizeof(gControlPath),
        "%s/target_fps",
        controlDirectory
    );

    dispatch_queue_attr_t telemetryAttributes =
        dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL,
            QOS_CLASS_UTILITY,
            0
        );
    gTelemetryQueue = dispatch_queue_create(
        "io.playcover.MetalFrameLimiter.telemetry",
        telemetryAttributes
    );

    gPacer = MFLPacerCreate(initialFPS);
    if (getenv("MFL_DIAGNOSTICS") != NULL) {
        atomic_store(&gDiagnosticsEnabled, 1);
    }
    atomic_init(&gPressBehaviorMode, 0);
    atomic_init(&gMaxPressDurationNS, 200000000ULL);
    atomic_init(&gLongHoldEnabled, 1);
    atomic_init(&gLongHoldDurationNS, 200000000ULL);
    MFLoadConfigFromDisk();
    MFLPersistConfig();
    MFLStartConfigWatch();
    MFLWriteStatus("startup");
    MFLControlStart();
    snprintf(gKeyboardEventStatus, sizeof(gKeyboardEventStatus), "%s", "cgeventtap_pending");
    MFLSetGamepadMonitoringEnabled(
        atomic_load(&gGamepadShortcutEnabled)
    );
    dispatch_async(dispatch_get_main_queue(), ^{
        MFLSetKeyboardMonitoringEnabled(
            atomic_load(&gKeyboardShortcutEnabled)
        );
        MFLaunchMenuApp();
    });

    Class layerClass = objc_getClass("CAMetalLayer");
    SEL nextDrawable = sel_registerName("nextDrawable");
    Method method = class_getInstanceMethod(layerClass, nextDrawable);
    if (method == NULL || gPacer == NULL) {
        if (atomic_load(&gDiagnosticsEnabled)) fprintf(stderr, "MFL_METAL_HOOK install_failed\n");
        return;
    }

    gOriginalNextDrawable = method_getImplementation(method);
    method_setImplementation(method, (IMP)MFLNextDrawable);

    if (atomic_load(&gDiagnosticsEnabled)) fprintf(stderr,
            "MFL_METAL_HOOK installed initial_fps=%.3f min_size=%.0fx%.0f "
            "control_dir=%s\n",
            initialFPS,
            gMinimumWidth,
            gMinimumHeight,
            controlDirectory);
    fflush(stderr);
}
