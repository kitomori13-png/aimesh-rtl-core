# AiMesh LPU Core: Complete Microarchitecture & Verilog Design

## Design Philosophy Alignment
- **Safety Brake**: 1-cycle `safety_interlock` → `SAFE_HALT` (hardware, not firmware)
- **Open Road**: Full port specification for GitHub/llms.txt publication
- **Zero-Base Power**: Zero-skip clock gating eliminates switching on sparse data

---

## Microarchitecture Overview

```
┌─────────────────────────────────────────────────────────────────────┐
│                    AIMESH_LPU_CORE (< 5W @ 250MHz)                  │
│                                                                      │
│  ┌──────────────┐    ┌─────────────────────────────────────────┐    │
│  │  SAFETY      │    │         4-LANE INT8 SPARSE MAC           │    │
│  │  INTERLOCK   │───▶│  ┌────┐ ┌────┐ ┌────┐ ┌────┐           │    │
│  │  (1-cycle    │    │  │MAC0│ │MAC1│ │MAC2│ │MAC3│           │    │
│  │   latch)     │    │  └────┘ └────┘ └────┘ └────┘           │    │
│  └──────────────┘    │     ↑       ↑       ↑       ↑           │    │
│         │            │  ┌──────────────────────────────┐       │    │
│         ▼            │  │   ZERO-SKIP CLOCK GATE CTRL  │       │    │
│  ┌──────────────┐    │  │   (ICG per lane + accumulator│       │    │
│  │  SAFE_HALT   │    │  └──────────────────────────────┘       │    │
│  │  FSM OUTPUT  │    └─────────────────────────────────────────┘    │
│  └──────────────┘                                                    │
│                                                                      │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │  POWER DOMAINS: VDD_CORE(0.8V) | VDD_IO(1.8V) | VDD_SAFE    │   │
│  └──────────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────────┘
```

---

## Complete Verilog: Top-Level Module

```verilog
// =============================================================================
// FILE: aimesh_lpu_core.v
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
    // -------------------------------------------------------------------------
    // Configurable Parameters
    // -------------------------------------------------------------------------
    parameter integer NUM_LANES        = 4,    // Parallel MAC lanes
    parameter integer DATA_WIDTH       = 8,    // INT8 operand width
    parameter integer ACCUM_WIDTH      = 32,   // Accumulator width (overflow safe)
    parameter integer VECTOR_DEPTH     = 16,   // Dot-product depth per issue
    parameter integer SAFETY_CODE_W    = 8,    // Safety watchdog code width
    parameter [SAFETY_CODE_W-1:0]
              SAFE_UNLOCK_CODE = 8'hA5         // Must match to release SAFE_HALT
)(
    // =========================================================================
    // CLOCK & RESET DOMAIN
    // =========================================================================
    input  wire                         clk,            // 250 MHz system clock
    input  wire                         clk_safe,       // Independent safety clock
                                                        // (async to clk, always-on)
    input  wire                         rst_n,          // Active-low async reset
    input  wire                         rst_safe_n,     // Safety domain reset

    // =========================================================================
    // SAFETY INTERLOCK — CORE PHILOSOPHY (1): HARDWARE SAFETY BRAKE
    // Assertion of safety_interlock latches SAFE_HALT within 1 clock cycle.
    // No firmware, no interrupt handler, no OS — pure combinational→FF path.
    // =========================================================================
    input  wire                         safety_interlock,       // ANY source: thermal,
                                                                // voltage, watchdog,
                                                                // external pin
    input  wire [SAFETY_CODE_W-1:0]     safety_unlock_code,     // Must == SAFE_UNLOCK_CODE
                                                                // to clear SAFE_HALT
    input  wire                         safety_unlock_req,      // Pulse to attempt unlock
    output wire                         safe_halt,              // SAFE_HALT status (latched)
    output wire                         safe_halt_cause,        // Registered cause flag
    output wire [3:0]                   safe_halt_source,       // Encoded source ID

    // =========================================================================
    // OPERAND INPUT — 4 LANES × INT8 WEIGHT + ACTIVATION
    // =========================================================================
    // Lane 0
    input  wire signed [DATA_WIDTH-1:0] lane0_weight,           // INT8 weight
    input  wire signed [DATA_WIDTH-1:0] lane0_activation,       // INT8 activation
    input  wire                         lane0_valid,            // Operand pair valid
    // Lane 1
    input  wire signed [DATA_WIDTH-1:0] lane1_weight,
    input  wire signed [DATA_WIDTH-1:0] lane1_activation,
    input  wire                         lane1_valid,
    // Lane 2
    input  wire signed [DATA_WIDTH-1:0] lane2_weight,
    input  wire signed [DATA_WIDTH-1:0] lane2_activation,
    input  wire                         lane2_valid,
    // Lane 3
    input  wire signed [DATA_WIDTH-1:0] lane3_weight,
    input  wire signed [DATA_WIDTH-1:0] lane3_activation,
    input  wire                         lane3_valid,

    // =========================================================================
    // ACCUMULATOR CONTROL
    // =========================================================================
    input  wire [NUM_LANES-1:0]         accum_clear,            // Per-lane clear (sync)
    input  wire [NUM_LANES-1:0]         accum_load,             // Load external seed
    input  wire [ACCUM_WIDTH-1:0]       accum_seed [0:NUM_LANES-1], // Seed values

    // =========================================================================
    // RESULT OUTPUT
    // =========================================================================
    output wire signed [ACCUM_WIDTH-1:0] result_lane0,          // Accumulated result
    output wire signed [ACCUM_WIDTH-1:0] result_lane1,
    output wire signed [ACCUM_WIDTH-1:0] result_lane2,
    output wire signed [ACCUM_WIDTH-1:0] result_lane3,
    output wire [NUM_LANES-1:0]          result_valid,          // Result valid per lane
    output wire [NUM_LANES-1:0]          result_overflow,       // Overflow detect per lane

    // =========================================================================
    // ZERO-SKIP CLOCK GATE STATUS — CORE PHILOSOPHY (3): ZERO-BASE POWER
    // =========================================================================
    output wire [NUM_LANES-1:0]          cg_active,             // Clock gate open per lane
    output wire [NUM_LANES-1:0]          zero_skip_event,       // Zero detected, skipped
    output wire [31:0]                   zero_skip_count,       // Cumulative skip counter

    // =========================================================================
    // POWER MANAGEMENT
    // =========================================================================
    input  wire                          pwr_gate_req,          // Request power gate
    output wire                          pwr_gate_ack,          // Power gate acknowledged
    output wire [3:0]                    power_state,           // Current power FSM state

    // =========================================================================
    // PERFORMANCE MONITORING
    // =========================================================================
    output wire [31:0]                   perf_mac_ops,          // MAC operations executed
    output wire [31:0]                   perf_cycles,           // Total cycles
    output wire [15:0]                   perf_util_pct,         // Utilization × 100

    // =========================================================================
    // DEBUG / SCAN (tie-off in production)
    // =========================================================================
    input  wire                          scan_en,               // Scan enable
    input  wire                          scan_in,               // Scan chain in
    output wire                          scan_out               // Scan chain out
);

// =============================================================================
// INTERNAL SIGNAL DECLARATIONS
// =============================================================================

// Safety domain signals
wire        safe_halt_set;
wire        safe_halt_clear;
reg         safe_halt_r;