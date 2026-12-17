// Runs only in the disposable unprivileged foreground process. No Binder or shell.
#include <jni.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>
#include <sys/timerfd.h>

static int64_t elapsed(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_BOOTTIME, &t)) return -1;
    return t.tv_sec * INT64_C(1000) + t.tv_nsec / 1000000;
}

// Absolute, suspend-inclusive and deliberately not wake-capable.
JNIEXPORT jint JNICALL Java_org_goairplane_rootlab_RootLab_expiry(
        JNIEnv *env, jclass cls, jlong end) {
    int64_t now = elapsed();
    if (now < 0 || end <= now || end > now + 96*60000) return -1;
    int fd = timerfd_create(CLOCK_BOOTTIME, TFD_NONBLOCK | TFD_CLOEXEC);
    if (fd < 0) return -1;
    struct itimerspec timer = {.it_value={end/1000,(end%1000)*1000000}};
    if (timerfd_settime(fd,TFD_TIMER_ABSTIME,&timer,NULL)) {
        close(fd);
        return -1;
    }
    return fd;
}

// A candidate only. State sampled by the framework, checked again by receiver.
JNIEXPORT jint JNICALL Java_org_goairplane_rootlab_RootLab_edge(
        JNIEnv *env, jclass cls, jlong min, jlong end, jboolean interactive,
        jboolean locked, jboolean allow_settle) {
    int64_t now = elapsed();
    if (now < 0 || now >= end) return -1;
    if (now < min || interactive) return 0;
    if (locked) return 1;
    return allow_settle ? 2 : 0;
}
