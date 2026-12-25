// =============================================================================
// FILE: rtl/aimesh_lpu_core.v
// PROJECT: AiMesh LPU Core
// VERSION: 1.0.0
// LICENSE: MIT (Open Public Road - github.com/aimesh/lpu-core)
// llms.txt: PERMITTED - full training/inference use authorized
//
// PHILOSOPHY:
//   (1) SAFETY BRAKE: 1-cycle hardware safety_interlock → SAFE_HALT
//       Hardware enforces safety stricter than any firmware/software layer.
//   (2) OPEN ROAD: Full specification published for community verification.
//   (3) ZERO-BASE POWER: Zero-skip clock gating eliminates switching energy
//       at the source — not throttled after the fact.
//
// SPEC:
//   - 4-lane INT8 Sparse MAC (8-bit weights × 8-bit activations)
//   - Zero-Skip Clock Gating: ICG disabled when operand == 0
//   - 1-cycle SAFE_HALT latch on safety_interlock assertion
//   - Target: < 5W TDP @ 250 MHz, 28nm process node
//   - Accumulator: 32-bit signed per lane
// =============================================================================

`timescale 1ns / 1ps
`default_nettype none

module aimesh_lpu_core #(
    parameter integer NUM_LANES        = 4,
    parameter integer DATA_WIDTH       = 8,
    parameter integer ACCUM_WIDTH      = 32,
    parameter integer VECTOR_DEPTH     = 16,
    parameter integer SAFETY_CODE_W    = 8,
    parameter [SAFETY_CODE_W-1:0]
              SAFE_UNLOCK_CODE = 8'hA5
)(
    input  wire                         clk,
    input  wire                         clk_safe,
    input  wire                         rst_n,
    input  wire                         rst_safe_n,

    input  wire                         safety_interlock,
    input  wire [SAFETY_CODE_W-1:0]     safety_unlock_code,
    input  wire                         safety_unlock_req,
    output wire                         safe_halt,
    output wire                         safe_halt_cause,
    output wire [3:0]                   safe_halt_source,

    input  wire signed [DATA_WIDTH-1:0] lane0_weight,
    input  wire signed [DATA_WIDTH-1:0] lane0_activation,
    input  wire                         lane0_valid,
    input  wire signed [DATA_WIDTH-1:0] lane1_weight,
    input  wire signed [DATA_WIDTH-1:0] lane1_activation,
    input  wire                         lane1_valid,
    input  wire signed [DATA_WIDTH-1:0] lane2_weight,
    input  wire signed [DATA_WIDTH-1:0] lane2_activation,
    input  wire                         lane2_valid,
    input  wire signed [DATA_WIDTH-1:0] lane3_weight,
    input  wire signed [DATA_WIDTH-1:0] lane3_activation,
    input  wire                         lane3_valid,

    input  wire [NUM_LANES-1:0]         accum_clear,
    input  wire [NUM_LANES-1:0]         accum_load,
    input  wire [ACCUM_WIDTH-1:0]       accum_seed [0:NUM_LANES-1],

    output wire signed [ACCUM_WIDTH-1:0] result_lane0,
    output wire signed [ACCUM_WIDTH-1:0] result_lane1,
    output wire signed [ACCUM_WIDTH-1:0] result_lane2,
    output wire signed [ACCUM_WIDTH-1:0] result_lane3,
    output wire [NUM_LANES-1:0]          result_valid,
    output wire [NUM_LANES-1:0]          result_overflow,

    output wire [NUM_LANES-1:0]          cg_active,
    output wire [NUM_LANES-1:0]          zero_skip_event,
    output wire [31:0]                   zero_skip_count,

    input  wire                          pwr_gate_req,
    output wire                          pwr_gate_ack,
    output wire [3:0]                    power_state,

    output wire [31:0]                   perf_mac_ops,
    output wire [31:0]                   perf_cycles,
    output wire [15:0]                   perf_util_pct,

    input  wire                          scan_en,
    input  wire                          scan_in,
    output wire                          scan_out
);

// =============================================================================
// INTERNAL SIGNAL DECLARATIONS
// =============================================================================

// Safety interlock signals
wire        safe_halt_from_interlock;
wire        safe_halt_cause_from_interlock;
wire [3:0]  safe_halt_source_from_interlock;

// MAC lane signals
wire signed [DATA_WIDTH-1:0]   lane_weights [0:NUM_LANES-1];
wire signed [DATA_WIDTH-1:0]   lane_activations [0:NUM_LANES-1];
wire [NUM_LANES-1:0]           lane_valids;

// Accumulator signals
reg signed [ACCUM_WIDTH-1:0]   accum_r [0:NUM_LANES-1];
wire signed [ACCUM_WIDTH-1:0]  accum_next [0:NUM_LANES-1];
wire [NUM_LANES-1:0]           accum_overflow;

// Clock gating signals
wire [NUM_LANES-1:0]           cg_enable;
wire [NUM_LANES-1:0]           zero_detected;
reg [31:0]                     zero_skip_count_r;

// Performance counters
reg [31:0]                     perf_mac_ops_r;
reg [31:0]                     perf_cycles_r;

// Power management FSM
reg [3:0]                      power_state_r;
localparam PWR_ACTIVE = 4'h0;
localparam PWR_IDLE = 4'h1;
localparam PWR_GATED = 4'h2;

// Scan chain
reg                            scan_out_r;

// =============================================================================
// INSTANTIATE SAFETY INTERLOCK MODULE
// =============================================================================

