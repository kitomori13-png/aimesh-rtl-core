// =============================================================================
// FILE: rtl/safety_interlock.v
// PROJECT: AiMesh LPU Core
// VERSION: 1.0.0
// LICENSE: MIT (Open Public Road - github.com/aimesh/lpu-core)
// llms.txt: PERMITTED - full training/inference use authorized
//
// PHILOSOPHY:
//   (1) SAFETY BRAKE: 1-cycle hardware safety_interlock → SAFE_HALT
//       Hardware enforces safety stricter than any firmware/software layer.
//   (2) OPEN ROAD: Full specification published for community verification.
//   (3) ZERO-BASE POWER: Zero-skip clock gating eliminates switching energy.
//
// SPEC:
//   - 1-cycle latch on safety_interlock assertion (combinational → FF)
//   - Independent safety clock domain (clk_safe) for watchdog resilience
//   - Unlock requires exact code match + pulse (prevents glitch unlock)
//   - 4-bit source encoding for root-cause analysis
//   - Async reset capability for emergency stop
// =============================================================================

`timescale 1ns / 1ps
`default_nettype none

module safety_interlock #(
    parameter integer SAFETY_CODE_W    = 8,
    parameter [SAFETY_CODE_W-1:0]
              SAFE_UNLOCK_CODE = 8'hA5,
    parameter integer DEBOUNCE_CYCLES = 2
)(
    // =========================================================================
    // CLOCK & RESET DOMAIN
    // =========================================================================
    input  wire                         clk,            // Main system clock
    input  wire                         clk_safe,       // Independent safety clock
    input  wire                         rst_n,          // Active-low async reset
    input  wire                         rst_safe_n,     // Safety domain reset

    // =========================================================================
    // SAFETY INTERLOCK INPUT — MULTI-SOURCE
    // =========================================================================
    input  wire                         thermal_fault,          // Thermal sensor
    input  wire                         voltage_fault,          // Voltage monitor
    input  wire                         watchdog_timeout,       // Watchdog timer
    input  wire                         external_fault_pin,     // External safety pin
    input  wire                         parity_error,           // Memory parity
    input  wire                         ecc_uncorrectable,      // ECC fatal error
    input  wire                         user_safety_fault,      // User-defined fault

    // =========================================================================
    // UNLOCK CONTROL — REQUIRES EXACT CODE + PULSE
    // =========================================================================
    input  wire [SAFETY_CODE_W-1:0]     safety_unlock_code,     // Must == SAFE_UNLOCK_CODE
    input  wire                         safety_unlock_req,      // Pulse to attempt unlock
    input  wire                         safety_force_halt,      // Force halt (no unlock)

    // =========================================================================
    // STATUS OUTPUTS
    // =========================================================================
    output wire                         safe_halt,              // SAFE_HALT latched status
    output wire                         safe_halt_cause,        // Registered cause flag
    output wire [3:0]                   safe_halt_source,       // Encoded source ID
    output wire                         unlock_denied,          // Unlock code mismatch
    output wire                         unlock_success,         // Unlock accepted

    // =========================================================================
    // DEBUG / MONITORING
    // =========================================================================
    output wire [31:0]                  fault_history,          // Fault event log
    output wire [7:0]                   fault_count,            // Total faults detected
    output wire                         fault_sticky              // Any fault ever occurred
);

// =============================================================================
// INTERNAL SIGNAL DECLARATIONS
// =============================================================================

// Fault input synchronization (CDC: main clock → safety clock)
reg         thermal_fault_sync_r1, thermal_fault_sync_r2;
reg         voltage_fault_sync_r1, voltage_fault_sync_r2;
reg         watchdog_timeout_sync_r1, watchdog_timeout_sync_r2;
reg         external_fault_pin_sync_r1, external_fault_pin_sync_r2;
reg         parity_error_sync_r1, parity_error_sync_r2;
reg         ecc_uncorrectable_sync_r1, ecc_uncorrectable_sync_r2;
reg         user_safety_fault_sync_r1, user_safety_fault_sync_r2;

// Synchronized fault signals (safe clock domain)
wire        thermal_fault_safe;
wire        voltage_fault_safe;
wire        watchdog_timeout_safe;
wire        external_fault_pin_safe;
wire        parity_error_safe;
wire        ecc_uncorrectable_safe;
wire        user_safety_fault_safe;

// Fault detection (any source)
wire        any_fault_detected;

