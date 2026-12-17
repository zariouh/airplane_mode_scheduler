// Disposable AVD only. One bounded allocation, never seek OOM.
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(void) {
    const size_t size = 160u << 20;
    alarm(24);
    volatile unsigned char *p = malloc(size);
    if (!p) return 1;
    for (size_t i=0; i<size; i+=4096) p[i]=1;
    printf("resident-request=160MiB pid=%d\n",getpid());
    fflush(stdout);
    sleep(12);
    free((void *)p);
    return 0;
}
