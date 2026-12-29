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

// For a new program: ordinary signals, and nothing Umbra has open. Holding that would keep others from ending.
static void clean(int first) {
    for (int s = 1; s < 32; s++) signal(s, SIG_DFL);
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
#ifdef __APPLE__
    int most = getdtablesize();
    for (int fd = first; fd < (most < 10240 ? most : 10240); fd++) close(fd);
#else
    close_range(first, ~0U, 0);
#endif
}

pid_t cpty_start(char *const argv[], char *const envp[], const char *cwd, int in, int out, int err) {
    int news[2];
    if (pipe(news) != 0) return -1;
    fcntl(news[0], F_SETFD, FD_CLOEXEC);
    fcntl(news[1], F_SETFD, FD_CLOEXEC);
    pid_t pid = fork();
    if (pid == 0) {
        setpgid(0, 0);
        // Above the ones a program expects, so none is lost while they're put in place.
        int from[3] = { in >= 0 ? fcntl(in, F_DUPFD, 10) : open("/dev/null", O_RDONLY), out >= 0 ? fcntl(out, F_DUPFD, 10) : -1, err >= 0 ? fcntl(err, F_DUPFD, 10) : -1 };
        int tell = fcntl(news[1], F_DUPFD, 10);
        for (int i = 0; i < 3; i++) if (from[i] >= 0) dup2(from[i], i);
        if (tell != 3) dup2(tell, 3);
        fcntl(3, F_SETFD, FD_CLOEXEC);
        clean(4);
        if (cwd && chdir(cwd) != 0) { /* stay where we are */ }
        execve(argv[0], argv, envp);
        int why = errno;
        (void)!write(3, &why, sizeof why);
        _exit(127);
    }
    int failed = errno, why = 0;
    close(news[1]);
    if (pid > 0) {
        setpgid(pid, pid);
        ssize_t n;
        do n = read(news[0], &why, sizeof why); while (n < 0 && errno == EINTR);
        if (n == sizeof why) { cpty_reap(pid, 1); pid = -1; failed = why; }
    }
    close(news[0]);
    errno = failed;
    return pid;
}

void cpty_await(pid_t pid) {
    while (1) {
        siginfo_t info;
        memset(&info, 0, sizeof info);
        if (waitid(P_PID, (id_t)pid, &info, WEXITED | WNOWAIT) != 0) { if (errno == EINTR) continue; return; }
        if (info.si_code == CLD_EXITED || info.si_code == CLD_KILLED || info.si_code == CLD_DUMPED) return;
        // macOS also comes back for one that's only held still.
        usleep(2000);
    }
}

// Swift can't call fork, and only async-signal-safe calls are allowed between fork and exec.
pid_t cpty_spawn(int *master, char *const argv[], char *const envp[], const char *cwd, int cols, int rows) {
    struct winsize size = {.ws_row = (unsigned short)rows, .ws_col = (unsigned short)cols};
    pid_t pid = forkpty(master, NULL, NULL, &size);
    if (pid == 0) {
        clean(3);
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
    if (got == 0) return -2;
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
