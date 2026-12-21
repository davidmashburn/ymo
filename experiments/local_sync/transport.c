// Test-only blocking Unix streams in the runner's private working directory.
#define _POSIX_C_SOURCE 200809L
#include <arpa/inet.h>
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

static const struct sockaddr_un endpoint = {
    .sun_family = AF_UNIX, .sun_path = "peer.sock"
};

int32_t local_start(int32_t server) {
    signal(SIGPIPE, SIG_IGN);
    alarm(15);  // Bound startup, accepts and reads even if the other peer exits.
    if (!server) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    if (bind(fd, (const struct sockaddr *)&endpoint, sizeof endpoint) ||
        listen(fd, 1)) {
        close(fd);
        return -1;
    }
    return fd;
}

int32_t local_open(int32_t listener) {
    if (listener >= 0) return accept(listener, NULL, NULL);
    for (;;) {
        int fd = socket(AF_UNIX, SOCK_STREAM, 0);
        if (fd < 0) return -1;
        if (!connect(fd, (const struct sockaddr *)&endpoint, sizeof endpoint))
            return fd;
        int error = errno;
        close(fd);
        if (error != ENOENT && error != ECONNREFUSED) return -1;
        // The client can start before the listener is ready.
        const struct timespec delay = {.tv_nsec = 10000000};
        nanosleep(&delay, NULL);
    }
}

// Force fragmented headers and payloads even when the kernel coalesces writes.
static int send_all(int fd, const uint8_t *data, size_t left) {
    while (left) {
        ssize_t n = write(fd, data, left > 2 ? 2 : left);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return 0;
        data += n;
        left -= (size_t)n;
    }
    return 1;
}

enum ReadStatus { IO_ERROR = -1, TRUNCATED = -2, INVALID_SIZE = -3 };

static int read_all(int fd, uint8_t *data, size_t left) {
    while (left) {
        ssize_t n = read(fd, data, left > 2 ? 2 : left);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) return IO_ERROR;
        if (!n) return TRUNCATED;
        data += n;
        left -= (size_t)n;
    }
    return 0;
}

int32_t local_header(int32_t fd, uint32_t length) {
    uint32_t wire = htonl(length);
    return send_all(fd, (const uint8_t *)&wire, sizeof wire);
}

int32_t local_send(int32_t fd, const uint8_t *data, intptr_t length) {
    if (length <= 0 || length > UINT32_MAX) return 0;
    return local_header(fd, (uint32_t)length) && send_all(fd, data, (size_t)length);
}

intptr_t local_receive(int32_t fd, uint8_t *out, intptr_t capacity) {
    uint32_t wire;
    int status = read_all(fd, (uint8_t *)&wire, sizeof wire);
    if (status) return status;
    uint32_t length = ntohl(wire);
    if (!length || length > capacity) return INVALID_SIZE;
    status = read_all(fd, out, length);
    return status ? (intptr_t)status : (intptr_t)length;
}

// Send a partial frame, then close the write side to make EOF deterministic.
int32_t local_interrupt(int32_t fd, uint32_t declared, const uint8_t *prefix) {
    return local_header(fd, declared) && send_all(fd, prefix, 1) && !shutdown(fd, SHUT_WR);
}
