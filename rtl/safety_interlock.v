`timescale 1ns / 1ps
`default_nettype none

module safety_interlock (
    input  wire clk,
    input  wire rst_n,
    input  wire fault_in,
    input  wire clear_in,
    output reg  safe_halt
);

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        safe_halt <= 1'b0;
    else if (fault_in)
        safe_halt <= 1'b1;
    else if (clear_in)
        safe_halt <= 1'b0;
end

endmodule
`default_nettype wire
