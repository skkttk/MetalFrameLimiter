// SPDX-License-Identifier: GPL-3.0-only
#include "mfl_paths.h"

#include <errno.h>
#include <math.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static void PrintUsage(const char *program) {
    printf(
        "Usage:\n"
        "  %s <fps>       Set target FPS (0 disables limiting)\n"
        "  %s off         Disable limiting\n"
        "  %s toggle      Toggle between 10 FPS and disabled\n"
        "  %s status      Show current limiter status\n"
        "  %s list        Show in-game hotkeys\n"
        "\n"
        "Examples: %s 10 | %s 60 | %s 0\n",
        program, program, program, program, program, program, program, program
    );
}

static int ParseFPS(const char *text, double *fps) {
    if (strcmp(text, "off") == 0) {
        *fps = 0.0;
        return 1;
    }

    char *end = NULL;
    errno = 0;
    double parsed = strtod(text, &end);
    if (errno != 0 || end == text || *end != '\0' ||
        !isfinite(parsed) || parsed < 0.0 || parsed > 1000000.0) {
        return 0;
    }
    *fps = parsed;
    return 1;
}

static int ReadCurrentFPS(double *fps) {
    char statusPath[MFL_CONTROL_PATH_LENGTH];
    char status[4096];
    if (MFLStatusPath(statusPath, sizeof(statusPath)) &&
        MFLReadTextFile(statusPath, status, sizeof(status))) {
        char *line = strstr(status, "target_fps=");
        if (line != NULL) {
            char *end = NULL;
            double parsed = strtod(line + strlen("target_fps="), &end);
            if (end != line && isfinite(parsed) && parsed >= 0.0) {
                *fps = parsed;
                return 1;
            }
        }
    }
    return MFLReadTargetFPS(fps);
}

static double ReadSelectedFPS(void) {
    char path[MFL_CONTROL_PATH_LENGTH];
    char text[128];
    if (MFLSelectedFPSPath(path, sizeof(path)) &&
        MFLReadTextFile(path, text, sizeof(text))) {
        char *end = NULL;
        double value = strtod(text, &end);
        if (end != text && isfinite(value) && value > 0.0) {
            return value;
        }
    }
    return 10.0;
}

static int ShowStatus(void) {
    char statusPath[MFL_CONTROL_PATH_LENGTH];
    char status[4096];
    if (!MFLStatusPath(statusPath, sizeof(statusPath))) {
        fprintf(stderr, "macfl: unable to resolve status path\n");
        return 1;
    }
    if (!MFLReadTextFile(statusPath, status, sizeof(status))) {
        double target = 0.0;
        if (MFLReadTargetFPS(&target)) {
            printf("limiter not loaded; pending_target_fps=%.3f\n", target);
        } else {
            printf("limiter not loaded; no target configured\n");
        }
        return 0;
    }

    char *pidLine = strstr(status, "pid=");
    if (pidLine != NULL) {
        char *end = NULL;
        long pid = strtol(pidLine + strlen("pid="), &end, 10);
        if (end != pidLine && pid > 0) {
            errno = 0;
            if (kill((pid_t)pid, 0) != 0 && errno == ESRCH) {
                printf("limiter not loaded; last status process %ld has exited\n",
                       pid);
                printf("last_status_file=%s\n", statusPath);
                return 0;
            }
        }
    }

    fputs(status, stdout);
    if (status[0] != '\0' && status[strlen(status) - 1] != '\n') {
        putchar('\n');
    }
    return 0;
}

static void ShowHotkeys(void) {
    puts("MFL controls:");
    puts("  Keyboard shortcut  default Control+Option+Z (configurable)");
    puts("");
    puts("Gamepad:");
    puts("  Configured button  toggle enabled / disabled");
    puts("  Short press        auto-disable after configured hold time");
    puts("  Long press         keep the selected frame-rate limit");
}

static int SendGameSocketCommand(const char *json) {
    char directory[MFL_CONTROL_PATH_LENGTH];
    if (!MFLGetControlDirectory(directory, sizeof(directory))) return 0;
    char path[MFL_CONTROL_PATH_LENGTH];
    if (snprintf(path, sizeof(path), "%s/game.sock", directory) >=
        (int)sizeof(path)) {
        return 0;
    }
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, path, sizeof(address.sun_path));
    int ok = connect(fd, (struct sockaddr *)&address, sizeof(address)) == 0;
    if (ok) {
        size_t length = strlen(json);
        ok = write(fd, json, length) == (ssize_t)length;
    }
    close(fd);
    return ok;
}

int main(int argc, char **argv) {
    if (argc != 2) {
        PrintUsage(argv[0]);
        return 2;
    }

    if (strcmp(argv[1], "status") == 0) {
        return ShowStatus();
    }
    if (strcmp(argv[1], "list") == 0) {
        ShowHotkeys();
        return 0;
    }

    double target = 0.0;
    if (strcmp(argv[1], "toggle") == 0) {
        double current = 0.0;
        (void)ReadCurrentFPS(&current);
        target = current > 0.0 ? 0.0 : ReadSelectedFPS();
    } else if (!ParseFPS(argv[1], &target)) {
        fprintf(stderr, "macfl: invalid FPS value: %s\n", argv[1]);
        return 2;
    }

    char command[256];
    snprintf(command, sizeof(command),
             "{\"t\":\"cmd\",\"cmd\":\"set_target\",\"fps\":%.6f}\n",
             target);
    int sent = SendGameSocketCommand(command) != 0;
    if (!sent && !MFLWriteTargetFPS(target)) {
        fprintf(stderr, "macfl: failed to write PlayCover control file\n");
        return 1;
    }

    if (target == 0.0) {
        puts("requested: limiter disabled");
    } else {
        printf("requested: %.3f FPS\n", target);
    }
    if (sent) {
        puts("Applied via game.sock.");
    } else {
        puts("Applied via control file (plugin fallback).");
    }
    return 0;
}
