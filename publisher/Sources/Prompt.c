// One-use local channel. Keychain data never enters ssh's environment or argv.
#include "Bridge.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <libproc.h>
#include <poll.h>
#include <signal.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <fcntl.h>

static int address(struct sockaddr_un *a, const char *path) {
    a->sun_family = AF_UNIX;
    return path && strlcpy(a->sun_path, path, sizeof(a->sun_path)) < sizeof(a->sun_path);
}

#ifdef ASKPASS
int main(int argc, char **argv) {
    struct sockaddr_un a = {0};
    if (argc != 2 || !strstr(argv[1], "password:") ||
        !address(&a, getenv("FUTSU_PROMPT"))) return 1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 || connect(fd, (struct sockaddr *)&a, sizeof(a))) return 1;
    char buf[1024];
    ssize_t n;
    int sent = 0;
    while ((n = read(fd, buf, sizeof(buf))) > 0) {
        if (write(STDOUT_FILENO, buf, n) != n) return 1;
        sent = 1;
    }
    return !sent;
}
#else
int begin_prompt(const char *path) {
    struct sockaddr_un a = {0};
    if (!address(&a, path)) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    if (bind(fd, (struct sockaddr *)&a, sizeof(a)) || listen(fd, 1)) {
        close(fd);
        return -1;
    }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    return fd;
}

// Only respond to the direct child of the OpenSSH process we just launched.
void answer_prompt(int fd, pid_t ssh, const char *password) {
    struct pollfd p = {fd, POLLIN, 0};
    // Do not hold up an early connection failure while waiting for a prompt.
    for (int i = 0; i < 180; i++) {
        if (poll(&p, 1, 250) != 0) break;
        if (kill(ssh, 0) != 0) return;
    }
    if (!(p.revents & POLLIN)) return;
    int client = accept(fd, NULL, NULL);
    if (client < 0) return;
    pid_t peer = 0;
    socklen_t len = sizeof(peer);
    struct proc_bsdinfo info = {0};
    if (!getsockopt(client, SOL_LOCAL, LOCAL_PEERPID, &peer, &len) &&
        proc_pidinfo(peer, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) == sizeof(info) &&
        info.pbi_ppid == ssh && info.pbi_uid == geteuid()) {
        int on = 1;
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
        write(client, password, strlen(password));
    }
    close(client);
}
#endif
