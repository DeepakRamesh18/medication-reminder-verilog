module med_reminder(
    input clk,
    input rst,

    // =========================================================
    // FOUR SLOTS (0 to 3), one tray and one FSM each.
    //
    // Per-slot signals are 4-bit buses: bit i belongs to slot i.
    // sched holds 12 times, 11 bits each: slot i's time k is the slice
    // sched[(i*3 + k)*11 +: 11], same flattening trick as service_key
    // in the energy meter (ports can't be arrays in plain Verilog).
    // An unused time should be set to a value >= DAY_COUNT (such as
    // 11'h7FF) so it never matches the day clock.
    // =========================================================

    input [131:0] sched,        // 4 slots x 3 times x 11 bits, set by the caregiver
    input [3:0]   pill_sensor,  // per slot: 1 while a pill is in that slot's tray
    input [3:0]   clear_btn,    // per slot: caregiver clears that slot's jam

    output reg [3:0] dispense,  // per slot: push a pill out
    output reg [3:0] buzzer,    // per slot: alarm for that tray
    output reg [3:0] retract,   // per slot: pull the untaken pill back in
    output reg [3:0] taken,     // per slot, one tick: the dose was taken
    output reg [3:0] missed,    // per slot, one tick: the dose was missed
    output reg [3:0] jam,       // per slot: the pill failed to arrive

    // ---------------- V5: alarm levels, per slot ----------------
    // While a slot is in WAIT_TAKEN exactly one of these is 1. The buzzer
    // circuit turns the level into volume; the chip only says which level.
    output reg [3:0] beep,      // level 1: gentle beep
    output reg [3:0] loud,      // level 2: loud alarm
    output reg [3:0] notify,    // level 3: tell the caregiver (an external device sends the message)

    // ---------------- V4: whole-box status ----------------
    output reg [2:0] wait_count,    // how many trays are waiting to be taken right now (0 to 4)
    output reg [2:0] jam_count,     // how many slots are jammed right now (0 to 4)
    output reg [3:0] taken_today,   // doses taken since the day began (up to 12)
    output reg [3:0] missed_today   // doses missed since the day began (up to 12)
);

    // =========================================================
    // STATES
    //
    // Shared constants: the same values every slot's own state register
    // can hold. They never get a per-slot index.
    // =========================================================

    parameter IDLE       = 3'd0,
              DISPENSE   = 3'd1,
              WAIT_TAKEN = 3'd2,
              TAKEN      = 3'd3,
              RETRACT    = 3'd4,
              MISSED     = 3'd5,
              JAM        = 3'd6;

    // =========================================================
    // PARAMETERS (placeholders, shared by all slots)
    // =========================================================

    parameter PUSH_COUNT = 5;      // ticks to wait for the pill to arrive
    parameter WAIT_COUNT = 20;     // ticks the person has to take the pill
    parameter DAY_COUNT  = 1440;   // time units in one day; one clock tick = one unit

    // V5: when each alarm level starts, counted from entering WAIT_TAKEN.
    // 0 to LOUD_START-1 is beep, LOUD_START to NOTIFY_START-1 is loud,
    // NOTIFY_START up to WAIT_COUNT-1 is notify (7 + 7 + 6 = 20 ticks).
    parameter LOUD_START   = 7;
    parameter NOTIFY_START = 14;


    // =========================================================
    // REGISTERS
    // =========================================================

    reg [2:0]  state      [0:3];   // one FSM state per slot
    reg [2:0]  next_state [0:3];
    reg [15:0] timer      [0:3];   // one timer per slot (four FSMs run independently)
    reg [3:0]  dose_due;           // per slot: the day clock matches one of its times
    reg [3:0]  dose_due_prev;      // per slot: last tick's dose_due
    reg [10:0] counter;            // the day clock - ONE, shared by every slot

    integer i;   // shared loop variable for every per-slot for-loop below


    // =========================================================
    // DAY CLOCK (clocked, shared)
    //
    // WHAT: counts time units 0 to DAY_COUNT - 1, then wraps to 0, so it
    //      always says "what time of day is it".
    // WHY ONE: there is one clock in the box, so every slot compares
    //      against the same counter. This is the only block with no loop.
    // WHY - 1: 0 to DAY_COUNT-1 is DAY_COUNT values; wrapping at DAY_COUNT
    //      would give one value too many.
    // =========================================================

    always @(posedge clk or posedge rst) begin
        if (rst)
            counter <= 0;
        else if (counter == DAY_COUNT - 1)
            counter <= 0;
        else
            counter <= counter + 1;
    end


    // =========================================================
    // DOSE DUE (combinational, per slot)
    //
    // WHAT: bit i is 1 when the day clock equals any of slot i's three
    //      times.
    // WHY COMBINATIONAL: a live fact about "right now"; when the counter
    //      moves on, the match goes away by itself.
    // WHY A LOOP IN always @(*): each slot reads a different slice of
    //      sched, so the three comparisons are written once with i.
    // =========================================================

    always @(*) begin
        for (i = 0; i < 4; i = i + 1) begin
            dose_due[i] = (counter == sched[(i*3 + 0)*11 +: 11]) ||
                          (counter == sched[(i*3 + 1)*11 +: 11]) ||
                          (counter == sched[(i*3 + 2)*11 +: 11]);
        end
    end


    // =========================================================
    // EDGE DETECT (per slot)
    //
    // WHAT: due_edge[i] is 1 for ONE tick, the tick dose_due[i] turns on.
    // WHY: dose_due stays 1 for the whole time unit it is due. Reacting
    //      to the level could dispense twice. dose_due_prev is last
    //      tick's copy; "now 1 and was 0" is the moment it turned on.
    // WHY | ~ AND NO LOOP: these are 4-bit buses; the bitwise operators
    //      give each slot its own answer.
    // =========================================================

    wire [3:0] due_edge;

    assign due_edge = dose_due & ~dose_due_prev;

    always @(posedge clk or posedge rst) begin
        if (rst)
            dose_due_prev <= 0;
        else
            dose_due_prev <= dose_due;
    end


    // =========================================================
    // STATE REGISTER (per slot)
    // =========================================================

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            for (i = 0; i < 4; i = i + 1)
                state[i] <= IDLE;
        end
        else begin
            for (i = 0; i < 4; i = i + 1)
                state[i] <= next_state[i];
        end
    end


    // =========================================================
    // TIMERS (clocked, one per slot)
    //
    // WHAT: timer[i] counts how many ticks slot i has been in its
    //      CURRENT state, and restarts whenever that slot's state is
    //      about to change.
    // WHY ONE PER SLOT: the four FSMs run independently, so each needs
    //      its own count. Inside a slot, one timer still serves every
    //      timeout (only one of its states is active at a time).
    // =========================================================

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            for (i = 0; i < 4; i = i + 1)
                timer[i] <= 0;
        end
        else begin
            for (i = 0; i < 4; i = i + 1) begin
                if (state[i] != next_state[i])
                    timer[i] <= 0;
                else
                    timer[i] <= timer[i] + 1;
            end
        end
    end


    // =========================================================
    // NEXT STATE LOGIC (per slot)
    //
    // The same FSM as V1, written once and run for each slot. The loop
    // sits INSIDE the always block and wraps the whole case.
    // =========================================================

    always @(*) begin

        for (i = 0; i < 4; i = i + 1) begin

            next_state[i] = state[i];

            case (state[i])

                // Waiting for a dose to become due. Reacts to the EDGE only.
                IDLE: begin
                    if (due_edge[i])
                        next_state[i] = DISPENSE;
                end

                // A pill was pushed out. Give it PUSH_COUNT ticks to
                // arrive; still 0 after that means it is stuck.
                DISPENSE: begin
                    if (timer[i] == PUSH_COUNT - 1) begin
                        if (pill_sensor[i] == 0)
                            next_state[i] = JAM;
                        else
                            next_state[i] = WAIT_TAKEN;
                    end
                end

                // Buzzer on. The sensor going back to 0 means the pill was
                // picked up. Still there after WAIT_COUNT ticks: missed.
                WAIT_TAKEN: begin
                    if (pill_sensor[i] == 0)
                        next_state[i] = TAKEN;
                    else if (timer[i] == WAIT_COUNT - 1)
                        next_state[i] = RETRACT;
                end

                TAKEN: begin
                    next_state[i] = IDLE;
                end

                RETRACT: begin
                    next_state[i] = MISSED;
                end

                MISSED: begin
                    next_state[i] = IDLE;
                end

                // Stays until THIS slot's clear button is pressed.
                JAM: begin
                    if (clear_btn[i])
                        next_state[i] = IDLE;
                end

                default: next_state[i] = IDLE;

            endcase

        end

    end


    // =========================================================
    // OUTPUT LOGIC (per slot)
    //
    // Decoded straight from each slot's state. TAKEN and MISSED last one
    // tick because those states are one-tick pass-throughs.
    // =========================================================

    always @(*) begin

        for (i = 0; i < 4; i = i + 1) begin

            dispense[i] = 0;
            buzzer[i]   = 0;
            retract[i]  = 0;
            taken[i]    = 0;
            missed[i]   = 0;
            jam[i]      = 0;
            beep[i]     = 0;
            loud[i]     = 0;
            notify[i]   = 0;

            case (state[i])
                DISPENSE:   dispense[i] = 1;

                // V5: the FSM is unchanged. The shared timer only restarts when
                // the state changes, so inside WAIT_TAKEN it counts how long
                // this slot has been waiting, and the alarm level is a
                // comparison on it. buzzer stays 1 for the whole wait, so
                // wait_count keeps counting waiting trays.
                WAIT_TAKEN: begin
                    buzzer[i] = 1;
                    if (timer[i] < LOUD_START)
                        beep[i] = 1;
                    else if (timer[i] < NOTIFY_START)
                        loud[i] = 1;
                    else
                        notify[i] = 1;
                end

                TAKEN:      taken[i]    = 1;
                RETRACT:    retract[i]  = 1;
                MISSED:     missed[i]   = 1;
                JAM:        jam[i]      = 1;
            endcase

        end

    end


    // =========================================================
    // V4: WAITING COUNT (combinational)
    //
    // WHAT: how many trays are waiting to be taken right now.
    // HOW: buzzer[i] is already 1 exactly while slot i is in WAIT_TAKEN, so
    //      adding the four bits counts them (the sum-of-bits pattern, like
    //      bays_occupied_count in EV). 3 bits hold 0 to 4.
    // WHY BUZZER[I] AND NOT WAIT_TAKEN[I]: WAIT_TAKEN is a state constant,
    //      one fixed number; constants never get an index.
    // =========================================================

    always @(*) begin
        wait_count = buzzer[0] + buzzer[1] + buzzer[2] + buzzer[3];
    end


    // =========================================================
    // V4: JAM COUNT (combinational)
    //
    // WHAT: how many slots are jammed right now. Anything above 0 means
    //      the caregiver needs to look at the box.
    // =========================================================

    always @(*) begin
        jam_count = jam[0] + jam[1] + jam[2] + jam[3];
    end


    // =========================================================
    // V4: TAKEN TODAY AND MISSED TODAY (clocked)
    //
    // WHAT: running totals of doses taken / missed since the day began.
    // WHY CLOCKED: they must remember between ticks. The register appears
    //      on both sides (total <= total + this tick's pulses), so it keeps
    //      what it had and adds the new ones. Up to four slots can pulse on
    //      the same tick, so we add the sum of the four bits, not just 1.
    // WHY CLEAR AT counter == DAY_COUNT - 1: that is the tick the day
    //      clock wraps, so the next tick is a new day.
    // KNOWN TRADE-OFF: the new-day branch sets the total to 0, so a dose
    //      taken or missed on the exact wrap tick is counted in neither
    //      day. (Setting it to that tick's pulses instead would avoid
    //      that. It's a deliberate simplification.)
    // WIDTH: at most 4 slots x 3 times = 12 doses a day, which fits in 4 bits.
    // =========================================================

    always @(posedge clk or posedge rst) begin
        if (rst)
            taken_today <= 0;
        else if (counter == DAY_COUNT - 1)
            taken_today <= 0;
        else
            taken_today <= taken_today + (taken[0] + taken[1] + taken[2] + taken[3]);
    end

    always @(posedge clk or posedge rst) begin
        if (rst)
            missed_today <= 0;
        else if (counter == DAY_COUNT - 1)
            missed_today <= 0;
        else
            missed_today <= missed_today + (missed[0] + missed[1] + missed[2] + missed[3]);
    end

endmodule
