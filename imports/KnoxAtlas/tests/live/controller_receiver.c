#define _GNU_SOURCE
#include <errno.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/ioctl.h>
#include <sys/syscall.h>
#include <unistd.h>

int main(int argc, char **argv)
{
    if (argc == 3 && !strcmp(argv[1], "contract")) {
        const char *path = argv[2];
        int (*fortified)(const char *, int) = dlsym(RTLD_DEFAULT, "__open_2");
        int (*fortified64)(const char *, int) = dlsym(RTLD_DEFAULT, "__open64_2");
        int (*fortifiedat)(int, const char *, int) = dlsym(RTLD_DEFAULT, "__openat_2");
        int (*fortifiedat64)(int, const char *, int) = dlsym(RTLD_DEFAULT, "__openat64_2");
        if (!fortified || !fortified64 || !fortifiedat || !fortifiedat64)
            return 10;
        for (int index = 0; index < 2; index++) {
            int flags = index ? O_TMPFILE | O_RDWR : O_CREAT | O_RDWR;
            if (fortified(path, flags) != -1 || errno != EINVAL ||
                fortified64(path, flags) != -1 || errno != EINVAL ||
                fortifiedat(AT_FDCWD, path, flags) != -1 || errno != EINVAL ||
                fortifiedat64(AT_FDCWD, path, flags) != -1 || errno != EINVAL)
                return 11;
        }
        int ordinary = open(path, O_CREAT | O_EXCL | O_RDWR, 0600);
        if (ordinary < 0 || write(ordinary, "x", 1) != 1)
            return 12;
        close(ordinary);
        int copies[4] = {open(path, O_RDONLY), open64(path, O_RDONLY),
                         openat(AT_FDCWD, path, O_RDONLY), openat64(AT_FDCWD, path, O_RDONLY)};
        for (int index = 0; index < 4; index++) {
            char value = 0;
            if (copies[index] < 0 || read(copies[index], &value, 1) != 1 || value != 'x')
                return 13;
            close(copies[index]);
        }
        int channel[2];
        int available = 0;
        if (pipe(channel) || write(channel[1], "y", 1) != 1 ||
            ioctl(channel[0], FIONREAD, &available) || available != 1 ||
            ioctl(channel[0], FIOCLEX) || !(fcntl(channel[0], F_GETFD) & FD_CLOEXEC))
            return 14;
        close(channel[0]);
        close(channel[1]);
        unlink(path);
        puts("{\"fortified_no_mode_flags\":true,\"nonowned_open_and_ioctl\":true}");
        return 0;
    }
    if (argc == 5 && !strcmp(argv[1], "guardian")) {
        int held = atoi(argv[2]);
        struct stat status;
        if (fstat(held, &status) || !S_ISCHR(status.st_mode) ||
            status.st_rdev != strtoull(argv[4], NULL, 10))
            return 4;
        int owner = (int)syscall(SYS_pidfd_open, atoi(argv[3]), 0);
        if (owner < 0)
            return 5;
        setvbuf(stdout, NULL, _IOLBF, 0);
        puts("{\"guardian_ready\":true}");
        struct pollfd life[2] = {{.fd = held, .events = 0}, {.fd = owner, .events = POLLIN}};
        while (poll(life, 2, -1) >= 0) {
            if (life[0].revents & (POLLERR | POLLHUP))
                break;
            if (life[1].revents & POLLIN) {
                close(owner);
                owner = -1;
                life[1].fd = -1;
            }
        }
        if (owner >= 0)
            close(owner);
        close(held);
        return 0;
    }
    if (argc != 4 || (strcmp(argv[1], "monitor") && strcmp(argv[1], "receiver")))
        return 2;
    int fd = open(argv[2], O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    struct stat status;
    if (fd < 0 || fstat(fd, &status) || !S_ISCHR(status.st_mode) ||
        status.st_rdev != strtoull(argv[3], NULL, 10)) {
        perror("exact owned controller open");
        return 3;
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    puts("{\"ready\":true}");
    struct pollfd pending[2] = {{.fd = fd, .events = POLLIN}, {.fd = STDIN_FILENO, .events = POLLIN}};
    while (poll(pending, 2, -1) >= 0) {
        if (pending[1].revents & POLLIN) {
            char command[32];
            if (!fgets(command, sizeof(command), stdin))
                break;
            if (!strncmp(command, "close", 5)) {
                close(fd);
                pending[0].fd = -1;
                fd = -1;
                puts("{\"closed\":true}");
            } else if (!strncmp(command, "ungrab", 6)) {
                int result = ioctl(fd, EVIOCGRAB, 0);
                printf("{\"ungrab\":%d,\"errno\":%d}\n", result, errno);
            } else if (!strncmp(command, "revoke", 6)) {
                int result = ioctl(fd, EVIOCREVOKE, 0);
                printf("{\"revoke\":%d,\"errno\":%d}\n", result, errno);
            } else if (!strncmp(command, "quit", 4)) {
                break;
            }
        }
        if ((pending[1].revents & POLLHUP) && !strcmp(argv[1], "receiver"))
            break;
        if (pending[0].revents & POLLIN) {
            struct input_event events[64];
            ssize_t count = read(fd, events, sizeof(events));
            if (count < 0 && errno != EAGAIN) {
                puts("{\"removed\":true}");
                break;
            }
            for (ssize_t index = 0; index < count / (ssize_t)sizeof(events[0]); index++)
                printf("{\"type\":%u,\"code\":%u,\"value\":%d}\n", events[index].type, events[index].code, events[index].value);
        }
        if (pending[0].revents & (POLLHUP | POLLERR)) {
            puts("{\"removed\":true}");
            break;
        }
    }
    if (fd >= 0)
        close(fd);
    return 0;
}
