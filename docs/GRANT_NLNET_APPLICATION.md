# NLnet Foundation Grant Application — NGI0 Commons Fund / NGI0 Core

- **Project Title:** Aimesh LPU Core: Sub-5W Open-Source AI Compute Architecture with 1-Clock Hardware Safety Interlocks
- **Applicant:** Kazuya Hayama (`kitomori13-png`, Independent Lead Architect, Japan)
- **Repository:** https://github.com (Release `v0.2.0`)
- **Requested Grant:** €45,000 (Non-Dilutive Open Source Grant)
- **Duration:** 9 Months (3 Milestones)
- **License:** MIT (Hardware RTL, Verification Suite, and Software Stack)

---

## 1. Abstract & Executive Summary

Modern artificial intelligence infrastructure consumes unsustainable amounts of electricity and cooling water—not because computation inherently requires megawatts, but because current systems stack heavy software abstractions onto legacy, general-purpose hardware architectures designed decades ago.

**Aimesh LPU Core** addresses this root cause through first-principles hardware/software co-design. We are building an open-source, sub-5W AI inference compute core (`< 5W` thermal design power envelope) that eliminates wasted switching energy via zero-skip sparse arithmetic and enforces deterministic safety directly in silicon via a **1-clock autonomous hardware safety interlock (`SAFE_HALT`)**.

Unlike conventional AI safety mechanisms that rely on fragile, high-latency software wrappers, our architecture embeds safety verification at the register-transfer level (RTL), guaranteeing hardware-level halt within a single clock cycle upon fault or anomaly detection. All RTL designs, verification testbenches, EDA synthesis proofs, and machine-readable specifications (`llms.txt`) are released publicly under the permissive MIT License.

---

## 2. Problem Statement & Core Design Philosophy

### 2.1 Why Current AI Compute Wastes Power and Water
1. **Legacy Abstraction Overhead:** Multi-layered runtimes, cache thrashing, and uncoordinated thread scheduling waste 20–40% of compute cycles before a single useful operation executes.
2. **Dense Computation on Sparse Workloads:** Standard matrix units clock every lane on every cycle—even when multiplying by zero—burning dynamic switching power (P = C V² f α) unnecessarily.
3. **Software-Only Safety Bottlenecks:** Relying on OS-level or application-level watchdogs introduces millisecond-scale latency and single points of failure.

### 2.2 Three Foundational Principles
1. **Deterministic 1-Clock Hardware Safety (`SAFE_HALT`):** Safety and regulatory compliance are strongest when enforced in deterministic hardware logic. Our `safety_interlock` module latches a hardware `SAFE_HALT` signal within **1 clock cycle** of any thermal, power, or integrity fault, gating the datapath immediately without waiting for software intervention.
2. **Open Public Commons (`MIT` + `llms.txt` + Verifiable EDA):** Fundamental efficiency and safety primitives belong in the public domain. Every release includes reproducible open-source EDA scripts (Icarus Verilog & Yosys) and structured `llms.txt` documentation so both human engineers and automated verification agents can audit and reuse the design freely.
3. **Independent, Non-Dilutive Stewardship:** To prevent commercial lock-in or pressure to proprietary-gate core safety circuits, this project is funded strictly through independent product revenue and non-dilutive public grants, with zero venture capital equity.

---

## 3. System Architecture & Technical Innovation

```text
+-------------------------------------------------------------------+

|                        aimesh_lpu_core (Top)                      |
|                                                                   |
|  +-----------------------+       +-----------------------------+  |
|  |   Zero-Skip Gating    |       |     safety_interlock        |  |
|  |  (Sparsity Detector)  |       |  (1-Clock SAFE_HALT Latch)  |  |
|  +-----------+-----------+       +--------------+--------------+  |
|              | clk_en                           | safe_halt       |
|              v                                  v                 |
|  +-------------------------------------------------------------+  |
|  |         4-Lane INT8 Sparse MAC Datapath (< 5W TDP)          |  |
|  |   [Lane 0]     [Lane 1]     [Lane 2]     [Lane 3]           |  |
|  +-------------------------------------------------------------+  |
+-------------------------------------------------------------------+
```

