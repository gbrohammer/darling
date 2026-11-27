// A kqueue that watches a process for NOTE_EXIT only must not become readable when that
// process forks: on macOS a kqueue fd is readable only when kevent() has an event to return.
// Programs (Edge WebView2's client) watch such a kqueue with CFFileDescriptor and then call
// kevent() without a timeout, which never returned on Darling.
//
// Build: guest-cc.sh -o kqueue-proc-unwanted-events kqueue-proc-unwanted-events.c
// Expected output: PASS, exit 0 (also on macOS). Run under a host-side timeout.

#include <sys/event.h>
#include <sys/wait.h>
#include <poll.h>
#include <stdio.h>
#include <unistd.h>

int main(void) {
    int go[2];
    pipe(go);
    pid_t child = fork();
    if (child == 0) {
        char c;
        read(go[0], &c, 1); // wait until the parent watches us
        pid_t grandchild = fork();
        if (grandchild == 0)
            _exit(0);
        waitpid(grandchild, NULL, 0);
        usleep(800 * 1000);
        _exit(7);
    }

    int kq = kqueue();
    struct kevent change;
    EV_SET(&change, child, EVFILT_PROC, EV_ADD | EV_ENABLE, NOTE_EXIT, 0, NULL);
    if (kevent(kq, &change, 1, NULL, 0, NULL) != 0) {
        perror("kevent add");
        return 1;
    }
    write(go[1], "x", 1);

    // The child forks now and exits after 0.8 s; nothing may be readable before that.
    struct pollfd pfd = { .fd = kq, .events = POLLIN };
    int ready = poll(&pfd, 1, 400);
    if (ready != 0) {
        printf("FAIL: kqueue readable (%d) after the watched process forked\n", ready);
        return 1;
    }

    struct kevent event;
    int n = kevent(kq, NULL, 0, &event, 1, NULL);
    if (n != 1 || event.ident != (uintptr_t)child || !(event.fflags & NOTE_EXIT)) {
        printf("FAIL: kevent returned %d, ident %lu, fflags 0x%x\n", n, (unsigned long)event.ident, event.fflags);
        return 1;
    }
    waitpid(child, NULL, 0);
    printf("PASS\n");
    return 0;
}
