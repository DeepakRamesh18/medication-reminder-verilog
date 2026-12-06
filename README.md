# Medication Reminder Pill Box (Verilog)

A four-slot pill dispenser controller built in Verilog HDL, developed incrementally
from a single-dose FSM into a multi-medicine box with a day clock, schedules, daily
status counts, and a three-level alarm.

## The problem

Older patients often forget a dose, or take one twice because they can't remember
whether they already took it. This box pushes out **one pill at a time**, sounds an
alarm, checks that the pill was actually picked up, and escalates if it isn't.
Pushing out a single pill also removes the risk of taking two at once.

## Features

- **Dose FSM per slot:** `IDLE`, `DISPENSE`, `WAIT_TAKEN`, `TAKEN`, `RETRACT`,
  `MISSED`, `JAM`
- **One pill, one tray:** each of the 4 slots has its own tray and its own FSM, so
  slots run independently (two slots due on the same tick both dispense). A missed
  pill is retracted back into its own slot, which also guarantees the tray is empty
  before the next dose.
- **Day clock and schedule:** a counter that wraps once a day, compared against 3
  schedule times per slot (12 times in total, supplied as an input bus)
- **Double-dose protection:** an edge detect on the "dose due" signal, so a dose
  that stays due for a whole time unit triggers exactly once
- **Jam detection:** if the pill does not reach the sensor in time, the slot goes
  to `JAM` and stays there until its own clear button is pressed
- **Three-level alarm:** beep, then loud, then notify the caregiver, based on how
  long the pill has been waiting (levels are outputs; the buzzer circuit and the
  messaging are external)
- **Whole-box status:** how many trays are waiting, how many slots are jammed, and
  per-day totals of doses taken and missed (cleared when the day wraps)

## Design evolution

The project was built version by version, each adding one concept at a time:

| Version | Addition |
|---|---|
| 1 | Dose FSM for one medicine: dispense, wait, taken / missed, jam detection, edge detect |
| 2 | Day counter and schedule match (the source of the "dose due" signal) |
| 3 | Four slots: arrays of per-slot state and timers, loops, four independent FSMs |
| 4 | Derived status: waiting count, jam count, daily taken and missed totals |
| 5 | Alarm escalation: beep, loud and notify levels from the wait timer |

## Files

- `med_reminder.v` - the controller module
- `med_example_tb.v` - a minimal example testbench (one dose, taken on time)
- `med_status_tb.v` - two simulated days: slots firing independently, a slot that
  ignores a dose, a jammed slot, the status counts and the day-wrap clear
- `med_alarm_tb.v` - the alarm levels for a dose that is taken quickly and one that
  is ignored

## Simulation

Requires [Icarus Verilog](https://github.com/steveicarus/iverilog).

```bash
iverilog -o sim med_reminder.v med_status_tb.v
vvp sim
```

Swap in `med_alarm_tb.v` or `med_example_tb.v` to run the others.

## What was verified

- Doses fire at the scheduled times and repeat on day 2 after the counter wraps
- A dose that stays due for a long time does not dispense twice
- Two slots due on the same tick each dispense independently
- A pill that is ignored is retracted and counted as missed; one that never arrives
  causes a jam that persists until that slot's clear button
- `taken_today` and `missed_today` accumulate through the day and clear at the wrap
- An ignored dose gets 7 beep, 7 loud and 6 notify ticks; a dose taken quickly never
  gets past the beep

## Known limitations

- **A dose that comes due while its slot is still busy is silently dropped.** The
  FSM only looks for a new dose in `IDLE`, and the due signal lasts one tick, so
  nothing records it. Options: record it as missed, or queue it.
- **The pill sensor is not filtered.** A one-tick flicker could be read as "taken"
  or as a jam.
- The schedule input is compared directly and not stored, so it has to stay applied.
  Unused schedule times must be set to a value that never matches (for example
  `11'h7FF`).
- One clock tick stands for one time unit in this version. A real clock would need a
  tick input.
- A dose taken or missed on the exact tick the day wraps is counted in neither day.

## Why the code is written this way

Each block in the code has a comment banner with `WHAT` and `WHY`. The main reasons, so they
are easy to remember when you open the code again:

- **There is one shared day clock.** The box has one clock, so every slot compares against the
  same `counter`. It is the only block with no loop. It wraps at `DAY_COUNT - 1` because 0 to
  `DAY_COUNT - 1` is exactly `DAY_COUNT` values.
- **`sched` is one 132-bit input.** Ports cannot be arrays, so slot `i`'s time `k` is the slice
  `sched[(i*3 + k)*11 +: 11]`. An unused time should be set to `11'h7FF` so it never matches.
- **`dose_due` is combinational.** It is a live fact about right now, and the match goes away by
  itself when the counter moves on. The loop sits in `always @(*)` because each slot reads a
  different slice of `sched`.
- **`due_edge = dose_due & ~dose_due_prev`.** `dose_due` stays 1 for a whole time unit, and
  reacting to the level could dispense twice. "Now 1 and was 0" is the one tick it turned on.
  The bitwise operators work on the 4-bit buses, so no loop is needed.
- **Each slot has its own timer.** The four FSMs run independently. Inside a slot, one timer
  serves every timeout because only one of its states is active at a time. It restarts whenever
  that slot's state is about to change.
- **The loop sits inside the `always` block and wraps the whole `case`.** It is the same FSM as
  version 1, written once and run for each slot. State names are constants and are never indexed.
- **`TAKEN` and `MISSED` are one-tick pass-throughs.** That is what makes `taken` and `missed`
  one-tick pulses.
- **`RETRACT` follows a missed dose.** It pulls the pill back so the tray is empty before the
  next dose.
- **The alarm levels do not change the FSM.** The timer only restarts when the state changes, so
  inside `WAIT_TAKEN` it measures how long the slot has been waiting. The beep, loud and notify
  levels are comparisons on it. `buzzer` stays 1 for the whole wait.
- **`wait_count` adds `buzzer[i]`, not "is slot `i` in `WAIT_TAKEN`".** `WAIT_TAKEN` is a state
  constant (one fixed number), and constants never get an index. `buzzer[i]` is already 1
  exactly in that state.
- **`taken_today` and `missed_today` are clocked and add the sum of four bits.** They must
  remember between ticks, and up to four slots can pulse on the same tick. They clear at
  `DAY_COUNT - 1`. A dose on the exact wrap tick is counted in neither day, which is a known
  trade-off (see Known limitations).

## What this project demonstrates

- FSM design for a real-world control problem, including timeout and fault paths
- Replicating one FSM across several independent slots with arrays and loops
- Edge detection to turn a level signal into a single event
- Combining live status (sum of per-slot bits) with remembered totals
- Finding and documenting design gaps instead of hiding them

## Note

This was an individual project. I focused on the design and the core control logic.
AI tools were used for guidance, Verilog syntax fixes, the module boilerplate (ports,
declarations, comments), and writing the testbenches. The system design (the
one-pill-at-a-time dispenser, one FSM and tray per slot, the jam and retract logic,
the three-level alarm) and most of the control logic were worked out by me through
the version-by-version process.
