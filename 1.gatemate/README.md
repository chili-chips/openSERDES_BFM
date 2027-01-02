<!--
SPDX-FileCopyrightText: 2026 Chili.CHIPS

SPDX-License-Identifier: BSD-3-Clause
-->

# Target 1: GateMate SerDes BFM

<div align="center">
  <a href="https://colognechip.com"><img width="30%" alt="CologneChip logo" src="../0.doc/artwork/Cologne-Chip.logo.png"></a>
  &nbsp;&nbsp;
  <a href="https://colognechip.com/programmable-logic/gatemate/"><img width="30%" alt="GateMate logo" src="../0.doc/artwork/GateMate.png"></a>
</div>

`1.model/ccfpga_serdes.BFM.sv` is an open-source behavioural model of the GateMate SerDes, for simulation. It runs in Verilator, Icarus Verilog, Vivado XSIM and JanusHDL ([status](../README.md)). Verilator and Icarus keep it open tools only.

**The SerDes is CologneChip's.** The `CC_SERDES` hard macro of the [GateMate FPGA](https://colognechip.com/programmable-logic/gatemate/) is designed by [CologneChip](https://colognechip.com). This BFM models it from their datasheet DS1001 and their simulation model. The datasheets are on CologneChip's site; they are not part of this repository. The BFM itself is by Chili.CHIPS.

**Level: `ccfpga_serdes`, not `CC_SERDES`.** The model replaces CologneChip's simulation model `ccfpga_serdes` (NDA), with its module name, ports and parameters, not the `CC_SERDES` primitive ([the two levels](#ccfpga_serdes-vs-cc_serdes)).

**One instance, chip and simulation.** [`1.model/ccfpga_serdes.SYNTH.sv`](1.model/ccfpga_serdes.SYNTH.sv) is `ccfpga_serdes` for the chip: `CC_SERDES` behind the same ports and parameters, with `CC_SERDES`'s defaults, names only, no logic. A design instantiates `ccfpga_serdes` once, with no `` `ifdef SYNTHESIS ``: the file list takes `.SYNTH.sv` for synthesis and `.BFM.sv` for simulation.

