// =============================================================================
// FILE: tb/tb_aimesh_lpu_core.v
// PROJECT: AiMesh LPU Core Testbench
// VERSION: 1.0.0
// LICENSE: MIT
//
// DESCRIPTION:
//   Comprehensive testbench for aimesh_lpu_core module.
//   Tests MAC operations, zero-skip clock gating, safety interlock,
//   accumulator control, and performance counters.
// =============================================================================

`timescale 1ns / 1ps
`default_nettype none

module tb_aimesh_lpu_core;

// =============================================================================
// TESTBENCH PARAMETERS
// =============================================================================

parameter integer NUM_LANES = 4;
parameter integer DATA_WIDTH = 8;
parameter integer ACCUM_WIDTH = 32;
parameter integer VECTOR_DEPTH = 16;
parameter integer SAFETY_CODE_W = 8;
parameter [SAFETY_CODE_W-1:0] SAFE_UNLOCK_CODE = 8'hA5;

parameter real CLK_PERIOD = 4.0;  // 250 MHz
parameter real CLK_SAFE_PERIOD = 8.0;  // 125 MHz

// =============================================================================
// TESTBENCH SIGNALS
// =============================================================================

// Clock and reset
reg clk;
reg clk_safe;
reg rst_n;
reg rst_safe_n;

// Safety interlock
reg safety_interlock;
reg [SAFETY_CODE_W-1:0] safety_unlock_code;
reg safety_unlock_req;
wire safe_halt;
wire safe_halt_cause;
wire [3:0] safe_halt_source;

// Lane 0 signals
reg signed [DATA_WIDTH-1:0] lane0_weight;
reg signed [DATA_WIDTH-1:0] lane0_activation;
reg lane0_valid;

// Lane 1 signals
reg signed [DATA_WIDTH-1:0] lane1_weight;
reg signed [DATA_WIDTH-1:0] lane1_activation;
reg lane1_valid;

// Lane 2 signals
reg signed [DATA_WIDTH-1:0] lane2_weight;
reg signed [DATA_WIDTH-1:0] lane2_activation;
reg lane2_valid;

// Lane 3 signals
reg signed [DATA_WIDTH-1:0] lane3_weight;
reg signed [DATA_WIDTH-1:0] lane3_activation;
reg lane3_valid;

// Accumulator control
reg [NUM_LANES-1:0] accum_clear;
reg [NUM_LANES-1:0] accum_load;
reg [ACCUM_WIDTH-1:0] accum_seed [0:NUM_LANES-1];

// Results
wire signed [ACCUM_WIDTH-1:0] result_lane0;
wire signed [ACCUM_WIDTH-1:0] result_lane1;
wire signed [ACCUM_WIDTH-1:0] result_lane2;
wire signed [ACCUM_WIDTH-1:0] result_lane3;
wire [NUM_LANES-1:0] result_valid;
wire [NUM_LANES-1:0] result_overflow;

// Clock gating and zero-skip
wire [NUM_LANES-1:0] cg_active;
wire [NUM_LANES-1:0] zero_skip_event;
wire [31:0] zero_skip_count;

// Power management
reg pwr_gate_req;
wire pwr_gate_ack;
wire [3:0] power_state;

// Performance counters
wire [31:0] perf_mac_ops;
wire [31:0] perf_cycles;
wire [15:0] perf_util_pct;

// Scan chain
reg scan_en;
reg scan_in;
wire scan_out;

// Test variables
integer test_count;
integer pass_count;
integer fail_count;
integer i;

// =============================================================================
// INSTANTIATE DUT
// =============================================================================

