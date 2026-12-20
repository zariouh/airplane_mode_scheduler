package com.airplane.scheduler

import java.time.Instant

// Exercise the real engine with an unavailable port. No Android or hardware.
fun main() {
    val end=Instant.parse("2026-12-20T07:00:00Z")
    val live=SchedulePlan(setOf("sleep"),emptyList(),null,end)
    val done=SchedulePlan(emptySet(),emptyList(),null,null)
    for (back in listOf(0L, 15L, 200L, 1300L)) {
        val port=SchedulerEngineTest.FakePort()
        var state=SchedulerEngine(port).reconcile(SessionState(),live,end.minusSeconds(60),true)
        check(state.owned && port.restorationAt==end && port.actions.take(2)==listOf("restore","toggle:true"))
        for(offset in listOf(0L,15L,60L,200L,360L,1260L,1300L)) {
            val available=offset>=back
            port.off=if(available) Operation(Outcome.SUCCESS,observed=false)
                     else Operation(Outcome.UNSUPPORTED,"broker unavailable",true)
            state=SchedulerEngine(port).reconcile(state,done,end.plusSeconds(offset),available)
            if(!available)check(state.owned)
            if(!state.owned)break
        }
        val writes=port.actions.count { it=="toggle:false" }
        println("backAtS=$back offPortCalls=$writes owed=${state.owned} retry=${state.retryAt} mode=${port.actual}")
        check(writes==when(back){0L->1;15L->2;200L->3;else->4})
        check(state.owned==(back==1300L))
        if(state.owned) {
            // Existing explicit successful root-authorization completion resets this budget.
            state=SchedulerEngine(port).reconcile(state.copy(retryCount=0,retryAt=null),done,end.plusSeconds(1310),true)
            check(state.owned && port.actual==false)
            state=SchedulerEngine(port).reconcile(state,done,end.plusSeconds(1314),true)
            check(!state.owned && port.actual==false)
            println("modeled explicit reauthorization after exhaustion recovered OFF")
        }
    }
}
