#define _GNU_SOURCE
#include "cpty.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#ifdef __APPLE__
#include <libproc.h>
#include <util.h>
#else
#include <pty.h>
#endif

// Swift can't call fork, and only async-signal-safe calls are allowed between fork and exec.
pid_t cpty_spawn(int *master, char *const argv[], char *const envp[], const char *cwd, int cols, int rows) {
    struct winsize size = {.ws_row = (unsigned short)rows, .ws_col = (unsigned short)cols};
    pid_t pid = forkpty(master, NULL, NULL, &size);
    if (pid == 0) {
        for (int s = 1; s < 32; s++) signal(s, SIG_DFL);
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        // What Umbra has open is no business of the program's, and holding it would keep others from ending.
#ifdef __APPLE__
        int most = getdtablesize();
        for (int fd = 3; fd < (most < 10240 ? most : 10240); fd++) close(fd);
#else
        close_range(3, ~0U, 0);
#endif
        if (cwd && chdir(cwd) != 0) { /* stay where we are */ }
        execve(argv[0], argv, envp);
        _exit(127);
    }
    if (pid > 0) fcntl(*master, F_SETFD, FD_CLOEXEC);
    return pid;
}

int cpty_resize(int master, int cols, int rows) {
    struct winsize size = {.ws_row = (unsigned short)rows, .ws_col = (unsigned short)cols};
    return ioctl(master, TIOCSWINSZ, &size);
}

int cpty_reap(pid_t pid, int block) {
    int status;
    pid_t got;
    do got = waitpid(pid, &status, block ? 0 : WNOHANG); while (got < 0 && errno == EINTR);
    if (got != pid) return -1;
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

int cpty_at_prompt(int master, pid_t shell) {
    pid_t front = tcgetpgrp(master);
    return front < 0 ? -1 : front == shell;
}

int cpty_hides_typing(int master) {
    struct termios t;
    if (tcgetattr(master, &t) != 0) return 0;
    // Line editors turn ICANON off as well; a password prompt keeps it.
    return !(t.c_lflag & ECHO) && (t.c_lflag & ICANON);
}

int cpty_folder(pid_t pid, char *path, int size) {
#ifdef __APPLE__
    struct proc_vnodepathinfo info;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, sizeof info) != sizeof info) return -1;
    return strlcpy(path, info.pvi_cdir.vip_path, size) < (size_t)size ? 0 : -1;
#else
    char link[64];
    snprintf(link, sizeof link, "/proc/%d/cwd", (int)pid);
    ssize_t n = readlink(link, path, size - 1);
    if (n < 0) return -1;
    path[n] = 0;
    return 0;
#endif
}
