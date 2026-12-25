#!/usr/bin/env python3
"""sim/cycle_accurate_sim.py - Cycle-accurate model of aimesh_lpu_core & safety_interlock"""

import unittest
import json
import sys
import ctypes

def to_signed8(v):
    return ctypes.c_int8(v).value

def to_signed32(v):
    return ctypes.c_int32(v).value

class SafetyInterlock:
    SAFE_UNLOCK_CODE = 0xA5
    DEBOUNCE_CYCLES  = 2

    def __init__(self):
        self.rst_safe_n = 1
        self._sync = {s: [0, 0] for s in ('thermal','voltage','watchdog','external','parity','ecc','user')}
        self._deb  = {s: 0 for s in self._sync}
        self.safe_halt        = 0
        self.safe_halt_cause  = 0
        self.safe_halt_source = 0
        self.unlock_denied    = 0
        self.unlock_success   = 0
        self.fault_history    = 0
        self.fault_count      = 0
        self.fault_sticky     = 0
        self._prev_unlock_req = 0

    def _source_map(self):
        return {'thermal':(0x01,1),'voltage':(0x02,2),'watchdog':(0x04,3),'external':(0x08,4),'parity':(0x10,5),'ecc':(0x20,6),'user':(0x40,7)}

    def clock_safe(self, inputs: dict):
        if not self.rst_safe_n:
            self.__init__(); return
        src_names = list(self._sync.keys())
        raw = {'thermal':inputs.get('thermal_fault',0),'voltage':inputs.get('voltage_fault',0),'watchdog':inputs.get('watchdog_timeout',0),'external':inputs.get('external_fault_pin',0),'parity':inputs.get('parity_error',0),'ecc':inputs.get('ecc_uncorrectable',0),'user':inputs.get('user_safety_fault',0)}
        for s in src_names:
            self._sync[s][1] = self._sync[s][0]
            self._sync[s][0] = raw[s] & 1
        debounced = {}
        for s in src_names:
            self._deb[s] = ((self._deb[s] << 1) | self._sync[s][1]) & 0x3
            debounced[s] = 1 if self._deb[s] == 0x3 else 0
        any_fault = any(debounced[s] for s in src_names)
        force_halt = inputs.get('safety_force_halt', 0)
        unlock_req  = inputs.get('safety_unlock_req', 0)
        unlock_code = inputs.get('safety_unlock_code', 0)
        rising_pulse = (unlock_req == 1) and (self._prev_unlock_req == 0)
        self._prev_unlock_req = unlock_req
        code_match = (unlock_code == self.SAFE_UNLOCK_CODE)
        self.unlock_denied  = 0
        self.unlock_success = 0
        if rising_pulse:
            if code_match and self.safe_halt and not force_halt and not any_fault:
                self.safe_halt       = 0
                self.safe_halt_cause = 0
                self.unlock_success  = 1
            else:
                self.unlock_denied = 1
        if any_fault or force_halt:
            if not self.safe_halt:
                self.safe_halt       = 1
                self.safe_halt_cause = 1
                smap = self._source_map()
                for s in src_names:
                    if debounced[s]:
                        self.safe_halt_source = smap[s][1]
                        break
                mask = 0
                for s in src_names:
                    if debounced[s]:
                        mask |= smap[s][0]
                self.fault_history = (self.fault_history | mask) & 0xFFFFFFFF
                self.fault_count   = min(self.fault_count + 1, 0xFF)
                self.fault_sticky  = 1

class AiMeshLPUCore:
    NUM_LANES   = 4
    ACCUM_WIDTH = 32

    def __init__(self):
        self.rst_n = 1
        self.safety = SafetyInterlock()
        self.accum  = [0] * self.NUM_LANES
        self.zero_skip_count = 0
        self.perf_mac_ops    = 0
        self.perf_cycles     = 0
        self.power_state     = 0
        self._pwr_gate_req_prev = 0
        self.pwr_gate_ack    = 0

    def reset(self):
        self.accum           = [0] * self.NUM_LANES
        self.zero_skip_count = 0
        self.perf_mac_ops    = 0
        self.perf_cycles     = 0
        self.power_state     = 0
        self.pwr_gate_ack    = 0
        self.safety.__init__()

    def clock(self, inputs: dict):
        if not self.rst_n:
            self.reset(); return
        self.safety.clock_safe(inputs)
        safe_halt = self.safety.safe_halt
        lanes = []
        for i in range(self.NUM_LANES):
            w = to_signed8(inputs.get(f'lane{i}_weight', 0))
            a = to_signed8(inputs.get(f'lane{i}_activation', 0))
            v = inputs.get(f'lane{i}_valid', 0)
            lanes.append((w, a, v))
        accum_clear = inputs.get('accum_clear', 0)
        accum_load  = inputs.get('accum_load',  0)
        accum_seed  = inputs.get('accum_seed',  [0]*self.NUM_LANES)
        self.cg_active       = 0
        self.zero_skip_event = 0
        self.result_valid    = 0
        self.result_overflow = 0
        zero_bits = 0
        if not safe_halt:
            for i, (w, a, v) in enumerate(lanes):
                zero_det = (w == 0) or (a == 0)
                cg_en    = v and not zero_det
                if zero_det:
                    zero_bits |= (1 << i)
                if cg_en:
                    self.cg_active |= (1 << i)
                if (accum_clear >> i) & 1:
                    seed = accum_seed[i] if (accum_load >> i) & 1 else 0
                    self.accum[i] = to_signed32(seed)
                elif cg_en:
                    product = w * a
                    prev    = self.accum[i]
                    nxt     = to_signed32(prev + product)
                    if (prev >= 0 and nxt < 0) or (prev < 0 and nxt >= 0):
                        self.result_overflow |= (1 << i)
                    self.accum[i] = nxt
                    self.perf_mac_ops += 1
                    self.result_valid |= (1 << i)
            self.zero_skip_count = (self.zero_skip_count + bin(zero_bits).count('1')) & 0xFFFFFFFF
            self.zero_skip_event = zero_bits
            self.perf_cycles    += 1
            pwr_req = inputs.get('pwr_gate_req', 0)
            if pwr_req and self.power_state == 0:
                self.power_state  = 2
                self.pwr_gate_ack = 1
            elif not pwr_req and self.power_state == 2:
                self.power_state  = 0
                self.pwr_gate_ack = 0
        else:
            self.zero_skip_count = 0

    @property
    def results(self):
        return list(self.accum)

