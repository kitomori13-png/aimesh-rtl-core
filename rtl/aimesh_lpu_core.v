`timescale 1ns / 1ps
`default_nettype none

module aimesh_lpu_core (
    input  wire        clk,
    input  wire        rst_n,
    // Safety
    input  wire        fault_in,
    input  wire        clear_in,
    output wire        safe_halt,
    // Lane 0
    input  wire signed [7:0] lane0_w,
    input  wire signed [7:0] lane0_a,
    input  wire              lane0_valid,
    // Lane 1
    input  wire signed [7:0] lane1_w,
    input  wire signed [7:0] lane1_a,
    input  wire              lane1_valid,
    // Lane 2
    input  wire signed [7:0] lane2_w,
    input  wire signed [7:0] lane2_a,
    input  wire              lane2_valid,
    // Lane 3
    input  wire signed [7:0] lane3_w,
    input  wire signed [7:0] lane3_a,
    input  wire              lane3_valid,
    // Accumulator clear
    input  wire [3:0]        accum_clear,
    // Results
    output reg  signed [31:0] result0,
    output reg  signed [31:0] result1,
    output reg  signed [31:0] result2,
    output reg  signed [31:0] result3,
    // Zero-skip indicators
    output wire [3:0]         zero_skip
);

// Safety interlock instantiation
safety_interlock u_safety (
    .clk      (clk),
    .rst_n    (rst_n),
    .fault_in (fault_in),
    .clear_in (clear_in),
    .safe_halt(safe_halt)
);

// Zero-skip clock enables: skip MAC when either operand is zero
wire ce0 = lane0_valid && (lane0_w != 8'sd0) && (lane0_a != 8'sd0);
wire ce1 = lane1_valid && (lane1_w != 8'sd0) && (lane1_a != 8'sd0);
wire ce2 = lane2_valid && (lane2_w != 8'sd0) && (lane2_a != 8'sd0);
wire ce3 = lane3_valid && (lane3_w != 8'sd0) && (lane3_a != 8'sd0);

assign zero_skip[0] = lane0_valid && !ce0;
assign zero_skip[1] = lane1_valid && !ce1;
assign zero_skip[2] = lane2_valid && !ce2;
assign zero_skip[3] = lane3_valid && !ce3;

// MAC datapath - 4 lanes
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        result0 <= 32'sd0;
        result1 <= 32'sd0;
        result2 <= 32'sd0;
        result3 <= 32'sd0;
    end else begin
        // Lane 0
        if (accum_clear[0])
            result0 <= 32'sd0;
        else if (ce0)
            result0 <= result0 + (lane0_w * lane0_a);

        // Lane 1
        if (accum_clear[1])
            result1 <= 32'sd0;
        else if (ce1)
            result1 <= result1 + (lane1_w * lane1_a);

        // Lane 2
        if (accum_clear[2])
            result2 <= 32'sd0;
        else if (ce2)
            result2 <= result2 + (lane2_w * lane2_a);

        // Lane 3
        if (accum_clear[3])
            result3 <= 32'sd0;
        else if (ce3)
            result3 <= result3 + (lane3_w * lane3_a);
    end
end

endmodule
`default_nettype wire
