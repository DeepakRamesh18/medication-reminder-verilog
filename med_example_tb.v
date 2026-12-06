`timescale 1ns/1ps

// EXAMPLE testbench: one dose, taken on time.
// Your task: copy this into med_edge_tb.v and change it to test case A
// (a second dose coming due while the slot is still busy).

module med_example_tb;

    // ---------------- signals ----------------
    // inputs to the design are regs (the testbench drives them)
    reg         clk, rst;
    reg [131:0] sched;
    reg [3:0]   pill_sensor, clear_btn;

    // outputs from the design are wires (the testbench only watches them)
    wire [3:0] dispense, buzzer, retract, taken, missed, jam, beep, loud, notify;
    wire [2:0] wait_count, jam_count;
    wire [3:0] taken_today, missed_today;

    // ---------------- the design under test ----------------
    // #(...) overrides parameters: short counts so the simulation is quick
    med_reminder #(.PUSH_COUNT(4), .WAIT_COUNT(20), .DAY_COUNT(60)) DUT (
        .clk(clk), .rst(rst), .sched(sched), .pill_sensor(pill_sensor), .clear_btn(clear_btn),
        .dispense(dispense), .buzzer(buzzer), .retract(retract), .taken(taken), .missed(missed), .jam(jam),
        .beep(beep), .loud(loud), .notify(notify),
        .wait_count(wait_count), .jam_count(jam_count),
        .taken_today(taken_today), .missed_today(missed_today)
    );

    // ---------------- clock ----------------
    initial begin
        clk = 0;
        forever #1 clk = ~clk;
    end

    // ---------------- the test ----------------
    initial begin

        // 1. starting values, with reset on
        rst = 1; pill_sensor = 0; clear_btn = 0;

        // 2. schedule: every time defaults to "never" (all 1s), then set one
        sched = {132{1'b1}};
        sched[0*11 +: 11] = 11'd5;      // slot 0, first time = counter value 5

        // 3. release reset
        #3; rst = 0;

        // 4. act like the pill and the person
        wait (dispense[0]);             // wait until the box pushes the pill out
        @(negedge clk);
        pill_sensor[0] = 1;             // the pill arrives in the tray

        wait (buzzer[0]);               // wait until the alarm starts
        repeat (2) @(negedge clk);
        pill_sensor[0] = 0;             // the person takes the pill

        repeat (5) @(negedge clk);      // give the box a few ticks to finish

        // 5. check the result: print what happened and what you expected
        $display("taken_today=%0d missed_today=%0d (expect 1 0)", taken_today, missed_today);

        $finish;
    end

endmodule