class TestAiMeshLPUCore(unittest.TestCase):
    _total_mac_ops = 0
    _total_cycles  = 0
    _zero_skips    = 0

    def setUp(self):
        self.dut = AiMeshLPUCore()

    def test_01_reset_clears_accumulators(self):
        dut = self.dut
        dut.clock({'lane0_weight': 3, 'lane0_activation': 4, 'lane0_valid': 1})
        dut.rst_n = 0
        dut.clock({})
        dut.rst_n = 1
        self.assertEqual(dut.results, [0, 0, 0, 0])

    def test_02_basic_mac_accumulation(self):
        dut = self.dut
        for _ in range(2):
            dut.clock({'lane0_weight': 3, 'lane0_activation': 4, 'lane0_valid': 1})
        self.assertEqual(dut.results[0], 24)
        TestAiMeshLPUCore._total_mac_ops += dut.perf_mac_ops
        TestAiMeshLPUCore._total_cycles  += dut.perf_cycles

    def test_03_zero_skip_gating(self):
        dut = self.dut
        dut.clock({'lane1_weight': 0, 'lane1_activation': 7, 'lane1_valid': 1})
        self.assertEqual(dut.results[1], 0)
        self.assertGreater(dut.zero_skip_count, 0)
        TestAiMeshLPUCore._zero_skips += dut.zero_skip_count

    def test_04_safety_interlock_halt(self):
        dut = self.dut
        for _ in range(SafetyInterlock.DEBOUNCE_CYCLES + 1):
            dut.clock({'external_fault_pin': 1, 'lane0_weight': 5, 'lane0_activation': 5, 'lane0_valid': 1})
        self.assertEqual(dut.safety.safe_halt, 1)
        frozen = dut.results[0]
        dut.clock({'lane0_weight': 5, 'lane0_activation': 5, 'lane0_valid': 1})
        self.assertEqual(dut.results[0], frozen)

    def test_05_unlock_correct_code(self):
        dut = self.dut
        for _ in range(SafetyInterlock.DEBOUNCE_CYCLES + 1):
            dut.clock({'external_fault_pin': 1})
        self.assertEqual(dut.safety.safe_halt, 1)
        dut.clock({'safety_unlock_code': 0xA5, 'safety_unlock_req': 1})
        self.assertEqual(dut.safety.safe_halt, 0)
        self.assertEqual(dut.safety.unlock_success, 1)

    def test_06_unlock_wrong_code(self):
        dut = self.dut
        for _ in range(SafetyInterlock.DEBOUNCE_CYCLES + 1):
            dut.clock({'external_fault_pin': 1})
        self.assertEqual(dut.safety.safe_halt, 1)
        dut.clock({'safety_unlock_code': 0x00, 'safety_unlock_req': 1})
        self.assertEqual(dut.safety.safe_halt, 1)
        self.assertEqual(dut.safety.unlock_denied, 1)

    def test_07_multi_lane_mac(self):
        dut = self.dut
        inp = {}
        for i in range(4):
            inp[f'lane{i}_weight']     = i + 1
            inp[f'lane{i}_activation'] = 2
            inp[f'lane{i}_valid']      = 1
        dut.clock(inp)
        for i in range(4):
            self.assertEqual(dut.results[i], (i + 1) * 2)

    def test_08_accum_clear_and_seed(self):
        dut = self.dut
        dut.clock({'lane0_weight': 10, 'lane0_activation': 10, 'lane0_valid': 1})
        self.assertEqual(dut.results[0], 100)
        dut.clock({'accum_clear': 0x1, 'accum_load': 0x1, 'accum_seed': [42, 0, 0, 0]})
        self.assertEqual(dut.results[0], 42)

    def test_09_power_gating(self):
        dut = self.dut
        dut.clock({'pwr_gate_req': 1})
        self.assertEqual(dut.power_state, 2)
        self.assertEqual(dut.pwr_gate_ack, 1)
        dut.clock({'pwr_gate_req': 0})
        self.assertEqual(dut.power_state, 0)
        self.assertEqual(dut.pwr_gate_ack, 0)

    def test_10_overflow_detection(self):
        dut = self.dut
        dut.accum[0] = 2**31
