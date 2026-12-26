#define _GNU_SOURCE
#include "cpty.h"
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

static int name(struct sockaddr_un *a, const char *path) {
    memset(a, 0, sizeof *a);
    a->sun_family = AF_UNIX;
    if (strlen(path) >= sizeof a->sun_path) { errno = ENAMETOOLONG; return -1; }
    strcpy(a->sun_path, path);
    return 0;
}

int csock_connect(const char *path) {
    struct sockaddr_un a;
    if (name(&a, path)) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (connect(fd, (struct sockaddr *)&a, sizeof a) == 0) return fd;
    close(fd);
    return -1;
}

int csock_listen(const char *path) {
    struct sockaddr_un a;
    if (name(&a, path)) return -1;
    int other = csock_connect(path);
    if (other >= 0) { close(other); errno = EADDRINUSE; return -1; }
    struct stat info;
    // Only ever clears away an old socket, not a file that happens to be there.
    if (lstat(path, &info) == 0 && S_ISSOCK(info.st_mode)) unlink(path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (bind(fd, (struct sockaddr *)&a, sizeof a) == 0 && chmod(path, 0600) == 0 && listen(fd, 16) == 0) return fd;
    close(fd);
    return -1;
}

int csock_accept(int listener) {
#ifdef __APPLE__
    int fd = accept(listener, NULL, NULL);
#else
    int fd = accept4(listener, NULL, NULL, SOCK_CLOEXEC);
#endif
    if (fd < 0) return errno == EINTR || errno == ECONNABORTED || errno == EMFILE ? -2 : -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    uid_t user = (uid_t)-1;
#ifdef __APPLE__
    gid_t group;
    if (getpeereid(fd, &user, &group) != 0) user = (uid_t)-1;
#else
    struct ucred who;
    socklen_t size = sizeof who;
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &who, &size) == 0) user = who.uid;
#endif
    if (user == getuid()) return fd;
    close(fd);
    return -2;
}
