"""Counterexamples only. These are controlled clocks, never measured OS delivery."""
from csv import writer
from sys import stdout

window = 60  # minutes, AOSP default. Stress quota = 1.
out = writer(stdout, lineterminator="\n")
out.writerow(["original_gap_min","changed_gap_min","delivery_delay_min",
              "adaptive","switch_time_available","exact_slot_still_in_window"])
for gap in (5,10,15,30,60,90,180):
    for changed, delay in sorted({(gap,0),(gap,1),(gap, max(0,gap-59)),(6,0)}):
        if changed>gap:
            continue
        exact = gap > window
        risk = exact and changed-delay < window
        out.writerow([gap,changed,delay,"exact" if exact else "inexact",
                      changed-delay >= 5,risk])
        if changed==6 and exact:
            assert risk

# An optional exact minimum can make the difference for otherwise identical
# histories. Count only dispatches charged in the constrained state.
def charged(history, at):
    return sum(at-window < t <= at for t in history)

for quota in (1, 3, 72):
    for used in (0, quota-1):
        before = [-i/10 for i in range(1,used+1)]
        assert charged(before,6)<quota
        assert (charged(before+[0],6)>=quota)==(used==quota-1)

# Three distinct pauses, same end. The plan initially ends at 180 minutes,
# then an overlapping schedule is removed six minutes after the third target.
# An earlier end can become known after all three have actually fired.
history = [0,10,20]
assert all(180-t > window for t in history)
assert charged(history,26)==3
assert charged(history,81)==0
