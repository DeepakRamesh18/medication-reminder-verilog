`timescale 1ns/1ps

module med_status_tb;

    reg clk, rst;
    reg [131:0] sched;
    reg [3:0] pill_sensor, clear_btn;
    wire [3:0] dispense, buzzer, retract, taken, missed, jam;
    wire [2:0] wait_count, jam_count;
    wire [3:0] taken_today, missed_today;

    med_reminder #(.PUSH_COUNT(4), .WAIT_COUNT(6), .DAY_COUNT(60)) DUT (
        .clk(clk), .rst(rst), .sched(sched), .pill_sensor(pill_sensor), .clear_btn(clear_btn),
        .dispense(dispense), .buzzer(buzzer), .retract(retract), .taken(taken), .missed(missed), .jam(jam),
        .wait_count(wait_count), .jam_count(jam_count), .taken_today(taken_today), .missed_today(missed_today)
    );

    initial begin clk = 0; forever #1 clk = ~clk; end

    reg [3:0] wait_cnt [0:3];
    integer k;
    wire [3:0] ignore;
    assign ignore[0] = 0;
    assign ignore[1] = (DUT.counter >= 30 && DUT.counter < 50);
    assign ignore[2] = 0;
    assign ignore[3] = 0;

    always @(negedge clk) begin
        for (k = 0; k < 4; k = k + 1) begin
            // slot 3's pill never arrives (it jams); the others behave
            if (dispense[k] && k != 3) pill_sensor[k] <= 1;
            if (buzzer[k]) begin
                wait_cnt[k] <= wait_cnt[k] + 1;
                if (wait_cnt[k] == 2 && !ignore[k]) pill_sensor[k] <= 0;
            end
            else wait_cnt[k] <= 0;
            if (retract[k]) pill_sensor[k] <= 0;
        end
    end

    integer max_wait;
    always @(posedge clk) if (wait_count > max_wait) max_wait = wait_count;

    initial begin
        for (k = 0; k < 4; k = k + 1) wait_cnt[k] = 0;
        max_wait = 0;
        rst = 1; pill_sensor = 0; clear_btn = 0;
        sched = {132{1'b1}};
        sched[(0*3+0)*11 +: 11] = 11'd5;
        sched[(0*3+1)*11 +: 11] = 11'd25;
        sched[(0*3+2)*11 +: 11] = 11'd45;
        sched[(1*3+0)*11 +: 11] = 11'd10;
        sched[(1*3+1)*11 +: 11] = 11'd30;
        sched[(2*3+0)*11 +: 11] = 11'd5;
        sched[(3*3+0)*11 +: 11] = 11'd15;   // slot 3: its pill never arrives -> JAM

        #3; rst = 0;

        wait (DUT.counter == 59);
        @(negedge clk);
        $display("end of day 1 (counter=%0d): taken_today=%0d missed_today=%0d jam_count=%0d max_wait=%0d",
            DUT.counter, taken_today, missed_today, jam_count, max_wait);
        $display("  expect taken 5 (slot0 x3, slot1 x1, slot2 x1), missed 1, jam_count 1, max_wait 2");

        repeat (3) @(negedge clk);
        $display("start of day 2 (counter=%0d): taken_today=%0d missed_today=%0d (expect 0 0, cleared at the wrap)",
            DUT.counter, taken_today, missed_today);

        wait (DUT.counter == 59);
        @(negedge clk);
        $display("end of day 2: taken_today=%0d missed_today=%0d jam_count=%0d (expect 5 1 1)",
            taken_today, missed_today, jam_count);

        clear_btn = 4'b1000; @(negedge clk); clear_btn = 0;
        repeat (3) @(negedge clk);
        $display("after clearing slot 3: jam_count=%0d (expect 0)", jam_count);

        $finish;
    end

endmodule
