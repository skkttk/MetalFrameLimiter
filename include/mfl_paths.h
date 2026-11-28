// SPDX-License-Identifier: GPL-3.0-only
#ifndef MFL_PATHS_H
#define MFL_PATHS_H

#include <limits.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MFL_CONTROL_DIRECTORY_LENGTH PATH_MAX
#define MFL_CONTROL_PATH_LENGTH PATH_MAX

/*
 * Returns the user-writable PlayCover control directory:
 *   ~/Library/Containers/io.playcover.PlayCover/MetalFrameLimiter
 *
 * Test hosts can override it with MFL_CONTROL_DIR.
 */
int MFLGetControlDirectory(char *output, size_t outputLength);
int MFLEnsureControlDirectory(char *output, size_t outputLength);

int MFLTargetPath(char *output, size_t outputLength);
int MFLStatusPath(char *output, size_t outputLength);
int MFLDiagnosticsDirectoryPath(char *output, size_t outputLength);
int MFLDiagnosticsPath(char *output, size_t outputLength);
int MFLLogPath(char *output, size_t outputLength);
int MFLControlFilePath(const char *name,
                      char *output,
                      size_t outputLength);
int MFLGamepadBindingPath(char *output, size_t outputLength);
int MFLGamepadCaptureRequestPath(char *output, size_t outputLength);
int MFLGamepadCapturedButtonPath(char *output, size_t outputLength);
int MFLGamepadShortcutEnabledPath(char *output, size_t outputLength);
int MFLSelectedFPSPath(char *output, size_t outputLength);
int MFLKeyboardShortcutPath(char *output, size_t outputLength);
int MFLKeyboardCaptureRequestPath(char *output, size_t outputLength);
int MFLShortPressEnabledPath(char *output, size_t outputLength);
int MFLShortPressDurationPath(char *output, size_t outputLength);
int MFLPressBehaviorModePath(char *output, size_t outputLength);
int MFLMaxPressDurationPath(char *output, size_t outputLength);
int MFLongHoldEnabledPath(char *output, size_t outputLength);
int MFLongHoldDurationPath(char *output, size_t outputLength);

int MFLReadTargetFPS(double *targetFPS);
int MFLWriteTargetFPS(double targetFPS);

int MFLReadTextFile(const char *path, char *output, size_t outputLength);
int MFLWriteTextFileAtomic(const char *path, const char *text);

#ifdef __cplusplus
}
#endif

#endif
