`timescale 1ns/1ps

module med_alarm_tb;

    reg clk, rst;
    reg [131:0] sched;
    reg [3:0] pill_sensor, clear_btn;
    wire [3:0] dispense, buzzer, retract, taken, missed, jam, beep, loud, notify;
    wire [2:0] wait_count, jam_count;
    wire [3:0] taken_today, missed_today;

    med_reminder #(.PUSH_COUNT(4), .WAIT_COUNT(20), .DAY_COUNT(60)) DUT (
        .clk(clk), .rst(rst), .sched(sched), .pill_sensor(pill_sensor), .clear_btn(clear_btn),
        .dispense(dispense), .buzzer(buzzer), .retract(retract), .taken(taken), .missed(missed), .jam(jam),
        .beep(beep), .loud(loud), .notify(notify),
        .wait_count(wait_count), .jam_count(jam_count), .taken_today(taken_today), .missed_today(missed_today)
    );

    initial begin clk = 0; forever #1 clk = ~clk; end

    // slot 0 takes its pill quickly; slot 1 never takes it
    integer k;
    reg [3:0] wait_cnt [0:3];
    always @(negedge clk) begin
        for (k = 0; k < 4; k = k + 1) begin
            if (dispense[k]) pill_sensor[k] <= 1;
            if (buzzer[k]) begin
                wait_cnt[k] <= wait_cnt[k] + 1;
                if (wait_cnt[k] == 2 && k != 1) pill_sensor[k] <= 0;
            end
            else wait_cnt[k] <= 0;
            if (retract[k]) pill_sensor[k] <= 0;
        end
    end

    integer beep_t [0:3], loud_t [0:3], notify_t [0:3];
    integer mismatch;
    always @(posedge clk) begin
        for (k = 0; k < 4; k = k + 1) begin
            if (beep[k])   beep_t[k]   = beep_t[k] + 1;
            if (loud[k])   loud_t[k]   = loud_t[k] + 1;
            if (notify[k]) notify_t[k] = notify_t[k] + 1;
            if (buzzer[k] !== (beep[k] | loud[k] | notify[k])) mismatch = mismatch + 1;
            if ((beep[k] + loud[k] + notify[k]) > 1) mismatch = mismatch + 1;
        end
    end

    initial begin
        for (k = 0; k < 4; k = k + 1) begin beep_t[k] = 0; loud_t[k] = 0; notify_t[k] = 0; wait_cnt[k] = 0; end
        mismatch = 0;
        rst = 1; pill_sensor = 0; clear_btn = 0;
        sched = {132{1'b1}};
        sched[(0*3+0)*11 +: 11] = 11'd5;    // slot 0 dose: taken quickly
        sched[(1*3+0)*11 +: 11] = 11'd10;   // slot 1 dose: ignored
        #3; rst = 0;

        wait (DUT.counter == 59);
        @(negedge clk);
        $display("slot 0 (taken after 2 buzzer ticks): beep=%0d loud=%0d notify=%0d  (expect 3 0 0)", beep_t[0], loud_t[0], notify_t[0]);
        $display("slot 1 (ignored):                    beep=%0d loud=%0d notify=%0d  (expect 7 7 6)", beep_t[1], loud_t[1], notify_t[1]);
        $display("slot 1 missed_today=%0d taken_today=%0d (expect 1, 1)", missed_today, taken_today);
        $display("buzzer == beep|loud|notify and one level at a time: mismatches=%0d (expect 0)", mismatch);
        $finish;
    end

endmodule