It was developed in [openCologne](https://github.com/chili-chips/openCologne) (7.SerDes). openCologne and [openCologne-PCIE](https://github.com/chili-chips/openCologne-PCIE) use it as a git submodule. This folder is the master copy.

**Self-test** (WSL2 Ubuntu 24.04, wall clock with the build; per simulator: [top README](../README.md#self-test)):

| Target | Simulator | Runs | Result |
|---|---|---|---|
| `make sim_modes` | Verilator 5.055 | 38 `tb_modes`, 9 mode comparisons, 6 `tb_rules` | PASS, 561 s (16 builds; one run 0.04 s) |
| `make sim_icarus` | Icarus 14.0 (devel) | 15 `tb_modes`, 6 `tb_rules` | PASS, 33 s |
| `make sim_xsim` | Vivado XSIM 2026.2 | 3 `tb_modes`, 6 `tb_rules` | `tb_modes` PASS; `tb_rules` no: a known XSIM issue (#9) |
| `make sim_janushdl` | JanusHDL 0.22.0 | 3 `tb_modes`, 6 `tb_rules` | PASS, 126 s |
| `make formal` | Yosys 0.70 + Icarus | 5 SAT proofs, 1 exhaustive | PASS, 6 of 6, 19 s |
| `make sanity` | all of the above | a few runs of each | PASS, about 2 minutes |
| `make regression` | all of the above | each target in full | PASS, about 12 minutes (JanusHDL as known) |

| File | Content |
|---|---|
| [`1.model/ccfpga_serdes.BFM.sv`](1.model/ccfpga_serdes.BFM.sv) | the model, for simulation |
| [`1.model/ccfpga_serdes.SYNTH.sv`](1.model/ccfpga_serdes.SYNTH.sv) | for synthesis: `CC_SERDES` behind the model's ports and parameters |
| [`1.model/ccfpga_serdes_pkg.sv`](1.model/ccfpga_serdes_pkg.sv) | 8b/10b codec and PRBS as functions, the model settings (`CDR_MODEL`, `BHV_*`) |
| [`1.model/bfm.filelist`](1.model/bfm.filelist), [`synth.filelist`](1.model/synth.filelist) | the file lists, for simulation and for the chip; every flow here reads them through [`../filelist.sh`](../filelist.sh) |
| [`3.sim-regression/Makefile`](3.sim-regression/Makefile) | its own tests: `make` in this folder runs `sim_modes`, `sim_icarus` and `formal`; output in `work/` |
| [`3.sim-regression/run-sanity.sh`](3.sim-regression/run-sanity.sh), [`run-regression.sh`](3.sim-regression/run-regression.sh) | the sanity and regression lists (`make sanity`, `make regression`) |
| [`3.sim-regression/tb_modes.sv`](3.sim-regression/tb_modes.sv) | one model looped back: the three `CDR_MODEL`s against each other, PRBS, decode table, registers |
| [`3.sim-regression/tb_rules.sv`](3.sim-regression/tb_rules.sv) | the model's behaviour at its ports, rule by rule, where DS1001 is silent |
| [`3.sim-regression/tb_ppm.sv`](3.sim-regression/tb_ppm.sv) | two models a frequency offset apart: the recovered clock against a local one |
| [`3.sim-regression/tb_ssc.sv`](3.sim-regression/tb_ssc.sv) | a spread-spectrum REFCLK, common clock: the ADPLL loop with `PLL_CI` 1 and 4 |
| [`1.model/ssc_refclk.sv`](1.model/ssc_refclk.sv) | a reference clock for test benches, spread spectrum optional; not in `bfm.filelist` |
| [`1.model/ccfpga_serdes.vlt`](1.model/ccfpga_serdes.vlt) | Verilator: no lint on the model |
| [`2.formal/`](2.formal) | formal proofs of the 8b/10b codec (`run-formal.sh`) |

## `ccfpga_serdes` vs `CC_SERDES`

| | `CC_SERDES` (chip) | `ccfpga_serdes` (vendor sim model, this BFM) |
|---|---|---|
| What | the hard-macro primitive, a Yosys black box | a behavioural model of the same macro |
| Parameters | 208 | 115 (+ `SERDES_ENABLE`, `SERDES_AUTO_INIT` in this BFM); 105 shared by name |
| Only here | the TX sets for electrical idle (`*_EI`) and receiver detection (`*_RXDET`); static values and overrides of control ports (`*_OVR`, e.g. `TX_POLARITY`, `RX_PCS_RESET`) | `ALIGN_*` (`RX_ALIGN_*` on `CC_SERDES`), `RX_RESETDONE_GATE`, `TX_BUFFER_ADDR_WIDTH`, the DFE overrides `RX_*_OVR` |
| Ports | 61, upper case | 84, lower case; 49 shared (case aside) |
| Clocks | `PLL_CLK_O`, `TX_CLK_I`, `RX_CLK_I`, `RX_CLK_O`, `REGFILE_CLK_I` | `clk_core_pll_o`, `clk_core_tx_i`, `clk_core_rx_i`, `clk_core_rx_o`, `clk_reg_i`, plus `clk_ref_i`, `clk_cfg_i` and their resets |
| Only here | `*_POWER_DOWN_N_I`, `*_RESET_DONE_O`, `TX_DETECT_RX_*_O`, `RX_EI_EN_O` (other names on the model) | the config port (`cfg_en_i`, `cfgfile_*`), serial pins (`*_serio_*`), `refclk_sel_o`, `refclk_rterm_o`, scan and test |
| Bring-up | parameters set the register reset values: `SERDES_ENABLE = 1` and `PLL_EN_ADPLL_CTRL = 1` start it | the vendor model starts disabled: `0x5C` (SerDes Enable) on the config port, then the PLL on in `PLL_CFG0` (`0x50`). This BFM also takes the parameters, and `0x5C` on the regfile, as the chip does |

## Why

This model is fast, open, and runs your RTL as built, in Verilator or Icarus: no co-simulation, no VProc. It also behaves like the silicon where a careless model wouldn't: the RX word counter starts at a random phase, so a comma can land in any lane the configuration allows, and logic that assumes lane 0 fails in simulation, not on the board.

## Quick start

Compile the package first, then the model, then your design and testbench. The HDL has no `` `timescale ``: give `1ns/10ps` on the simulator command line (XSIM: `xelab --timescale 1ns/10ps`; JanusHDL always uses 1ns/1ps).

```sh
# Verilator
verilator --binary --timing --timescale 1ns/10ps \
  ccfpga_serdes_pkg.sv ccfpga_serdes.BFM.sv <design and testbench>

# Icarus Verilog: no option for it, a command file instead
echo "+timescale+1ns/10ps" > timescale.cf
iverilog -g2012 -c timescale.cf ccfpga_serdes_pkg.sv ccfpga_serdes.BFM.sv <design and testbench>

# Yosys, for the chip
read_slang -D SYNTHESIS <cells_bb.v> ccfpga_serdes.SYNTH.sv <design>
```

The model is not lint-clean by our RTL rules, on purpose (see [Implementation](#implementation)). Verilator users can turn lint off for it, as [`1.model/ccfpga_serdes.vlt`](1.model/ccfpga_serdes.vlt) does.

**Bring-up** is the silicon's, two ways:
- **Parameters:** `SERDES_ENABLE = 1`, `PLL_EN_ADPLL_CTRL = 1`, `PLL_CONFIG_SEL = 1` and the PLL rate: the SerDes and PLL start from reset. openCologne-PCIE's `phy_top.sv` does this.
- **Register writes:** enable the SerDes (`0x5C = 0x0001`, regfile or config file), set the PLL in the regfile, then release the TX and RX resets. openCologne's [`iclink_serdes_gm.sv`](https://github.com/chili-chips/openCologne/blob/main/7.SerDes/3.iclink-sv/1.hw/iclink_serdes_gm.sv) does this (`iclink_phy_pkg::cfg_seq()`); so does the PRBS loopback test's `2.rtl/1.phy/1.serdes-test.STANDALONE/PRBS-Loopback-Test-for-GateMate-EVK/serdes_top.sv` in openCologne-PCIE.

## Settings

Every SerDes setting is a parameter, with its name and default. The model's own settings are not: they live in the package, one value for every instance, so the parameter list stays the SerDes's.

| Setting | Default | Set by | What it does |
|---|---|---|---|
| `CDR_MODEL` | `NONE` | define | The serial line and receiver: `NONE`, `FAST` or `ACCURATE` (below) |
| `BHV_RX_WORD_PHASE_RANDOM` | `1` | define | The RX word counter starts at a random symbol, from the simulator seed, as on the silicon. `0`: it starts at 0, the comma in lane 0 |
| `BHV_PLL_LOCK_TIME_NS` | `500.0` | package | PLL reset to lock, at the next `CLK_REF_I` rise |
| `BHV_REF_CLK_MHZ` | `0.0` | package | Reference clock; `0.0`: measured at run time |
| `BHV_RX_PRESENT` | `1` | package | What receiver detection finds. Timing as the vendor model: 112 `CLK_REF_I` clocks plus the syncs |
| `BHV_CDR_KP` | `0.125` | package | `ACCURATE`: CDR loop gain |
| `BHV_CDR_LOCK_EDGES` | `32` | package | Line edges to CDR lock |
| `BHV_RX_PIPE_STAGES` | `3` | package | RX output delay, in clocks |
| `+serdes_rx_pol_lat=N` | `0` | plusarg (run time) | `RX_POLARITY_I` acts `N` RX words late, as a PHY that applies the inversion late: to test a MAC's polarity detection against it. `0`: at once (DS1001 gives no latency). `tb_rules` checks it (`make sim_rules`, `N` = 16) |
| `+serdes_pll_loop=1` | `0` | plusarg (run time) | The ADPLL loop, set by `PLL_CI` and `PLL_CP` ([spread-spectrum REFCLK](#spread-spectrum-refclk)). `0`: the PLL follows its reference at once |
| `+serdes_pll_ci=N` | `PLL_CI` | plusarg (run time) | The loop's `PLL_CI`, in place of the parameter, every instance: another value without a rebuild |
| `BHV_PLL_KI_PPM`, `BHV_PLL_KP_PPM` | `1.5`, `4.0` | package | The loop's gains per LSB of `PLL_CI` and `PLL_CP`, in ppm of DCO frequency: fitted and guessed, not from DS1001 |
| `+serdes_comma_sync_skew=N` | `1` | plusarg (run time) | `RX_MCOMMA_ALIGN_I` and `RX_PCOMMA_ALIGN_I` reach the aligner each through its own synchronizer (a port flop of `RX_CLK_I`, 2 flops of the recovered clock: 3 to 4 words). `1`: after a change, each synchronizer takes it a word late at random, on its own, so a design that drives both pins from one flop sees one enable on and the other off for a word. `0`: never late. `RX_BYTE_IS_ALIGNED_O` crosses back through 2 synchronizer flops of `RX_CLK_I` before its port flop |
| `BHV_VERBOSE` | `0` | package | Debug prints |
| `SERDES_ENABLE_DEFAULT`, `SERDES_AUTO_INIT_DEFAULT` | `0`, `0` | package | Defaults of `SERDES_ENABLE` and `SERDES_AUTO_INIT`, the two parameters the vendor model lacks: `CC_SERDES`'s reset value of `0x5C`, so a design can start the BFM as it starts the chip. `0` as the vendor model: the SerDes starts off |

Defines: `+define+CDR_MODEL=FAST` in Verilator, `-DCDR_MODEL=FAST` in Icarus. Plusargs on the run line. Edit the others in [`1.model/ccfpga_serdes_pkg.sv`](1.model/ccfpga_serdes_pkg.sv).

## Three levels of line and receiver: `CDR_MODEL`

`CDR_MODEL` picks how the serial line and the receiver are modelled, one level for every instance in a simulation. Everything else, from the fabric ports to the deserializer, is the same in all three.

| | `NONE` | `FAST` | `ACCURATE` |
|---|---|---|---|
| The line (`TX_SERIO_P/N`) | no bits: whole words travel beside the pins, through the package, at the far TX's pace. P and N only tell each RX, once at start, which TX is its peer | real bits, one event a UI | real bits, one event a UI |
| The receiver | takes the peer's word as a line would hand it over: up to the next word boundary of the alignment, the rest with the next word | an ideal sampler: bit centres on a UI grid, taken in bulk at each line edge, and after a word without one (a stuck line). An edge within UI/4 of the grid moves the grid (the CDR, at once); others, like a glitch, don't, until lock is lost | a sampler every UI, steered by a first-order CDR loop: each line edge measures the phase error against mid-UI and moves the next sample by `BHV_CDR_KP` times it |
| CDR lock | at once | `BHV_CDR_LOCK_EDGES` edges on the grid lock it, as many off it lose it | the same, edges within UI/4 |
| Latency against `ACCURATE` | +0.5 UI | +0.5 to 2.5 UI: it knows a bit only at the next edge, and 8b/10b runs are 5 bits at most | reference |
| A glitch on the pins | inverts the bits it covers | is seen as edges, as on a wire | is seen as edges |
| Speed (Verilator, `tb_modes`) | 0.016 s, fastest | 0.058 s | 0.098 s |
| Both ends must be | `NONE` | anything with a real line | anything with a real line |
| Use it for | regressions, long runs, protocol work | the line in waves, a peer that is not this model | CDR lock and tracking, frequency offset between ends |

The three agree word for word, with latencies within 4 UI of each other (`sim_modes`, below). `NONE` puts no bits on the line, so only another `NONE` receiver can take it.

## Parameters

Every port and parameter, one by one: [1.model/README.md](1.model/README.md).

The model takes all 115 `ccfpga_serdes` parameters, with their names and defaults, so any instantiation of the vendor model works unchanged, plus `SERDES_ENABLE` and `SERDES_AUTO_INIT` of `CC_SERDES`. It acts on 39. 8 more only set a register value to read back. The other 70 tune what a digital model doesn't have; it accepts them for drop-in compatibility. A value the datasheet doesn't allow (UG1001 Tables 7.12 to 7.14, DS1001 Tables 2.15 to 2.17), or one the model doesn't model, stops the simulation (`$error`, then `$fatal`). So do a bad `PLL_CFG1` or `RX_BUF_CFG` written at run time, when it takes effect. Example: `PLL_OUT_DIVSEL = 2`, n.a. in DS1001 Table 2.15.

**Modelled (39):**

| Group | Parameters | What they do in the model |
|---|---|---|
| PLL and clocks (8) | `PLL_FCNTRL`, `PLL_MAIN_DIVSEL`, `PLL_OUT_DIVSEL` | the line rate, 2 x f_ref x N1·N2·N3 / M3, and the core clock, line rate / (2 x M1 x M4): e.g. 2.5 Gb/s and 31.25 MHz from 100 MHz, with `PLL_OUT_DIVSEL` = 1 (M3 = 2) and 64 bits (DS1001 Tables 2.15 to 2.17) |
| | `PLL_EN_ADPLL_CTRL` | `PLL_CFG0` bit 0 after reset: the PLL on |
| | `PLL_REF_SEL`, `PLL_REF_RTERM` | `PLL_CFG0` bits 10, 11, out on `REFCLK_SEL_O`, `REFCLK_RTERM_O` |
| | `PLL_CONFIG_SEL` | `PLL_CFG0` bit 1: 1, the line rate from `PLL_CFG1`; 0, fixed from `PLL_OUT_DIVSEL` |
| | `PLL_REF_BYPASS` | `PLL_CFG0` bit 9: `PLL_CLK_O` straight from the reference |
| Datapath (2) | `RX_DATAPATH_SEL`, `TX_DATAPATH_SEL` | 16, 32 or 64 bits a word; `TX_DATAPATH_SEL[1]` is M4 = 2 |
| Resets (10) | `RX_PMA_RESET_TIME`, `RX_EQA_RESET_TIME`, `RX_CDR_RESET_TIME`, `RX_PCS_RESET_TIME`, `RX_BUF_RESET_TIME`, `TX_PMA_RESET_TIME`, `TX_PCS_RESET_TIME` | the TX and RX reset sequences, in timer ticks |
| | `RX_RESET_TIMER_PRESC` | the RX timers tick every 2N + 1 clocks, as the vendor model (DS1001 Table 2.40 gives no formula) |
| | `RX_WAIT_CDR_LOCK` | RX reset done waits for the CDR lock |
| | `RX_RESETDONE_GATE` | 1: RX reset done stays low |
| CDR (1) | `RX_CDR_FORCE_LOCK` | the CDR reports lock at once |
| Comma alignment (5) | `ALIGN_MCOMMA_VALUE`, `ALIGN_PCOMMA_VALUE`, `ALIGN_COMMA_ENABLE` | the comma patterns, 10 bits in line order, and the bits compared |
| | `ALIGN_COMMA_WORD` | where an aligned comma lands: any lane, an even lane, lane 0 or 4. `RX_ALIGN_COMMA_WORD` on `CC_SERDES` |
| | `RX_SLIDE_MODE` | `RX_SLIDE_I`: off, one bit, one byte |
| RX buffer (8) | `RX_BUF_BYPASS` | no RX buffer: one write stage |
| | `RX_CLKCOR_USE`, `RX_CLKCOR_MIN_LAT`, `RX_CLKCOR_MAX_LAT`, `RX_CLKCOR_SEQ_1_0` to `_1_3` | clock correction: the sequence, and the fill levels that insert and remove it ([below](#rx-buffer-and-clock-correction)) |
| TX buffer (1) | `TX_BUFFER_ADDR_WIDTH` | must stay 5: the TX buffer is 32 words |
| Loopback (1) | `TX_PMA_LOOPBACK` | TX to RX inside the PMA, as `LOOPBACK_I` |
| Electrical idle (2) | `RX_EI_BIAS`, `RX_EI_BW_SEL` | `RX_EI_EN_O`: 0 turns the detector off; idle for `RX_EI_BW_SEL` reference clocks (1 to 8), as DS1001 Table 2.43 |
| SerDes enable (1) | `SERDES_ENABLE` | `0x5C` bit 0 after reset: the SerDes on |

**Read back only (8):** `PLL_SET_OP_LOCK`, `PLL_ENFORCE_LOCK`, `PLL_DISABLE_LOCK`, `PLL_LOCK_WINDOW`, `PLL_FAST_LOCK`, `PLL_SYNC_BYPASS`, `PLL_PFD_SELECT` set their bits of `PLL_CFG0`, which reads back as written; the PLL ignores them. `SERDES_AUTO_INIT` sets `0x5C` bit 1, read back only.

**Accepted for compatibility (70):** analog and calibration, which a digital model doesn't have. The model has none of their registers: a read gives 0 and a `$warning` (once per address).

| Group | Parameters |
|---|---|
| RX front end, termination, equaliser (21) | `RX_CALIB_OVR`, `RX_CALIB_VAL`, `RX_RTERM_VCMSEL`, `RX_RTERM_PD`, `RX_EQA_CKP_HF`, `RX_EQA_CKP_LF`, `RX_EQA_CONFIG`, `RX_EQA_CKP_OFFSET`, `RX_EN_EQA`, `RX_EQA_LOCK_CFG`, `RX_TH_MON1_OVR`, `RX_TH_MON2_OVR`, `RX_TAPW_OVR`, `RX_AFE_OFFSET_OVR`, `RX_TH_MON1`, `RX_TH_MON2`, `RX_TAPW`, `RX_AFE_OFFSET`, `RX_AFE_VCMSEL`, `RX_AFE_GAIN`, `RX_AFE_PEAK` |
| CDR loop (6) | `RX_CDR_CKP` (the model's own: `BHV_CDR_KP`), `RX_CDR_CKI`, `RX_CDR_LOCK_CFG` (the model's own: `BHV_CDR_LOCK_EDGES`), `RX_CDR_SET_ACC_CONFIG`, `RX_CDR_FREQ_ACC`, `RX_CDR_PHASE_ACC` |
| Eye monitor, debug (5) | `RX_EYE_MEAS_CFG`, `RX_MON_PH_OFFSET`, `RX_DBG_SRAM_DELAY`, `RX_DBG_SEL`, `RX_DBG_MODE` |
| TX driver (16) | `TX_SEL_PRE`, `TX_SEL_POST`, `TX_TAIL_CASCODE`, `TX_BRANCH_EN_PRE`, `TX_BRANCH_EN_MAIN`, `TX_BRANCH_EN_POST`, `TX_DC_ENABLE`, `TX_AMP`, `TX_DC_OFFSET`, `TX_CM_RAISE`, `TX_CM_THRESHOLD_0`, `TX_CM_THRESHOLD_1`, `TX_CALIB_OVR`, `TX_CALIB_VAL`, `TX_CM_REG_EN`, `TX_CM_REG_KI` |
| PLL loop, calibration (22) | `PLL_CI`, `PLL_CP` (only with `+serdes_pll_loop=1`: [the ADPLL loop](#spread-spectrum-refclk)), `PLL_AO`, `PLL_SCAP`, `PLL_SCAP_AUTO_CAL`, `PLL_FILTER_SHIFT`, `PLL_SAR_LIMIT`, `PLL_FT`, `PLL_OPEN_LOOP`, `PLL_BISC_MODE`, `PLL_BISC_TIMER_MAX`, `PLL_BISC_CP_MIN`, `PLL_BISC_CP_MAX`, `PLL_BISC_CP_START`, `PLL_BISC_OPT_DET_IND`, `PLL_BISC_PFD_SEL`, `PLL_BISC_DLY_DIR`, `PLL_BISC_CAL_SIGN`, `PLL_BISC_CAL_AUTO`, `PLL_BISC_DLY_PFD_MON_REF`, `PLL_BISC_DLY_PFD_MON_DIV`, `PLL_BISC_COR_DLY` |

## Features

- **Register and config file:** the address map (`0x00` to `0x42` RX/TX, `0x50` to `0x5B` PLL, `0x5C` SerDes config), masked writes, the `regfile_rdy_o` handshake. A register the model has not reads 0, and an access gives a `$warning` (once per address): code that polls a status bit for 1 waits forever. The only status register is `PLL_CFG5`: bit 0 reads the PLL lock.
- **PLL:** the line rate from `PLL_FCNTRL`, `PLL_MAIN_DIVSEL` and `PLL_OUT_DIVSEL`, from the measured reference; the core clock for the datapath width. On an absolute time grid, so rates off the time grid don't drift (tested: 3 Gb/s for 5 ms). Optional ADPLL loop for a spread-spectrum REFCLK ([below](#spread-spectrum-refclk)).
- **TX:** 8b/10b with running disparity, `tx_char_dispmode` / `dispval` forcing, per-byte bypass, the TX buffer (32 words; `TX_BUFFER_ADDR_WIDTH` must stay 5) with its errors, serializer, electrical idle, polarity, PRBS7/15/23/31 with error injection (each rising edge of `TX_PRBS_FORCE_ERR_I` makes one bit wrong, which the checker counts as 3), and DS1001's square waves on TX codes 110 and 111. PRBS23 and 31 are the vendor model's; DS1001 lists PRBS7 and 15.
- **RX:** the receiver by [`CDR_MODEL`](#three-levels-of-line-and-receiver-cdr_model), deserializer, comma detection, byte and word alignment by `ALIGN_MCOMMA_VALUE`, `ALIGN_PCOMMA_VALUE`, `ALIGN_COMMA_ENABLE` and `ALIGN_COMMA_WORD` (= `RX_ALIGN_COMMA_WORD` of `CC_SERDES`), bit slide, polarity, 8b/10b decode with `not_in_table` and `disp_err`, the RX buffer with clock correction (below), PRBS checker. While comma alignment is on, a comma off the word boundary realigns (DS1001 Table 2.50).
- **Reset sequencers,** TX and RX, with the PMA/PCS/CDR/EQA/BUF reset timers.
- **Receiver detection, electrical-idle detection, PCS and PMA loopback.** Electrical idle is P = N for 20 UI ([line values](#line-values)), like an envelope detector; 8b/10b has an edge at least every 5 UI, so live traffic never looks idle. In `NONE` one TX can feed any number of receivers.

### Line values

The receiver looks only at whether P and N differ, so the line is the same on Verilator and Icarus: no X or Z.

| Pins | Value | Means | Port or parameter |
|---|---|---|---|
| P ≠ N | P = the bit, N = its inverse (each XOR the polarity) | a data bit | `TX_POLARITY_I`, `RX_POLARITY_I` |
| P = N | 0 and 0 | TX electrical idle | `TX_ELEC_IDLE_I` |
| | 1 and 1 | TX power down | `TX_POWERDOWN_N_I` low |
| P = N for 20 UI | either of the above | RX electrical idle seen: the receiver stops, as on a lost signal; `RX_EI_EN_O` after `RX_EI_BW_SEL` reference clocks | `RX_EI_BIAS`, `RX_EN_EI_DETECTOR_I` |
| | `CDR_MODEL = NONE`: no word for 200 UI | the same, with no bits on the pins | |
| comma | `ALIGN_PCOMMA_VALUE`, `ALIGN_MCOMMA_VALUE` (K28.5 by default) | byte alignment: locks after 16 commas | `ALIGN_COMMA_ENABLE`, `ALIGN_COMMA_WORD` |

An X or Z another model drives reads as 0 on the RX pads.

### Not modelled

None of it is visible at the fabric interface: analog and PMA internals (driver taps and emphasis, termination calibration, AFE gain and peaking, equaliser adaptation, eye monitor), ADPLL internals (DCO tuning, calibration: the PLL locks after `BHV_PLL_LOCK_TIME_NS`; its loop only as a sketch, with `+serdes_pll_loop=1`), scan and debug capture. Signal integrity, jitter tolerance and equalisation belong to board measurement, not to a digital model.

### Where DS1001 is silent

Where the datasheet says nothing, the model picks a behaviour at its ports, to check on silicon. [`3.sim-regression/tb_rules.sv`](3.sim-regression/tb_rules.sv) checks it: 57 checks at 64 bits, each a PASS or FAIL line. The main ones:

- **Comma alignment** locks after 16 aligned commas. Once locked, a comma in another lane is not corrected, while a comma off the symbol boundary still realigns. `RX_BYTE_REALIGN_O` is a pulse.
- **16 and 32-bit TX:** the line takes the quarters (halves) of `TX_DATA_I` in turn.
- **Running disparity** starts at RD+.
- **Register file:** `REGFILE_RDY_O` after 3 clocks (no register), 5 (a config register) or 16 (PLL status); a write that comes while the file is busy is lost. The vendor model and the chip take longer for some status registers (DS1001 2.5.7: up to about 32 clocks; the vendor model: 37 for `0x07` and `0x0C`, 11 for `0x5A`), so wait for `REGFILE_RDY_O`, never a fixed count. DS1001 2.5.7's access rules give a `$warning`: a request (`EN`, `WE`, `ADDR`, for a write `DI` and `MASK`) held under 4 clocks, a request under 16 clocks after the last. The BFM takes the request at the rise of `REGFILE_EN_I` all the same, as the vendor model. It does not model that fabric access is off after an SPI configuration until `CC_CFG_CTRL` turns it on (DS1001 2.5.7).
- **Resets:** each reset input reruns its stage and the later ones; done comes 12 to 28 clocks after.
- **TX buffer:** `TX_BUF_ERR_O` is sticky until `TX_PCS_RESET_I`; with `TX_CLK_I` stopped, zero symbols go out and no error is flagged.
- **PLL:** `PLL_CONFIG_SEL` = 0 ignores `PLL_CFG1`; `PLL_REF_BYPASS` puts the reference on `PLL_CLK_O`. With the PLL on, a write drops any change to `PLL_CFG0[9:1]` or `PLL_CFG1`, and the model gives a `$warning`: set them with bit 0 = 0, then turn the PLL on. Our own IC Link bring-up fell into this one.

Rules taken straight from DS1001 are tagged `DS`: `RX_EI_EN_O` at the default `RX_EI_BW_SEL`.

### RX buffer and clock correction

DS1001 (Tables 2.56, 2.57) gives the rule: below `RX_CLKCOR_MIN_LAT` the buffer repeats incoming clock-correction sequences, above `RX_CLKCOR_MAX_LAT` it removes them. The sequence is 4 symbols (`RX_CLKCOR_SEQ_1_0..3`), `RX_BUF_ERR_O` flags overflow and underflow, and `RX_CLKCOR_USE = 0` uses the buffer for phase only. It doesn't give the depth, how a sequence is matched, or what an insertion repeats. The model fills these in as below: to check on silicon.

| | Model behaviour |
|---|---|
| Unit | The buffer holds whole datapath words (16, 32 or 64 bits), 64 of them. `MIN_LAT` / `MAX_LAT` count words. |
| Sequence | 4 symbols, each `{comma, K, byte}` as decoded (`RX_CLKCOR_SEQ_1_0..3`, default `10'h1F7`: K23.7). The whole word must match: a 64-bit word holds the sequence twice. Lanes outside the datapath width always match; disparity and table errors take no part. |
| Remove | Occupancy above `MAX_LAT`: of two matching words in a row, the second is not written. |
| Insert | Occupancy below `MIN_LAT` - 1: the read stalls on a matching word, and the output repeats the word **before** it. |
| Off (`RX_CLKCOR_USE = 0`) | Phase only, limits fixed at 4 and 60. |
| Error | `RX_BUF_ERR_O` for occupancy below 3 or above 60, until `RX_BUF_RESET_I`. The model also prints it once, overflow or underflow, so a design that leaves the flag open still shows the slip. |

If the silicon works the same, three things follow for a protocol:

1. A single sequence word is never removed. It takes two in a row.
2. An insertion repeats the previous word. It is safe only when that word is harmless to repeat: another sequence word, or idle.
3. The sequence must sit aligned in the datapath word.

PCIe's SKP ordered set meets none of these, so a PCIe endpoint should keep `RX_CLKCOR_USE = 0` and run from the host's REFCLK. Where the host's REFCLK is not available (separate reference clocks, SRNS), the RX data goes on the recovered clock and the SKP clock compensation into the fabric: an elastic buffer that adds or drops SKP symbols ([across a frequency offset](#verification)). How openCologne's 7.SerDes uses clock correction, and the PCIe details: [clock correction](https://github.com/chili-chips/openCologne/blob/main/7.SerDes/0.doc/clock-correction.md).

### Implementation

A behavioural model, not RTL: `#` delays (the serializer, sampler, CDR, clocks and PLL lock run in real time), queues and events. Processes are plain `always`, assignments blocking, in reverse pipeline order: faster to simulate, with no non-blocking update events to schedule; non-blocking only where another process samples the same clock edge: outputs to the fabric, what crosses between the RX buffer's two sides, the RX reset releases, and the RX status bits CLK_CORE_RX_I takes to the outputs. A value that decides a result has one owner process: e.g. FAST's line edges and its timeout (PLL_CLK_O) are one process, with no fork. No `#` delay on any output: a design that samples them on the same edge must do it race-free, as with any RTL. The 8b/10b codec and the PRBS are functions in the package.

## DS1001, vendor model, BFM and SYNTH: where they differ

DS1001 documents the HM; the other three are the `ccfpga_serdes` wrapper around it: the vendor model and the BFM in simulation, `1.model/ccfpga_serdes.SYNTH.sv` on the chip.

| | DS1001: the HM, `CC_SERDES` | vendor model | BFM (simulation) | SYNTH (chip) |
|---|---|---|---|---|
| Ports | 61 pins | 84: the 61, and 23 of its own | the same 84 | the same 84; the 23 unused or constant |
| Parameters | 208 (Yosys); defaults in the register map, Table 2.59 | 115: 110 of the HM's, 5 of its own | 119: + `SERDES_ENABLE`, `SERDES_AUTO_INIT`, `TX_AMP_EI`, `TX_AMP_RXDET` | the same 119, with the vendor model's defaults and widths, passed to `CC_SERDES` |

The vendor model, the BFM and SYNTH agree on every parameter default and width.

HM only, not set through the wrapper: 69 of the 208 parameters. Test mode's port overrides (`*_OVR`, 26) and their values (e.g. `RX_RESET`, `TX_POLARITY`): the vendor model has none, so 0, as `CC_SERDES`; debug, calibration and eye-measurement controls; `RX_CDR_TRANS_TH`, `SERDES_TESTMODE`. The TX driver sets for electrical idle (`*_EI`) and receiver detection (`*_RXDET`), 12 each, copy the main set (`TX_AMP` ...) in SYNTH, as the vendor model's register file does; `TX_AMP_EI` and `TX_AMP_RXDET` are wrapper parameters (default `TX_AMP`): a board that fails Detect with a lower `TX_AMP` needs them at 15.

**1. Defaults where the wrapper differs from `CC_SERDES`** (all others agree, wherever they exist)

| Parameter | DS1001 | `CC_SERDES` (Yosys) | nextpnr, unset | vendor model, BFM, SYNTH | the BFM models it |
|---|---|---|---|---|---|
| `RX_EI_BIAS` | 4 | 0 | 0 | 4 | yes: 0 is the detector off (as the vendor model) |
| `PLL_SET_OP_LOCK` | 0 | 0 | 0 | 1 | read back only |
| `RX_CDR_LOCK_CFG` | `8'hD5` | `8'hD5` | `8'hD5` | `15'h08D5` (the chip takes [7:0]) | no |
| `PLL_CI` | 3 | 3 | 3 | 1 | no |
| `PLL_CP` | 80 | 80 | 80 | 60 | no |
| `RX_CDR_CKP` | `8'hF8` | `8'hF8` | `8'hF8` | `8'hAF` | no |
| `TX_DC_ENABLE_RXDET` (HM only) | 63 | 63 | **0**: receiver detection off | 63 (`TX_DC_ENABLE`) | analog, no |

nextpnr gives a parameter Yosys did not write its own default: a direct `CC_SERDES` instance read with `read_verilog` gets `TX_DC_ENABLE_RXDET` 0, against DS1001. `read_slang` writes all 208 from `cells_bb.v`; SYNTH sets it either way.

**2. Where the BFM differs from the vendor model** (ports: none)

| | vendor model | BFM | why |
|---|---|---|---|
| `SERDES_ENABLE`, `SERDES_AUTO_INIT` | – | 0, 0 | `CC_SERDES` parameters: the BFM starts like the chip |
| SerDes enable | `0x5C` on the config port | also `SERDES_ENABLE`, and `0x5C` on the register file | as the chip |
| `RX_EI_EN_O` | idle only with X or Z on both pins; with `RX_EI_BW_SEL` 1 to 15 never high (its filter takes the output, not the samples) | idle when P = N, after `RX_EI_BW_SEL` reference clocks, as DS1001 Table 2.43 | our line has no X or Z |
| TX pins in power down (`TX_POWERDOWN_N_I` low) | Z and Z | 1 and 1 | our line has no X or Z |
| TX pins in electrical idle (`TX_ELEC_IDLE_I`) | X and X | 0 and 0 | the same |
| `TX_DETECT_RX_PRESENT_O` | always 0: its comparator fixes the line at 0.5 V, so the default `TX_CM_THRESHOLD_0/1` (14, 16) never read a far end | `BHV_RX_PRESENT` (1) | analog, not modelled; detection timing, DONE and PRESENT hold: as the vendor model |

**3. Where the wrapper (all three) differs from `CC_SERDES`**

| | wrapper | `CC_SERDES` |
|---|---|---|
| `RX_CDR_LOCK_CFG` width | 15 bits; SYNTH passes [7:0] | 8 bits |
| `RX_DBG_SEL` width | 4 bits, as DS1001 (`0x2D` [4:1]), nextpnr and prjpeppercorn; SYNTH passes [1:0] | 2 bits in Yosys `cells_bb.v`: values 4 to 15 cannot reach the chip |
| Ports | 84, lower case, some renamed (`tx_powerdown_n_i`, `tx_resetdone_o`, `rx_detect_done_o`, `clk_core_pll_o` ...) | 61, upper case (`TX_POWER_DOWN_N_I`, `TX_RESET_DONE_O`, `TX_DETECT_RX_DONE_O`, `PLL_CLK_O` ...) |
| Wrapper-only ports | 23: config port, scan, test, core resets, serial pins, reference clock | – |
| Parameter names | `ALIGN_*`, `RX_RESETDONE_GATE` | `RX_ALIGN_*`, `RX_RESET_DONE_GATE` |
| Wrapper-only parameters | `TX_BUFFER_ADDR_WIDTH`; four `RX_*_OVR` | one field, `RX_EN_EQA_EXT_VALUE` |
| HM-only parameters | SYNTH copies the main TX set into `*_EI`, `*_RXDET` | 95: `*_EI`, `*_RXDET`, `*_OVR`, debug (above) |

**Notes**

- DS1001 contradicts itself on 7 ADPLL defaults: Tables 2.18 and 2.19 give `PLL_CP` 12, `PLL_AO` 10, `PLL_SAR_LIMIT` 0, `PLL_SET_OP_LOCK` 1, `PLL_REF_RTERM` 0, `PLL_CONFIG_SEL` 1, `PLL_BISC_MODE` 0; its register map (Table 2.61) and `CC_SERDES` give 80, 0, 2, 0, 1, 0, 4.
- `RX_EN_EQA_EXT_VALUE` (DS1001 November 2026): Table 2.44 makes bits 0 and 1 reserved, bit 2 override `RX_TAPW` and `RX_TH_MON1`, bit 3 `RX_AFE_OFFSET` and `RX_TH_MON2`; its register map (Table 2.61, `0x05`, `0x06`) and the vendor model keep four separate overrides: bit 0 `RX_TH_MON1`, 1 `RX_TH_MON2`, 2 `RX_TAPW`, 3 `RX_AFE_OFFSET`. The BFM keeps the vendor model's four parameters; `RX_TH_MON1_OVR` or `RX_TH_MON2_OVR` = 1 stops the simulation (`param_check`), as the chip ignores them.
- `REGFILE_RDY_O`: DS1001 2.5.7 calls it high for one clock when an access completes (the vendor model and the BFM), and also high while the file is idle.
- DS1001 2.5.7 counts `0x0D` among the slow status registers; the vendor model answers it in 5 clocks.
- DS1001 names some ports differently from `CC_SERDES`: `CLK_CORE_O`, `CLK_CORE_TX_I`, `CLK_CORE_RX_I`, `CLK_REG_I` (for `PLL_CLK_O`, `TX_CLK_I`, `RX_CLK_I`, `REGFILE_CLK_I`), `RX_PRBS_CNT_RESET_N_I`, and `RESET_CORE_TX_N_I`, a vendor-model port with no `CC_SERDES` pin.
- PRBS codes 011 and 100: reserved in DS1001; the vendor model and the BFM give PRBS-23 and PRBS-31 there, TX and RX.
- `RX_ALIGN_COMMA_WORD`: DS1001 (November 2026) Table 2.51 gives it a width of 10 and a default of `0x3FF`; the vendor model and the BFM take 2 bits, default 0 (`ALIGN_COMMA_WORD`).
- The serial pins and the reference clock (`SER_TX_*`, `SER_RX_*`, `SER_CLK*`) are no ports of `CC_SERDES`: the chip's SerDes uses its own dedicated pads, so a design cannot name them as top-level ports. The wrapper's serial pins exist for simulation only.
- RX clock correction: DS1001 does not describe its depth, matching and insert/remove behaviour; what the model does is in [RX buffer and clock correction](#rx-buffer-and-clock-correction).

## Verification

`make sim_modes` compares each `CDR_MODEL` with `ACCURATE`: data bit-exact, and the latency of every comma within `MODES_TOL_NS` (default 1.6 ns; `make sim_modes MODES_TOL_NS=2`).

| Check | What | Where | Result |
|---|---|---|---|
| Formal | the 8b/10b codec: disparity, running disparity, comma format, injectivity, run length; exhaustive decode | [`2.formal/`](2.formal/README.md) | 6 of 6 |
| `sim_modes` | the three `CDR_MODEL`s against each other at 16, 32 and 64 bits, comma in every lane: data bit-exact, latency within 4 UI; PRBS with forced errors; 5 ms at 3 Gb/s; the random word phase; the decode table (all 1024 symbols), comma defaults, register readback, buffer errors. Then `tb_rules` | `make sim_modes` | 38 runs, 9 mode comparisons, 6 `tb_rules` runs: all pass |
| `sim_ppm` | two models across a frequency offset, `ACCURATE`: data on the recovered clock, the RX buffer on a local one (below) | same, `make sim_ppm` | 6 runs, all pass |
| `sim_ssc` | a spread-spectrum REFCLK, common clock, the ADPLL loop: `PLL_CI` 4 tracks it, 1 does not ([below](#spread-spectrum-refclk)) | same, `make sim_ssc` | 3 runs, 2 receivers each, all pass |
| `sim_icarus` | `tb_modes`, `tb_rules`, `tb_ppm` and `tb_ssc` in Icarus, each `CDR_MODEL`: keeps the model Icarus-clean | same, `make sim_icarus` | 15 + 6 + 2 + 1 runs, all pass |
| PIPE test | openCologne-PCIE's PHY test, PIPE 64 | openCologne-PCIE, `run-phy.sh pipe64` | pass, 101 checks |

**At 16 and 32 bits, the built-in 8b/10b encoder is not self-sufficient.** On its own it puts wrong disparity on the line; the fabric has to encode, or fix the disparity.

| 8b/10b in the SerDes | Data and K | `RX_DISP_ERR_O` set |
|---|---|---|
| 64 bits | right | 0 symbols |
| 32 bits | right | 80 to 92 of 800 |
| 16 bits | right | 84 of 400 |

- **Why:** the encoder chains the running disparity lane 0 to 7 in each word, but at 16 and 32 bits the line takes the quarters / halves of the words in turn (DS1001 2.5.5.1). So a lane sent, past the first quarter / half, takes its disparity from a lane of the same word that is not sent. At 64 bits every lane is sent, in chain order.
- **Data dependent:** with the word in every quarter / half, a copy is right only if the copies before it leave the disparity as it was. 80 or 92 at 32 bits: which half goes out first. As modelled; on silicon it is not checked.
- **Workarounds:** encode in the fabric (done here, 0 errors). Untested: keep the 8b/10b in the SerDes, track the disparity in the fabric and force it per lane with `TX_CHAR_DISPMODE_I` / `TX_CHAR_DISPVAL_I`.

IC Link and PCIe PIPE 64 use 64 bits only, so neither is affected.

**A line without edges.** `FAST` takes bits at line edges. A peer whose TX is in reset can hold the line still for a word or more; a watchdog then takes the bits, as `ACCURATE`'s sampler does, so the recovered clock runs on and the RX buffer doesn't underflow.

**Across a frequency offset** (`make sim_ppm`, [`3.sim-regression/tb_ppm.sv`](3.sim-regression/tb_ppm.sv)): two models, A's TX to B's RX, each on its own reference, `ACCURATE`, clock correction off. On B's recovered clock (`RX_CLK_O`) every byte arrives; on B's own PLL clock the phase-only RX buffer drifts and gives way. Results (Verilator, 2026-11-23):

| Offset (B against A) | B's fabric clock | Result |
|---|---|---|
| +300, -300, -90, +600 ppm | recovered | 400 us, 100 k bytes, 0 wrong, no buffer error, no realignment |
| -1000 ppm (B faster) | own PLL | `RX_BUF_ERR_O` 42.7 us after lock: underflow |
| +1000 ppm (B slower) | own PLL | `RX_BUF_ERR_O` 1815 us after lock: overflow |
| -90 ppm | own PLL | `RX_BUF_ERR_O` 377 us after lock |

The buffer starts about one word above its underflow limit, so a faster local clock fails first (the start fill is the model's, to check on silicon). A PCIe endpoint with separate reference clocks must take its RX data on the recovered clock and do the SKP clock compensation in the fabric (above).

### Spread-spectrum REFCLK

PCIe reference clocks often spread their spectrum (SSC): down to -5000 ppm, at 30 to 33 kHz (PCIe 2.1 base spec 4.3.7.1). In a common-clock system both link ends see it, so each PLL must track it. On a board, the SerDes PLL with `PLL_CI` 1 did not: 1,025 link errors in 31 minutes, with replays and retrains. `PLL_CI` 4 ran clean ([openCologne-PCIE #82](https://github.com/chili-chips/openCologne-PCIE/issues/82)).

- **`1.model/ssc_refclk.sv`:** a reference clock for test benches. `SSC_PPM` (0: off), `SSC_KHZ`, `SSC_PROFILE` (triangle or sine), `OFFSET_PPM`; at run time `+ssc_ppm=`, `+ssc_khz=`, `+ssc_profile=`. Not in `bfm.filelist`: a bench adds it.
- **`+serdes_pll_loop=1`:** the ADPLL loop. Off (the default), the PLL follows its reference at once: SSC moves both ends together, and nothing fails. On: a bang-bang phase-frequency detector at each `CLK_REF_I` rise, then a PI filter. The integral steps `PLL_CI` x `BHV_PLL_KI_PPM` a reference clock, so it follows a frequency ramp up to that. A 5000 ppm triangle at 31.5 kHz ramps 3.15 ppm a clock at 100 MHz.
- **Assumptions:** DS1001 names the coefficients, not their scale. `BHV_PLL_KI_PPM` = 1.5 is fitted to #82: any value from 0.8 to 3.1 makes CI 1 fail and CI 4 track; 1.5 leaves a factor 2 each way. So the model says nothing about CI 2 and 3. `BHV_PLL_KP_PPM` = 4 is a guess. Lock loss, `PLL_FILTER_SHIFT` and BISC are not modelled.

**`make sim_ssc`** ([`3.sim-regression/tb_ssc.sv`](3.sim-regression/tb_ssc.sv)): one `ssc_refclk` for all, `ACCURATE`. A sends at 2.5 Gb/s; two receivers, `PLL_CI` 1 and 4 (`PLL_CP` 80), take it on their own PLL clocks, as openCologne-PCIE does. A run fails on a wrong byte, a buffer error, a realignment, or a PLL cycle slip (the phase error past a whole reference period). Results (Verilator, 200 us):

| REFCLK | PLL | `PLL_CI` 1 | `PLL_CI` 4 |
|---|---|---|---|
| plain | loop | pass, phase within 0.01 ns | pass, within 0.01 ns |
| SSC 5000 ppm, 31.5 kHz | ideal | pass | pass |
| SSC 5000 ppm, 31.5 kHz | loop | 13 cycle slips, phase -21 to +30 ns (up to 75 UI): fails, as on the board | pass, within 0.01 ns |

**What it shows:** with too little integral gain the PLL falls behind the SSC ramp, and its phase swings by several reference periods against REFCLK, and so against the link partner. Both ends' elastic buffers must take that swing. The BFM's RX buffer has 1 word of slack below its start fill and 56 above, so here the data still arrives; on the board it did not. With CI 4 the PLL stays within 0.01 ns. To use it: drive both link ends from one `ssc_refclk`, run with `+ssc_ppm=5000 +serdes_pll_loop=1`.

### Speed

Wall clock on one PC, best of 3. PIPE 64: the openCologne-PCIE PHY test, about 280 µs simulated. `tb_modes`: the model looped back, 64 bits.

| Model | Icarus, PIPE 64 | Icarus, `tb_modes` | Verilator, `tb_modes` |
|---|---|---|---|
| this model, `NONE` | 4.5 s | 0.71 s | 0.016 s |
| this model, `FAST` | 8.9 s | 1.22 s | 0.058 s |
| this model, `ACCURATE` | 8.5 s | 1.19 s | 0.098 s |

Verilator is 12 to 44 times faster than Icarus. In Icarus, `FAST` and `ACCURATE` cost about the same, since `FAST` still follows every line edge; in Verilator, `ACCURATE` costs 1.7 times `FAST`. `NONE` skips the serial line and is the fastest.

## Where it is used

| Project | Flow |
|---|---|
| [openCologne](https://github.com/chili-chips/openCologne) | [7.SerDes](https://github.com/chili-chips/openCologne/blob/main/7.SerDes/3.iclink-sv/2.sim/README.md): the IC Link PHY, one-way and two-way; the board top with the FIFO pump; `sim_link_ppm`, two boards 200 ppm apart kept in step by the RX buffer's clock correction (`MIN_LAT` 8, `MAX_LAT` 12, K23.7 bursts) |
| [openCologne-PCIE](https://github.com/chili-chips/openCologne-PCIE) | `2.rtl/1.phy/3.sim` (`run-phy.sh pipe64`): the PIPE test; `2.rtl/4.dll/sim`: DLL, MAC/LTSSM, PIPE and this SerDes, two link partners |
| [pci_eerie, GateMate port](https://github.com/goran-mahovlic/pci_eerie/tree/gatemate-w8/gatemate) (Goran Mahovlić, Intergalaktik) | the Endpoint on this SerDes against the [openPCIE_BFM](https://github.com/chili-chips/openPCIE_BFM) RC model on the serial line: 64-bit PIPE at Gen1, 128-bit at Gen2, the speed change from 2.5 to 5.0 GT/s; 59 rules, 0 violations, before its first link on the ULX5M-M2 board ([post, 2026-11-19](https://lnkd.in/p/gkBUxmdS)) |

## License

BSD-3-Clause, Chili.CHIPS. `CC_SERDES`, GateMate and DS1001 are CologneChip's; the logos are their owners' ([top README](../README.md#license)).

--------------------
#### End of Document
