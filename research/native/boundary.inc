def snapshot(label):
            data=[str(stamp()),str(proc.poll()),sh("cat /proc/pressure/memory"),
                  sh("grep -E 'MemAvailable|SwapFree' /proc/meminfo"),
                  sh("ps -A -o USER,PID,PPID,STAT,NAME | grep -E 'rootlab|phase9|timeout'"),
                  sh('dumpsys activity exit-info',pkg),
                  sh("dumpsys activity processes | grep -E 'rootlab|Frozen processes'"),
                  sh("logcat -b all -d -v epoch | grep -Ei 'rootlab|phase9|lmkd|lowmemorykiller|FATAL EXCEPTION|am_low_memory|binder.*died' | tail -160")]
            (out/(label+'.txt')).write_text('\n'.join(data))
        snapshot('baseline')
        start=time.monotonic()
        for seconds in [300,590,660,720]:
            time.sleep(max(0,start+seconds-time.monotonic()))
            snapshot('t'+str(seconds))
