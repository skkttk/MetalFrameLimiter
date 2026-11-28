// SPDX-License-Identifier: GPL-3.0-only
#include "mfl_paths.h"

#include <errno.h>
#include <math.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static int MFLJoinPath(char *output,
                      size_t outputLength,
                      const char *directory,
                      const char *name) {
    int written = snprintf(output, outputLength, "%s/%s", directory, name);
    return written > 0 && (size_t)written < outputLength;
}

int MFLGetControlDirectory(char *output, size_t outputLength) {
    if (output == NULL || outputLength == 0) {
        return 0;
    }

    const char *override = getenv("MFL_CONTROL_DIR");
    if (override != NULL && *override != '\0') {
        int written = snprintf(output, outputLength, "%s", override);
        return written > 0 && (size_t)written < outputLength;
    }

    struct passwd *entry = getpwuid(getuid());
    const char *home = entry == NULL ? getenv("HOME") : entry->pw_dir;
    if (home == NULL || *home == '\0') {
        return 0;
    }

    int written = snprintf(
        output,
        outputLength,
        "%s/Library/Containers/io.playcover.PlayCover/MetalFrameLimiter",
        home
    );
    return written > 0 && (size_t)written < outputLength;
}

int MFLEnsureControlDirectory(char *output, size_t outputLength) {
    if (!MFLGetControlDirectory(output, outputLength)) {
        return 0;
    }

    if (mkdir(output, 0755) == 0 || errno == EEXIST) {
        struct stat info;
        return stat(output, &info) == 0 && S_ISDIR(info.st_mode);
    }
    return 0;
}

int MFLTargetPath(char *output, size_t outputLength) {
    char directory[MFL_CONTROL_DIRECTORY_LENGTH];
    return MFLGetControlDirectory(directory, sizeof(directory)) &&
           MFLJoinPath(output, outputLength, directory, "target_fps");
}

int MFLStatusPath(char *output, size_t outputLength) {
    char directory[MFL_CONTROL_DIRECTORY_LENGTH];
    return MFLGetControlDirectory(directory, sizeof(directory)) &&
           MFLJoinPath(output, outputLength, directory, "status.txt");
}

int MFLDiagnosticsDirectoryPath(char *output, size_t outputLength) {
    char directory[MFL_CONTROL_DIRECTORY_LENGTH];
    return MFLGetControlDirectory(directory, sizeof(directory)) &&
           MFLJoinPath(output, outputLength, directory, "log");
}

int MFLDiagnosticsPath(char *output, size_t outputLength) {
    char directory[MFL_CONTROL_DIRECTORY_LENGTH];
    if (!MFLDiagnosticsDirectoryPath(directory, sizeof(directory))) {
        return 0;
    }
    return MFLJoinPath(output, outputLength, directory, "diagnostics.log");
}

int MFLLogPath(char *output, size_t outputLength) {
    char directory[MFL_CONTROL_DIRECTORY_LENGTH];
    return MFLGetControlDirectory(directory, sizeof(directory)) &&
           MFLJoinPath(output, outputLength, directory, "limiter.log");
}

int MFLControlFilePath(const char *name,
                      char *output,
                      size_t outputLength) {
    char directory[MFL_CONTROL_DIRECTORY_LENGTH];
    return name != NULL &&
           MFLGetControlDirectory(directory, sizeof(directory)) &&
           MFLJoinPath(output, outputLength, directory, name);
}

int MFLGamepadBindingPath(char *output, size_t outputLength) {
    return MFLControlFilePath("gamepad_binding.txt", output, outputLength);
}

int MFLGamepadCaptureRequestPath(char *output, size_t outputLength) {
    return MFLControlFilePath("gamepad_capture_request.txt",
                             output,
                             outputLength);
}

int MFLGamepadCapturedButtonPath(char *output, size_t outputLength) {
    return MFLControlFilePath("gamepad_captured_button.txt",
                             output,
                             outputLength);
}

int MFLGamepadShortcutEnabledPath(char *output, size_t outputLength) {
    return MFLControlFilePath("gamepad_shortcut_enabled.txt",
                             output,
                             outputLength);
}