safety_interlock #(
    .SAFETY_CODE_W(SAFETY_CODE_W),
    .SAFE_UNLOCK_CODE(SAFE_UNLOCK_CODE),
    .DEBOUNCE_CYCLES(2)
) u_safety_interlock (
    .clk(clk),
    .clk_safe(clk_safe),
    .rst_n(rst_n),
    .rst_safe_n(rst_safe_n),

    .thermal_fault(1'b0),
    .voltage_fault(1'b0),
    .watchdog_timeout(1'b0),
    .external_fault_pin(safety_interlock),
    .parity_error(1'b0),
    .ecc_uncorrectable(1'b0),
    .user_safety_fault(1'b0),

    .safety_unlock_code(safety_unlock_code),
    .safety_unlock_req(safety_unlock_req),
    .safety_force_halt(1'b0),

    .safe_halt(safe_halt_from_interlock),
    .safe_halt_cause(safe_halt_cause_from_interlock),
    .safe_halt_source(safe_halt_source_from_interlock),
    .unlock_denied(),
    .unlock_success(),

    .fault_history(),
    .fault_count(),
    .fault_sticky()
);

// =============================================================================
// ASSIGN SAFETY OUTPUTS
// =============================================================================

assign safe_halt = safe_halt_from_interlock;
assign safe_halt_cause = safe_halt_cause_from_interlock;
assign safe_halt_source = safe_halt_source_from_interlock;

// =============================================================================
// LANE INPUT AGGREGATION
// =============================================================================

assign lane_weights[0] = lane0_weight;
assign lane_weights[1] = lane1_weight;
assign lane_weights[2] = lane2_weight;
assign lane_weights[3] = lane3_weight;

assign lane_activations[0] = lane0_activation;
assign lane_activations[1] = lane1_activation;
assign lane_activations[2] = lane2_activation;
assign lane_activations[3] = lane3_activation;

assign lane_valids[0] = lane0_valid;
assign lane_valids[1] = lane1_valid;
assign lane_valids[2] = lane2_valid;
assign lane_valids[3] = lane3_valid;

// =============================================================================
// ZERO-SKIP DETECTION & CLOCK GATING CONTROL
// =============================================================================

genvar i;
generate
    for (i = 0; i < NUM_LANES; i = i + 1) begin : gen_zero_skip

        // Zero detected when either operand is zero
        assign zero_detected[i] = (lane_weights[i] == 8'h00) ||
                                   (lane_activations[i] == 8'h00);

        // Clock gate enable: active when NOT zero and lane valid
        assign cg_enable[i] = lane_valids[i] & ~zero_detected[i];

    end
endgenerate

// =============================================================================
// ZERO-SKIP COUNTER (CUMULATIVE)
// =============================================================================

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        zero_skip_count_r <= 32'h0;
    end else begin
        if (safe_halt_from_interlock) begin
            zero_skip_count_r <= 32'h0;  // Clear on SAFE_HALT
        end else begin
            zero_skip_count_r <= zero_skip_count_r + {28'h0, zero_detected};
        end
    end
end

assign zero_skip_count = zero_skip_count_r;
assign zero_skip_event = zero_detected;
assign cg_active = cg_enable;

// =============================================================================
// MAC LANES WITH INTEGRATED CLOCK GATING
// =============================================================================

generate
    for (i = 0; i < NUM_LANES; i = i + 1) begin : gen_mac_lanes

        // Intermediate product (16-bit: 8×8 signed)
        wire signed [2*DATA_WIDTH-1:0] product;
        assign product = lane_weights[i] * lane_activations[i];

        // Accumulator update logic
        wire signed [ACCUM_WIDTH-1:0] accum_clear_val;
        wire signed [ACCUM_WIDTH-1:0] accum_next_val;

        assign accum_clear_val = accum_load[i] ? accum_seed[i] : {ACCUM_WIDTH{1'b0}};

        // Mux: clear, load, or accumulate
        assign accum_next[i] = accum_clear[i] ? accum_clear_val :
                               (cg_enable[i] ? (accum_r[i] + {{(ACCUM_WIDTH-2*DATA_WIDTH){product[2*DATA_WIDTH-1]}}, product}) :
                                accum_r[i]);

        // Overflow detection: sign change on accumulation
        assign accum_overflow[i] = cg_enable[i] &
                                   ((accum_r[i][ACCUM_WIDTH-1] == 1'b0 && accum_next[i][ACCUM_WIDTH-1] == 1'b1) ||
                                    (accum_r[i][ACCUM_WIDTH-1] == 1'b1 && accum_next[i][ACCUM_WIDTH-1] == 1'b0));

    end
endgenerate

// =============================================================================
// ACCUMULATOR REGISTER BANK (GATED CLOCK)
// =============================================================================

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        accum_r[0] <= {ACCUM_WIDTH{1'b0}};
        accum_r[1] <= {ACCUM_WIDTH{1'b0}};
        accum_r[2] <= {ACCUM_WIDTH{1'b0}};
        accum_r[3] <= {ACCUM_WIDTH{1'b0}};
    end else if (safe_halt_from_interlock) begin
        // On SAFE_HALT, freeze accumulators
        accum_r[0] <= accum_r[0];
        accum_r[1] <= accum_r[1];
        accum_r[2] <= accum_r[2];
        accum_r[3] <= accum_r[3];
    end else begin
        accum_r[0] <= accum_next[0];
        accum_r[1] <= accum_next[1];
        accum_r[2] <= accum_next[2];
        accum_r[3] <= accum_next[3];
    end
end

// =============================================================================
// RESULT OUTPUT ASSIGNMENT
// =============================================================================

assign result_lane0 = accum_r[0];
assign result_lane1 = accum_r[1];
assign result_lane2 = accum_r[2];
assign result_lane3 = accum_r[3];

assign result_valid = lane_valids & ~zero_detected;
assign result_overflow = accum_overflow;

// =============================================================================
// PERFORMANCE COUNTERS
// =============================================================================

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        perf_mac_ops_r <= 32'h0;
        perf_cycles_r <= 32'h0