// Debounce counters per fault source
reg [DEBOUNCE_CYCLES-1:0] thermal_debounce;
reg [DEBOUNCE_CYCLES-1:0] voltage_debounce;
reg [DEBOUNCE_CYCLES-1:0] watchdog_debounce;
reg [DEBOUNCE_CYCLES-1:0] external_debounce;
reg [DEBOUNCE_CYCLES-1:0] parity_debounce;
reg [DEBOUNCE_CYCLES-1:0] ecc_debounce;
reg [DEBOUNCE_CYCLES-1:0] user_debounce;

// Debounce outputs
wire        thermal_fault_debounced;
wire        voltage_fault_debounced;
wire        watchdog_timeout_debounced;
wire        external_fault_pin_debounced;
wire        parity_error_debounced;
wire        ecc_uncorrectable_debounced;
wire        user_safety_fault_debounced;

// Source priority encoder
reg [3:0]   fault_source_id;
reg         fault_source_valid;

// SAFE_HALT latch (safety clock domain)
reg         safe_halt_r;
reg         safe_halt_cause_r;

// Unlock control (safety clock domain)
reg         unlock_req_sync_r1, unlock_req_sync_r2;
reg         unlock_req_pulse;
wire        unlock_code_match;
wire        unlock_allowed;

// Fault history tracking
reg [31:0]  fault_history_r;
reg [7:0]   fault_count_r;
reg         fault_sticky_r;

// =============================================================================
// STAGE 1: CLOCK DOMAIN CROSSING (CDC) — MAIN → SAFETY CLOCK
// Two-stage synchronizer for each fault source
// =============================================================================

always @(posedge clk_safe or negedge rst_safe_n) begin
    if (!rst_safe_n) begin
        thermal_fault_sync_r1 <= 1'b0;
        thermal_fault_sync_r2 <= 1'b0;
        voltage_fault_sync_r1 <= 1'b0;
        voltage_fault_sync_r2 <= 1'b0;
        watchdog_timeout_sync_r1 <= 1'b0;
        watchdog_timeout_sync_r2 <= 1'b0;
        external_fault_pin_sync_r1 <= 1'b0;
        external_fault_pin_sync_r2 <= 1'b0;
        parity_error_sync_r1 <= 1'b0;
        parity_error_sync_r2 <= 1'b0;
        ecc_uncorrectable_sync_r1 <= 1'b0;
        ecc_uncorrectable_sync_r2 <= 1'b0;
        user_safety_fault_sync_r1 <= 1'b0;
        user_safety_fault_sync_r2 <= 1'b0;
    end else begin
        // Thermal fault CDC
        thermal_fault_sync_r1 <= thermal_fault;
        thermal_fault_sync_r2 <= thermal_fault_sync_r1;

        // Voltage fault CDC
        voltage_fault_sync_r1 <= voltage_fault;
        voltage_fault_sync_r2 <= voltage_fault_sync_r1;

        // Watchdog timeout CDC
        watchdog_timeout_sync_r1 <= watchdog_timeout;
        watchdog_timeout_sync_r2 <= watchdog_timeout_sync_r1;

        // External fault pin CDC
        external_fault_pin_sync_r1 <= external_fault_pin;
        external_fault_pin_sync_r2 <= external_fault_pin_sync_r1;

        // Parity error CDC
        parity_error_sync_r1 <= parity_error;
        parity_error_sync_r2 <= parity_error_sync_r1;

        // ECC uncorrectable CDC
        ecc_uncorrectable_sync_r1 <= ecc_uncorrectable;
        ecc_uncorrectable_sync_r2 <= ecc_uncorrectable_sync_r1;

        // User safety fault CDC
        user_safety_fault_sync_r1 <= user_safety_fault;
        user_safety_fault_sync_r2 <= user_safety_fault_sync_r1;
    end
end

// Synchronized fault signals (metastability-safe)
assign thermal_fault_safe = thermal_fault_sync_r2;
assign voltage_fault_safe = voltage_fault_sync_r2;
assign watchdog_timeout_safe = watchdog_timeout_sync_r2;
assign external_fault_pin_safe = external_fault_pin_sync_r2;
assign parity_error_safe = parity_error_sync_r2;
assign ecc_uncorrectable_safe = ecc_uncorrectable_sync_r2;
assign user_safety_fault_safe = user_safety_fault_sync_r2;

// =============================================================================
// STAGE 2: DEBOUNCE FILTERS — ELIMINATE GLITCHES
// Each fault source debounced independently