int MFLSelectedFPSPath(char *output, size_t outputLength) {
    return MFLControlFilePath("selected_fps.txt", output, outputLength);
}

int MFLKeyboardShortcutPath(char *output, size_t outputLength) {
    return MFLControlFilePath("keyboard_shortcut.txt",
                             output,
                             outputLength);
}

int MFLKeyboardCaptureRequestPath(char *output, size_t outputLength) {
    return MFLControlFilePath("keyboard_capture_request.txt",
                             output,
                             outputLength);
}

int MFLShortPressEnabledPath(char *output, size_t outputLength) {
    return MFLControlFilePath("short_press_enabled.txt",
                             output,
                             outputLength);
}

int MFLShortPressDurationPath(char *output, size_t outputLength) {
    return MFLControlFilePath("short_press_duration_ms.txt",
                             output,
                             outputLength);
}

int MFLPressBehaviorModePath(char *output, size_t outputLength) {
    return MFLControlFilePath("press_behavior_mode.txt",
                             output,
                             outputLength);
}

int MFLMaxPressDurationPath(char *output, size_t outputLength) {
    return MFLControlFilePath("max_press_duration_ms.txt",
                             output,
                             outputLength);
}

int MFLongHoldEnabledPath(char *output, size_t outputLength) {
    return MFLControlFilePath("long_hold_enabled.txt",
                             output,
                             outputLength);
}

int MFLongHoldDurationPath(char *output, size_t outputLength) {
    return MFLControlFilePath("long_hold_duration_ms.txt",
                             output,
                             outputLength);
}

int MFLReadTextFile(const char *path, char *output, size_t outputLength) {
    if (path == NULL || output == NULL || outputLength == 0) {
        return 0;
    }

    FILE *file = fopen(path, "r");
    if (file == NULL) {
        return 0;
    }

    size_t count = fread(output, 1, outputLength - 1, file);
    int closed = fclose(file);
    if (closed != 0) {
        return 0;
    }
    output[count] = '\0';
    return 1;
}

int MFLWriteTextFileAtomic(const char *path, const char *text) {
    if (path == NULL || text == NULL) {
        return 0;
    }

    char temporary[MFL_CONTROL_PATH_LENGTH];
    int written = snprintf(
        temporary,
        sizeof(temporary),
        "%s.tmp.%ld",
        path,
        (long)getpid()
    );
    if (written <= 0 || (size_t)written >= sizeof(temporary)) {
        return 0;
    }

    FILE *file = fopen(temporary, "w");
    if (file == NULL) {
        return 0;
    }
    int saved = fprintf(file, "%s", text) >= 0;
    saved = fflush(file) == 0 && saved;
    saved = fsync(fileno(file)) == 0 && saved;
    saved = fclose(file) == 0 && saved;
    if (!saved) {
        unlink(temporary);
        return 0;
    }
    if (rename(temporary, path) != 0) {
        unlink(temporary);
        return 0;
    }
    return 1;
}

int MFLReadTargetFPS(double *targetFPS) {
    if (targetFPS == NULL) {
        return 0;
    }

    char path[MFL_CONTROL_PATH_LENGTH];
    char text[128];
    if (!MFLTargetPath(path, sizeof(path)) ||
        !MFLReadTextFile(path, text, sizeof(text))) {
        return 0;
    }

    char *end = NULL;
    double parsed = strtod(text, &end);
    if (end == text || !isfinite(parsed) || parsed < 0.0) {
        return 0;
    }
    *targetFPS = parsed;
    return 1;
}

int MFLWriteTargetFPS(double targetFPS) {
    char directory[MFL_CONTROL_DIRECTORY_LENGTH];
    char path[MFL_CONTROL_PATH_LENGTH];
    char text[64];
    if (!isfinite(targetFPS) || targetFPS < 0.0 ||
        !MFLEnsureControlDirectory(directory, sizeof(directory)) ||
        !MFLTargetPath(path, sizeof(path))) {
        return 0;
    }

    snprintf(text, sizeof(text), "%.3f\n", targetFPS);
    return MFLWriteTextFileAtomic(path, text);
}
