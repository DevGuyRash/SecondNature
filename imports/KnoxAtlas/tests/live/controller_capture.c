#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/un.h>
#include <unistd.h>

static int capture(int fd)
{
    const char *rdev_text = getenv("ATLAS_PAD_RDEV");
    struct stat status;
    if (fd < 0 || !rdev_text || fstat(fd, &status) != 0 ||
        !S_ISCHR(status.st_mode) || status.st_rdev != strtoull(rdev_text, NULL, 10))
        return fd;

    const char *name = getenv("ATLAS_PAD_NAME");
    const char *phys = getenv("ATLAS_PAD_PHYS");
    const char *endpoint = getenv("ATLAS_PAD_SOCKET");
    const char *nonce = getenv("ATLAS_PAD_NONCE");
    const char *owner = getenv("ATLAS_PAD_OWNER");
    char actual_name[256] = {0};
    char actual_phys[256] = {0};
    int connection = -1;
    if (!name || !phys || !endpoint || !nonce || !owner ||
        strlen(endpoint) >= sizeof(((struct sockaddr_un *)0)->sun_path) ||
        strlen(nonce) != 32 ||
        ioctl(fd, EVIOCGNAME(sizeof(actual_name)), actual_name) < 0 ||
        ioctl(fd, EVIOCGPHYS(sizeof(actual_phys)), actual_phys) < 0 ||
        strcmp(name, actual_name) || strcmp(phys, actual_phys))
        goto fail;

    connection = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
    if (connection < 0)
        goto fail;
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    strcpy(address.sun_path, endpoint);
    struct timeval timeout = {.tv_sec = 20};
    if (setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) ||
        setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) ||
        connect(connection, (struct sockaddr *)&address, sizeof(address)))
        goto fail;
    struct ucred peer;
    socklen_t peer_size = sizeof(peer);
    if (getsockopt(connection, SOL_SOCKET, SO_PEERCRED, &peer, &peer_size) ||
        peer.uid != getuid() || peer.pid != strtol(owner, NULL, 10))
        goto fail;

    if (syscall(SYS_ioctl, fd, EVIOCGRAB, 1) != 0)
        goto fail;
    char control[CMSG_SPACE(sizeof(int))] = {0};
    struct iovec vector = {.iov_base = (void *)nonce, .iov_len = 32};
    struct msghdr message = {.msg_iov = &vector, .msg_iovlen = 1,
                            .msg_control = control, .msg_controllen = sizeof(control)};
    struct cmsghdr *header = CMSG_FIRSTHDR(&message);
    header->cmsg_level = SOL_SOCKET;
    header->cmsg_type = SCM_RIGHTS;
    header->cmsg_len = CMSG_LEN(sizeof(int));
    memcpy(CMSG_DATA(header), &fd, sizeof(fd));
    char answer = 0;
    if (sendmsg(connection, &message, MSG_NOSIGNAL) != 32 ||
        recv(connection, &answer, 1, 0) != 1 || answer != 'A')
        goto fail;
    close(connection);
    return fd;

fail:
    if (connection >= 0)
        close(connection);
    close(fd);
    errno = EACCES;
    return -1;
}

static mode_t open_mode(int flags, va_list args)
{
    if ((flags & O_CREAT) || (flags & O_TMPFILE) == O_TMPFILE)
        return (mode_t)va_arg(args, int);
    return 0;
}

int open(const char *path, int flags, ...)
{
    va_list args;
    va_start(args, flags);
    mode_t mode = open_mode(flags, args);
    va_end(args);
    return capture((int)syscall(SYS_openat, AT_FDCWD, path, flags, mode));
}

int open64(const char *path, int flags, ...)
{
    va_list args;
    va_start(args, flags);
    mode_t mode = open_mode(flags, args);
    va_end(args);
    return capture((int)syscall(SYS_openat, AT_FDCWD, path, flags | O_LARGEFILE, mode));
}

int openat(int directory, const char *path, int flags, ...)
{
    va_list args;
    va_start(args, flags);
    mode_t mode = open_mode(flags, args);
    va_end(args);
    return capture((int)syscall(SYS_openat, directory, path, flags, mode));
}

int openat64(int directory, const char *path, int flags, ...)
{
    va_list args;
    va_start(args, flags);
    mode_t mode = open_mode(flags, args);
    va_end(args);
    return capture((int)syscall(SYS_openat, directory, path, flags | O_LARGEFILE, mode));
}

static int no_mode_flags(int flags)
{
    if ((flags & O_CREAT) || (flags & O_TMPFILE) == O_TMPFILE) {
        errno = EINVAL;
        return -1;
    }
    return 0;
}

int __open_2(const char *path, int flags) { return no_mode_flags(flags) ? -1 : open(path, flags); }
int __open64_2(const char *path, int flags) { return no_mode_flags(flags) ? -1 : open64(path, flags); }
int __openat_2(int directory, const char *path, int flags) { return no_mode_flags(flags) ? -1 : openat(directory, path, flags); }
int __openat64_2(int directory, const char *path, int flags) { return no_mode_flags(flags) ? -1 : openat64(directory, path, flags); }

#if !defined(__x86_64__)
#error "The capture library is limited to the qualified Linux x86_64 runtime"
#endif

int atlas_controller_ioctl_guard(int fd, unsigned long request, unsigned long argument)
{
    const char *rdev_text = getenv("ATLAS_PAD_RDEV");
    struct stat status;
    if (rdev_text && (request == EVIOCGRAB || request == EVIOCREVOKE) &&
        fstat(fd, &status) == 0 && S_ISCHR(status.st_mode) &&
        status.st_rdev == strtoull(rdev_text, NULL, 10)) {
        errno = EPERM;
        return -1;
    }
    return (int)syscall(SYS_ioctl, fd, request, argument);
}

/* Preserve the third argument register even for libc ioctls with no argument. */
__asm__(".globl ioctl\n.type ioctl,@function\nioctl:\njmp atlas_controller_ioctl_guard\n.size ioctl,.-ioctl\n");
