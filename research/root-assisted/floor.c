// Lower bound only. A synthetic event has no display or keyguard semantics.
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <sys/signalfd.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>

static void sample(const char *label) {
    struct timespec t, cpu;
    clock_gettime(CLOCK_BOOTTIME, &t);
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &cpu);
    printf("%s pid=%d elapsedMs=%lld cpuUs=%lld\n", label, getpid(),
        t.tv_sec*1000LL + t.tv_nsec/1000000, cpu.tv_sec*1000000LL + cpu.tv_nsec/1000);
    fflush(stdout);
}

int main(void) {
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGUSR1);
    if (sigprocmask(SIG_BLOCK, &mask, NULL)) return 1;
    struct pollfd fds[] = {
        {signalfd(-1, &mask, SFD_CLOEXEC), POLLIN, 0},
        {timerfd_create(CLOCK_BOOTTIME, TFD_CLOEXEC), POLLIN, 0}
    };
    struct itimerspec limit = {.it_value.tv_sec = 40};
    if (fds[0].fd < 0 || timerfd_settime(fds[1].fd, 0, &limit, NULL)) return 2;
    sample("ready");
    if (poll(fds, 2, -1) < 1) return 3;
    sample(fds[0].revents & POLLIN ? "synthetic" : "deadline");
    return 0;
}