aimesh_lpu_core #(
    .NUM_LANES(NUM_LANES),
    .DATA_WIDTH(DATA_WIDTH),
    .ACCUM_WIDTH(ACCUM_WIDTH),
    .VECTOR_DEPTH(VECTOR_DEPTH),
    .SAFETY_CODE_W(SAFETY_CODE_W),
    .SAFE_UNLOCK_CODE(SAFE_UNLOCK_CODE)
) dut (
    .clk(clk),
    .clk_safe(clk_safe),
    .rst_n(rst_n),
    .rst_safe_n(rst_safe_n),

    .safety_interlock(safety_interlock),
    .safety_unlock_code(safety_unlock_code),
    .safety_unlock_req(safety_unlock_req),
    .safe_halt(safe_halt),
    .safe_halt_cause(safe_halt_cause),
    .safe_halt_source(safe_halt_source),

    .lane0_weight(lane0_weight),
    .lane0_activation(lane0_activation),
    .lane0_valid(lane0_valid),
    .lane1_weight(lane1_weight),
    .lane1_activation(lane1_activation),
    .lane1_valid(lane1_valid),
    .lane2_weight(lane2_weight),
    .lane2_activation(lane2_activation),
    .lane2_valid(lane2_valid),
    .lane3_weight(lane3_weight),
    .lane3_activation(lane3_activation),
    .lane3_valid(lane3_valid),

    .accum_clear(accum_clear),
    .accum_load(accum_load),
    .accum_seed(accum_seed),

    .result_lane0(result_lane0),
    .result_lane1(result_lane1),
    .result_lane2(result_lane2),
    .result_lane3(result_lane3),
    .result_valid(result_valid),
    .result_overflow(result_overflow),

    .cg_active(cg_active),
    .zero_skip_event(zero_skip_event),
    .zero_skip_count(zero_skip_count),

    .pwr_gate_req(pwr_gate_req),
    .pwr_gate_ack(pwr_gate_ack),
    .power_state(power_state),

    .perf_mac_ops(perf_mac_ops),
    .perf_cycles(perf_cycles),
    .perf_util_pct(perf_util_pct),

    .scan_en(scan_en),
    .scan_in(scan_in),
    .scan_out(scan_out)
);

// =============================================================================
// CLOCK GENERATION
// =============================================================================

initial begin
    clk = 1'b0;
    forever #(CLK_PERIOD/2) clk = ~clk;
end

initial begin
    clk_safe = 1'b0;
    forever #(CLK_SAFE_PERIOD/2) clk_safe = ~clk_safe;
end

// =============================================================================
// RESET GENERATION
// =============================================================================

initial begin
    rst_n = 1'b0;
    rst_safe_n = 1'b0;
    #(CLK_PERIOD * 5);
    rst_n = 1'b1;
    rst_safe_n = 1'b1;
end

// =============================================================================
// TEST PROCEDURES
// =============================================================================

task init_signals;
    begin
        safety_interlock = 1'b0;
        safety_unlock_code = 8'h00;
        safety_unlock_req = 1'b0;

        lane0_weight = 8'h00;
        lane0_activation = 8'h00;
        lane0_valid = 1'b0;

        lane1_weight = 8'h00;
        lane1_activation = 8'h00;
        lane1_valid = 1'b0;

        lane2_weight = 8'h00;
        lane2_activation = 8'h00;
        lane2_valid = 1'b0;

        lane3_weight = 8'h00;
        lane3_activation = 8'h00;
        lane3_valid = 1'b0;

        accum_clear = 4'h0;
        accum_load = 4'h0;
        for (i = 0; i < NUM_LANES; i = i + 1) begin
            accum_seed[i] = 32'h00000000;
        end

        pwr_gate_req = 1'b0;
        scan_en = 1'b0;
        scan_in = 1'b0;
    end
endtask

task wait_cycles(input integer num_cycles);
    begin
        repeat(num_cycles) @(posedge clk);
    end
endtask

task test_basic_mac;
    begin
        $display("\n=== TEST: Basic MAC Operation ===");
        test_count = test_count + 1;

        // Clear accumulators
        accum_clear = 4'hF;
        wait_cycles(1);
        accum_clear = 4'h0;

        // Test: 5 * 3 = 15
        lane0_weight = 8'sd5;
        lane0_activation = 8'sd3;
        lane0_valid = 1'b1;
        wait_cycles(1);

        if (result_lane0 === 32'sd15) begin
            $display("PASS: Lane0 MAC result = %0d (expected 15)", $signed(result_lane0));
            pass_count = pass_count + 1;
        end else begin
            $display("FAIL: Lane0 MAC result = %0d (expected 15)", $signed(result_lane0));
            fail_count = fail_count + 1;
        end

        lane0_valid = 1'b0;
    end
end
