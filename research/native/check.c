// Linux host check of exactly the gate compiled by the Android lab.
#include <assert.h>
#include <poll.h>
#include <stdio.h>
#include "gate.c"
#define EDGE(a,b,c,d,e) Java_org_goairplane_rootlab_RootLab_edge(NULL,NULL,a,b,c,d,e)
#define FD(t) Java_org_goairplane_rootlab_RootLab_expiry(NULL,NULL,t)
int main(void) {
    int64_t n=elapsed(), end=n+60000;
    assert(EDGE(n+30000,end,0,1,1)==0);
    assert(EDGE(n,end,0,1,1)==1);
    assert(EDGE(n,end,1,1,1)==0);
    assert(EDGE(n,end,0,0,1)==2);
    assert(EDGE(n,end,0,0,0)==0);
    assert(EDGE(n,end,0,1,0)==1);
    assert(EDGE(n,n,0,1,1)==-1);
    assert(FD(n)==-1 && FD(n+120*60000)==-1);
    struct pollfd p={FD(n+120),POLLIN,0};
    assert(p.fd>=0 && poll(&p,1,1500)==1 && elapsed()>=n+120);
    close(p.fd);
    puts("gate and non-waking deadline assertions passed");
}
