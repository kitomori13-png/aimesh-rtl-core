`timescale 1ns / 1ps
`default_nettype none

module tb_aimesh_lpu_core;

// Clock and reset
reg clk;
reg rst_n;

// Safety
reg  fault_in;
reg  clear_in;
wire safe_halt;

// Lane signals
reg signed [7:0] lane0_w, lane0_a;
reg              lane0_valid;
reg signed [7:0] lane1_w, lane1_a;
reg              lane1_valid;
reg signed [7:0] lane2_w, lane2_a;
reg              lane2_valid;
reg signed [7:0] lane3_w, lane3_a;
reg              lane3_valid;

reg [3:0] accum_clear;

wire signed [31:0] result0, result1, result2, result3;
wire [3:0] zero_skip;

// DUT
aimesh_lpu_core dut (
    .clk        (clk),
    .rst_n      (rst_n),
    .fault_in   (fault_in),
    .clear_in   (clear_in),
    .safe_halt  (safe_halt),
    .lane0_w    (lane0_w),
    .lane0_a    (lane0_a),
    .lane0_valid(lane0_valid),
    .lane1_w    (lane1_w),
    .lane1_a    (lane1_a),
    .lane1_valid(lane1_valid),
    .lane2_w    (lane2_w),
    .lane2_a    (lane2_a),
    .lane2_valid(lane2_valid),
    .lane3_w    (lane3_w),
    .lane3_a    (lane3_a),
    .lane3_valid(lane3_valid),
    .accum_clear(accum_clear),
    .result0    (result0),
    .result1    (result1),
    .result2    (result2),
    .result3    (result3),
    .zero_skip  (zero_skip)
);

// Clock generation: 250 MHz
initial clk = 1'b0;
always #2 clk = ~clk;

integer fail_count;

task do_reset;
    begin
        rst_n       = 1'b0;
        fault_in    = 1'b0;
        clear_in    = 1'b0;
        lane0_w     = 8'sd0; lane0_a = 8'sd0; lane0_valid = 1'b0;
        lane1_w     = 8'sd0; lane1_a = 8'sd0; lane1_valid = 1'b0;
        lane2_w     = 8'sd0; lane2_a = 8'sd0; lane2_valid = 1'b0;
        lane3_w     = 8'sd0; lane3_a = 8'sd0; lane3_valid = 1'b0;
        accum_clear = 4'hF;
        @(posedge clk); #1;
        @(posedge clk); #1;
        rst_n       = 1'b1;
        accum_clear = 4'h0;
        @(posedge clk); #1;
    end
endtask

task check;
    input [255:0] test_name;
    input         cond;
    begin
        if (!cond) begin
            $display("FAIL: %s", test_name);
            fail_count = fail_count + 1;
        end else begin
            $display("PASS: %s", test_name);
        end
    end
endtask

initial begin
    fail_count = 0;

    // =========================================================================
    // TEST 1: Normal MAC operation
    // =========================================================================
    do_reset;

    // Lane0: 3 * 4 = 12, Lane1: -2 * 5 = -10
    lane0_w = 8'sd3;  lane0_a = 8'sd4;  lane0_valid = 1'b1;
    lane1_w = -8'sd2; lane1_a = 8'sd5;  lane1_valid = 1'b1;
    lane2_w = 8'sd0;  lane2_a = 8'sd7;  lane2_valid = 1'b1;  // zero-skip
    lane3_w = 8'sd6;  lane3_a = 8'sd3;  lane3_valid = 1'b1;
    @(posedge clk); #1;

    // After 1 cycle: result0=12, result1=-10, result2=0 (zero-skip), result3=18
    check("MAC lane0 = 12",   result0 === 32'sd12);
    check("MAC lane1 = -10",  result1 === -32'sd10);
    check("MAC lane2 = 0 (zero-skip weight)", result2 === 32'sd0);
    check("MAC lane3 = 18",   result3 === 32'sd18);
    check("zero_skip lane2",  zero_skip[2] === 1'b1);
    check("no zero_skip lane0", zero_skip[0] === 1'b0);

    // Accumulate again: lane0 += 3*4=12 -> 24
    @(posedge clk); #1;
    check("MAC lane0 accum = 24", result0 === 32'sd24);
    check("MAC lane1 accum = -20", result1 === -32'sd20);

    // =========================================================================
    // TEST 2: Zero-skip power gating — activation zero
    // =========================================================================
    do_reset;

    lane0_w = 8'sd5;  lane0_a = 8'sd0;  lane0_valid = 1'b1;  // activation=0
    lane1_w = 8'sd0;  lane1_a = 8'sd5;  lane1_valid = 1'b1;  // weight=0
    lane2_w = 8'sd3;  lane2_a = 8'sd3;  lane2_valid = 1'b1;  // normal
    lane3_w = 8'sd0;  lane3_a = 8'sd0;  lane3_valid = 1'b1;  // both zero
    @(posedge clk); #1;

    check("zero_skip lane0 (act=0)",   zero_skip[0] === 1'b1);
    check("zero_skip lane1 (w=0)",     zero_skip[1] === 1'b1);
    check("no zero_skip lane2",        zero_skip[2] === 1'b0);
    check("zero_skip lane3 (both=0)",  zero_skip[3] === 1'b1);
    check("result0 unchanged (=0)",    result0 === 32'sd0);
    check("result1 unchanged (=0)",    result1 === 32'sd0);
    check("result2 = 9",               result2 === 32'sd9);
    check("result3 unchanged (=0)",    result3 === 32'sd0);

    // =========================================================================
    // TEST 3: Accumulator clear
    // =========================================================================
    do_reset;

    lane0_w = 8'sd2; lane0_a = 8'sd3; lane0_valid = 1'b1;
    @(posedge clk); #1;
    check("Before clear result0=6", result0 === 32'sd6);

    accum_clear = 4'b0001;
    @(posedge clk); #1;
    check("After clear result0=0", result0 === 32'sd0);
    accum_clear = 4'h0;

    // =========================================================================
    // TEST 4: 1-clock SAFE_HALT assertion
    // =========================================================================
    do_reset;

    // Verify no halt initially
    check("safe_halt initially 0", safe_halt === 1'b0);

    // Assert fault
    fault_in = 1'b1;
    @(posedge clk); #1;
    fault_in = 1'b0;

    // safe_halt must be 1 after exactly 1 clock
    check("safe_halt=1 after 1 clk", safe_halt === 1'b1);

    // Verify it stays asserted
    @(posedge clk); #1;
    check("safe_halt stays asserted", safe_halt === 1'b1);

    // Clear the halt
    clear_in = 1'b1;
    @(posedge clk); #1;
    clear_in = 1'b0;
    check("safe_halt cleared", safe_halt === 1'b0);

    // =========================================================================
    // RESULTS
    // =========================================================================
    if (fail_count == 0)
        $display("ALL TESTS PASSED");
    else
        $display("FAILED: %0d test(s) failed", fail_count);

    $finish;
end

// Timeout watchdog
initial begin
    #10000;
    $display("TIMEOUT");
    $finish;
end

endmodule
`default_nettype wire