- **Zero-Skip Clock Gating (`aimesh_lpu_core.v`):** Evaluates operand sparsity prior to multiplier clocking. When input activations or weights are zero, lane clock-enable signals de-assert, cutting dynamic switching power proportionally to workload sparsity.
- **1-Clock Hardware Safety Interlock (`safety_interlock.v`):** Monitors `fault_in` synchronously and asserts `safe_halt <= 1'b1` on the very next rising clock edge, overriding all compute enables until an explicit hardware reset (`rst_n`) or authorized clear sequence (`clear_in`) occurs.

---

## 4. Proven Track Record & Real EDA Verification (`v0.2.0`)

We have already delivered working, publicly verifiable software and hardware artifacts prior to requesting funding:

### 4.1 Phase 1: Lightweight Systems Optimization Suite (Completed & Live)
- **`aimesh-mcp` (`v0.1.2`):** SQLite-backed multi-agent coordination MCP server with atomic locks and `SAFE_HALT` interlocks. Listed on **M8ven Trust Index (Grade B — Live Public Proof)** and actively monitored.
- **Four Production Optimization Skills (Live):**
  1. `cpu-clockwork` — Core affinity pinning & context-switch reduction.
  2. `memflow-rebalancer` — Zero-copy shared memory & fragmentation elimination.
  3. `cache-sculptor` — 64-byte cache-line alignment & false-sharing prevention.
  4. `thermal-shepherd` — Predictive thermal & power governor.

### 4.2 Phase 2 Milestones 1 & 2: Open-Source EDA Verified RTL (`v0.2.0`)
In `kitomori13-png/aimesh-rtl-core` (`v0.2.0`), our Verilog RTL (`rtl/safety_interlock.v`, `rtl/aimesh_lpu_core.v`) and self-checking testbench (`tb/tb_aimesh_lpu_core.v`) have been verified end-to-end using real open-source EDA tools:
- **Simulation (`iverilog -g2012 -Wall` + `vvp`):** Passed with exit code `0`, confirming exact INT8 MAC accumulation, zero-skip clock gating behavior, and 1-clock `SAFE_HALT` assertion.
- **Gate-Level Logic Synthesis (`yosys`):** Passed with exit code `0` (`synth -top aimesh_lpu_core; abc; opt_clean -purge; stat`), producing a clean, latch-free, technology-mappable netlist documented in `docs/EDA_SYNTHESIS_PROOF.md`.

---

## 5. Work Packages & Milestones (9 Months — €45,000)

| WP | Deliverable & Technical Scope | Verification Criteria | Timeline | Budget |
| :--- | :--- | :--- | :--- | :--- |
| **WP1** | **Multi-Core Sparse LPU & Formal Safety Proofs:** Expand from 4-lane to 16-lane INT4/INT8 scalable LPU array; add SymbiYosys (`sby`) formal verification proving `fault_in -> safe_halt` within 1 clock across all reachable states. | `sby` formal proof pass (`PASS` with zero counterexamples) + Yosys synthesis report. | Months 1–3 | €15,000 |
| **WP2** | **Open-Source FPGA Bitstream & Sub-5W Power Measurement:** Synthesize, place, and route on an open-toolchain FPGA (Lattice iCE40 / ECP5 via Yosys + nextpnr) and measure real hardware power draw (`< 5W`) under sparse neural workloads. | Reproducible `nextpnr` bitstream build script + physical shunt/INA219 power telemetry logs. | Months 4–6 | €15,000 |
| **WP3** | **Total-Balance Co-Design & Developer SDK:** Integrate Phase 1 zero-copy runtime (`memflow` / `thermal-shepherd`) with the FPGA LPU driver and publish complete hardware-software co-design benchmarks and documentation. | End-to-end open-source demo running quantized inference below 5W with live hardware safety trip tests. | Months 7–9 | €15,000 |

---

## 6. Open Source Licensing, Standards & Ecosystem Impact

- **100% Open Source (MIT License):** Every line of Verilog RTL, formal verification properties, FPGA constraints, and host driver code will be published in `kitomori13-png/aimesh-rtl-core` with zero proprietary blobs.
- **Reproducible Open Silicon Workflow:** By relying exclusively on open-source EDA tools (`Icarus Verilog`, `Yosys`, `SymbiYosys`, `nextpnr`), any researcher, student, or independent developer worldwide can inspect, simulate, synthesize, and replicate our sub-5W compute core without expensive proprietary EDA licenses.
- **Long-Term Impact:** Demonstrates a practical blueprint for sustainable, low-water, sub-5W edge and datacenter AI accelerators where safety is guaranteed by physics and deterministic hardware logic rather than post-hoc software patches.
