#pragma once
#include <sys/types.h>
/// Starts argv[0] in a new pseudo-terminal. Returns its pid (or -1) and the terminal's end in *master.
pid_t cpty_spawn(int *master, char *const argv[], char *const envp[], const char *cwd, int cols, int rows);
/// Starts argv[0] without a terminal, first in a process group of its own. -1 for `in` is nothing to read, and for the
/// others the same as Umbra's. Its pid, or -1 with errno when it can't be started.
pid_t cpty_start(char *const argv[], char *const envp[], const char *cwd, int in, int out, int err);
/// Until it has ended. It still has to be reaped, so its pid stays its own.
void cpty_await(pid_t pid);
int cpty_resize(int master, int cols, int rows);
/// The exit code (128 + signal if killed). -2: still running, if not told to wait. -1: there is none.
int cpty_reap(pid_t pid, int block);
/// Whether the shell itself is in front (1), or a program it started is (0). -1 if it can't be told.
int cpty_at_prompt(int master, pid_t shell);
/// 1 while a program reads a line without showing it, which is how passwords are asked for.
int cpty_hides_typing(int master);
/// The folder a process is in. 0 when found.
int cpty_folder(pid_t pid, char *path, int size);
/// A socket only this computer can reach, at a path. The descriptor, or -1.
int csock_listen(const char *path);
int csock_connect(const char *path);
/// The next caller, if it's the same user. -1 when the socket is closed, -2 to try again.
int csock_accept(int listener);
/// From now on, a crash writes `about` and where it happened to the file, then ends Umbra as it would have.
void ccrash_watch(int file, const char *about);
/// A connection to a port on this computer, or -1. Reading and writing give up after so many seconds.
int cnet_connect(int port, int seconds);
/// A port nothing uses on this computer: the wanted one when it's free. -1 if there's none.
int cnet_free_port(int wanted);
