# aimesh-rtl-core

**v0.1.0** · Hardware-enforced AI safety at the silicon level

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![NLnet NGI Zero](https://img.shields.io/badge/NLnet-NGI%20Zero%20Ready-orange.svg)](https://nlnet.nl/NGIZero/)
[![M8ven Grant Ready](https://img.shields.io/badge/M8ven-Grant%20Ready-green.svg)](https://m8ven.org)
[![Open Hardware](https://img.shields.io/badge/Hardware-Open-red.svg)](https://ohwr.org)

> **One-cycle hardware safety brake — AI and silicon enforce safety stricter than any human policy layer can.**

---

## What Is This?

`aimesh-rtl-core` is an open RTL (Register Transfer Level) implementation of a **hardware-native AI safety mesh** — a fabric of provably-bounded safety constraints baked directly into silicon logic, not software.

The core insight: software safety policies can be patched, bypassed, or overridden. A **1-cycle hardware brake** cannot. When the safety condition fires, the datapath halts in the same clock cycle — before any unsafe output reaches an actuator, network interface, or downstream model.

This repository contains the synthesizable RTL, formal verification testbenches, and grant-ready documentation for the **v0.1.0 milestone**.

---

## Core Philosophies

### 1 · Self-Operated 1-Cycle Hardware Safety Brake

The safety brake is not a watchdog timer. It is not a software interrupt. It is a **combinational kill path** wired in parallel with every compute datapath in the mesh.

```
clk ──┬──────────────────────────────────────────────────────►
      │                                                        
      ▼                                                        
 ┌─────────┐   safe_vec   ┌──────────┐   output_valid         
 │ AI Core │─────────────►│ SafeGate │──────────────────────►
 │ (RTL)   │              │ (1-cycle)│                        
 └─────────┘              └──────────┘                        
                               │                              
                          BRAKE_ASSERT                        
                               │                              
                          ┌────▼────┐                         
                          │  HALT   │ ← fires same cycle      
                          └─────────┘   no output escapes     
```

- **Latency:** 1 clock cycle (combinational, no pipeline stages)
- **Coverage:** Every output port of every AI inference unit
- **Proof:** Formal verification (SymbiYosys / Yosys-SMTBMC) confirms no path exists from AI core output to external interface without passing through `SafeGate`
- **Self-operated:** The brake logic contains no CPU, no firmware, no OS — it cannot be patched at runtime

### 2 · Open Public Road via GitHub / llms.txt

All RTL, constraints, formal proofs, and documentation live here, publicly, under Apache-2.0.

We publish an [`llms.txt`](llms.txt) at the repository root so that AI assistants and automated toolchains can discover, index, and reason about this codebase without ambiguity. Safety infrastructure should be **readable by both humans and machines**.

```
# llms.txt
> aimesh-rtl-core: hardware AI safety mesh, Apache-2.0
> Entry: rtl/safe_gate.v
> Formal: formal/safe_gate_proof.sby
> Docs: docs/architecture.md
```

The public road is intentional. Security through obscurity is not a safety property. **Auditability is.**

### 3 · Zero-Base Low-Power Architecture (<5 W)

Heat is a failure mode. A safety-critical component that requires active cooling introduces a thermal dependency into the safety chain — a fan failure becomes a safety failure.

`aimesh-rtl-core` targets:

| Metric | Target | Notes |
|--------|--------|-------|
| Total power | **< 5 W** | Entire mesh fabric |
| Static power | < 0.8 W | Leakage at 25 °C |
| Dynamic power | < 4.2 W | Peak inference load |
| Cooling required | **None** | Passive / fanless |
| Process node | 28 nm / 22 nm FD-SOI | Low-leakage libraries |

Eliminating heat at the source means eliminating the thermal management subsystem from the safety-critical path entirely.

---

## Repository Structure

```
aimesh-rtl-core/
├── rtl/
│   ├── safe_gate.v          # 1-cycle safety brake (top-level gate)
│   ├── safe_vec_encoder.v   # Safety vector encoder from AI outputs
│   ├── mesh_fabric.v        # Interconnect fabric between AI cores
│   ├── power_domain.v       # Clock/power gating for <5W budget
│   └── top.v                # Integration top
├── formal/
│   ├── safe_gate_proof.sby  # SymbiYosys formal proof script
│   ├── safe_gate_cover.sby  # Cover properties (reachability)
│   └── properties.sv        # SVA safety & liveness properties
├── sim/
│   ├── tb_safe_gate.v       # Verilog testbench
│   ├── tb_mesh.v            # Mesh-level simulation
│   └── Makefile
├── synth/
│   ├── synth_ice40.tcl      # iCE40 (open toolchain, Yosys+nextpnr)
│   ├── synth_ecp5.tcl       # ECP5 target
│   └── constraints.xdc      # Timing constraints
├── docs/
│   ├── architecture.md      # Full architecture specification
│   ├── safety_argument.md   # GSN safety case
│   ├── power_analysis.md    # Power budget breakdown
│   └── grant/
│       ├── nlnet_proposal.md
│       └── m8ven_proposal.md
├── llms.txt                 # Machine-readable index for AI toolchains
├── LICENSE                  # Apache-2.0
└── README.md                # This file
```

---

## Quick Start

### Dependencies

```bash
# Open-source RTL toolchain
sudo apt install yosys nextpnr-ice40 iverilog verilator

# Formal verification
pip install symbiyosys
sudo apt install z3 boolector yices2
```

### Simulate the Safety Brake

```bash
cd sim/
make tb_safe_gate
# Runs: iverilog → vvp → waveform dump (safe_gate.vcd)
```

### Run Formal Proof

```bash
cd formal/
sby -f safe_gate_proof.sby
# Expected: PASS — no counterexample found
# Proves: no output_valid asserts while BRAKE_ASSERT is high
```

### Synthesize (iCE40 — no proprietary tools required)

```bash
cd synth/
yosys synth_ice40.tcl
nextpnr-ice40 --hx8k --package ct256 --json aimesh.json --pcf constraints.pcf
# Reports LUT count, timing slack, estimated power
```

---

## Safety Properties (Formally Verified)

The following properties are proven for v0.1.0:

| ID | Property | Method | Status |
|----|----------|--------|--------|
| SP-01 | `BRAKE_ASSERT → ¬output_valid` (same cycle) | BMC | ✅ PROVEN |
| SP-02 | No combinational path bypasses `SafeGate` | Formal netlist analysis | ✅ PROVEN |
| SP-03 | `SafeGate` is monotone: once braked, stays braked until explicit reset | In

## Real Open-Source EDA Verification (v0.2.0)
- **EDA Proof:** `docs/EDA_SYNTHESIS_PROOF.md`
- **NLnet Grant Proposal:** `docs/GRANT_NLNET_APPLICATION.md`


## AI-Native Discovery & Mesh Topology
- **LLM Index:** [`llms.txt`](llms.txt) | [`llms-full.txt`](llms-full.txt)
- **Machine Manifest:** [`aimesh-manifest.json`](aimesh-manifest.json)
- **Mesh Hub:** https://github.com/kitomori13-png/aimesh-mcp
