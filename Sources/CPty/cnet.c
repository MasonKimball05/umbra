#include "cpty.h"
#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

static int reach(int family, int port, int seconds) {
    int fd = socket(family, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    struct timeval wait = { seconds, 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait);
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, sizeof wait);
    int result;
    if (family == AF_INET6) {
        struct sockaddr_in6 at = { .sin6_family = AF_INET6, .sin6_port = htons((unsigned short)port), .sin6_addr = IN6ADDR_LOOPBACK_INIT };
        result = connect(fd, (struct sockaddr *)&at, sizeof at);
    } else {
        struct sockaddr_in at = { .sin_family = AF_INET, .sin_port = htons((unsigned short)port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
        result = connect(fd, (struct sockaddr *)&at, sizeof at);
    }
    if (result == 0) return fd;
    close(fd);
    return -1;
}

int cnet_connect(int port, int seconds) { return reach(AF_INET, port, seconds); }

static int take(int port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    struct sockaddr_in at = { .sin_family = AF_INET, .sin_port = htons((unsigned short)port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t size = sizeof at;
    int found = bind(fd, (struct sockaddr *)&at, size) == 0 && getsockname(fd, (struct sockaddr *)&at, &size) == 0 ? ntohs(at.sin_port) : -1;
    close(fd);
    return found;
}

int cnet_free_port(int wanted) {
    if (wanted > 1023 && wanted < 65536) {
        // A browser tries both kinds of address for localhost, so neither may be someone else's.
        int four = reach(AF_INET, wanted, 1), six = reach(AF_INET6, wanted, 1);
        if (four >= 0) close(four);
        if (six >= 0) close(six);
        if (four < 0 && six < 0 && take(wanted) == wanted) return wanted;
    }
    return take(0);
}
