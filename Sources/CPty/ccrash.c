#include "cpty.h"
#include <execinfo.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int out = -1;
static char about[256];
static volatile sig_atomic_t told;

static void put(const char *text) { if (write(out, text, strlen(text)) < 0) { /* nothing more can be done */ } }

// Only what's safe when anything may be broken: no memory is asked for, and nothing is locked.
static void crashed(int number) {
    if (!told) {
        told = 1;
        const char *name = number == SIGSEGV ? "SIGSEGV" : number == SIGBUS ? "SIGBUS" : number == SIGILL ? "SIGILL" : number == SIGTRAP ? "SIGTRAP" : number == SIGABRT ? "SIGABRT" : "SIGFPE";
        put(about); put("\n"); put(name); put("\n");
        void *frames[64];
        backtrace_symbols_fd(frames, backtrace(frames, 64), out);
    }
    // The usual handling is back by now: it ends here, and the system makes its own report.
    raise(number);
}

void ccrash_watch(int file, const char *words) {
    out = file;
    strncpy(about, words, sizeof about - 1);
    // The first time loads a library, which can't be done in a crash.
    void *one[1];
    backtrace(one, 1);
    // Room of its own, for when the stack ran out.
    static char room[1 << 16];
    stack_t stack = {.ss_sp = room, .ss_size = sizeof room};
    sigaltstack(&stack, NULL);
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_handler = crashed;
    action.sa_flags = SA_ONSTACK | SA_RESETHAND;
    sigemptyset(&action.sa_mask);
    int all[] = {SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE};
    for (int i = 0; i < 6; i++) sigaction(all[i], &action, NULL);
}
