#pragma once
#include <sys/types.h>
/// Starts argv[0] in a new pseudo-terminal. Returns its pid (or -1) and the terminal's end in *master.
pid_t cpty_spawn(int *master, char *const argv[], char *const envp[], const char *cwd, int cols, int rows);
int cpty_resize(int master, int cols, int rows);
/// -1 while running, else the exit code (128 + signal if killed).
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
