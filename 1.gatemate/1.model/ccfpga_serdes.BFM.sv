// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause

//==========================================================================
// openSERDES_BFM * open-source SerDes BFM
//--------------------------------------------------------------------------
//                   Copyright (C) 2026 Chili.CHIPS
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1. Redistributions of source code must retain the above copyright
// notice, this list of conditions and the following disclaimer.
//
// 2. Redistributions in binary form must reproduce the above copyright
// notice, this list of conditions and the following disclaimer in the
// documentation and/or other materials provided with the distribution.
//
// 3. Neither the name of the copyright holder nor the names of its
// contributors may be used to endorse or promote products derived
// from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS
// IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
// TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A
// PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
// HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
//              https://opensource.org/license/bsd-3-clause
//--------------------------------------------------------------------------
// Description:
//   The SerDes BFM: an open-source behavioural model of the GateMate SerDes
//   hard macro, for simulation. Module name, ports, parameters and defaults
//   are those of the Cologne Chip simulation model, so it is a drop-in
//   replacement. For the chip, ccfpga_serdes.SYNTH.sv puts CC_SERDES behind
//   the same ports and parameters: the file list picks one. Developed in
//   openCologne, then ported to openCologne-PCIE. What is modelled, and
//   how: README.md, next to this file.
//
//   It takes 117 parameters: the vendor model's 115, plus SERDES_ENABLE and
//   SERDES_AUTO_INIT of CC_SERDES (defaults and why: ccfpga_serdes_pkg).
//   It acts on 39:
//   resets, comma alignment and slide, RX buffer and clock correction,
//   datapath widths, loopback, PLL rates and lock, the TX buffer,
//   electrical idle, the SerDes enable. 8 more only set a register value to
//   read back (PLL_CFG0, SERDES_CFG). The other 70 tune what a digital model doesn't have:
//   analog front end, equaliser, TX driver, CDR and PLL loops and their
//   calibration, eye monitor, debug. A value the datasheet doesn't allow,
//   or the BFM doesn't model, stops the simulation (param_check), and so
//   does a bad PLL_CFG1 or RX_BUF_CFG written at run time, when it applies.
//   PLL_CI and PLL_CP set the ADPLL loop, which is off unless
//   +serdes_pll_loop=1 (a spread-spectrum REFCLK: ssc_refclk.sv);
//   +serdes_pll_ci=N overrides PLL_CI there, without a rebuild.
//   ALIGN_COMMA_WORD is RX_ALIGN_COMMA_WORD of CC_SERDES; the other names
//   are the same.
//
//   Where DS1001 is silent, the BFM picks a behaviour at its ports: comma
//   alignment (16 commas), lane rotation at 16/32 bits, the reset stages,
//   regfile latency and the writes it drops, PRBS counts. Rules taken
//   straight from DS1001 are tagged DS (RX_EI_EN_O). The regfile access
//   rules of DS1001 2.5.7 (a request held 4 clocks, 16 clocks between
//   accesses) give a $warning. tb_rules checks them.
//
//   Pin timing: each input pin is checked against the clock that samples it
//   in the macro (TX_CLK_I, RX_CLK_I, REGFILE_CLK_I). A change near a rising
//   edge, but not in the edge's time step, is a signal of another clock: a
//   clock domain crossing at the pin. It gives a $warning and counts in
//   pin_timing_errors; +pin_timing=0 turns the check off.
//
//   The line: idle (electrical idle) is P = N for 20 UI; TX_ELEC_IDLE_I
//   drives 0 on both pins, power down 1, on every simulator. Idle stops
//   the receiver, as a lost signal would; RX_EN_EI_DETECTOR_I gates
//   RX_EI_EN_O only. CDR_MODEL = NONE carries no bits on the pins
//   (ccfpga_serdes_pkg), so its latency leaves out any wire delay the
//   testbench puts on them. NONE BFMs tell each other who they are in the
//   first 10 ns (enumeration).
//
//   A behavioural model, not RTL: # delays (the serializer, sampler, CDR,
//   clocks and PLL lock run in real time), queues and events; processes
//   are plain always, no always_ff/always_comb. Assignments are blocking,
//   in reverse pipeline order. Non-blocking only where another process
//   samples the same clock edge: outputs to the fabric, and what crosses
//   between the RX buffer's two sides. The 8b/10b codec and the PRBS are
//   ccfpga_serdes_pkg.
//
//   No `timescale: the simulator command line sets it (1ns/10ps). Times are
//   kept in ns at any time unit: delays are time literals (x * 1ns), and
//   now_ns() reads the time.
//==========================================================================

module ccfpga_serdes
  import ccfpga_serdes_pkg::*;
#(
    parameter int TX_BUFFER_ADDR_WIDTH = 5,                                    // TX buffer, 2^N words deep: must be 5

    parameter int          RX_WAIT_CDR_LOCK         = 1,                       // RX reset done waits for the CDR lock
    parameter int          RX_RESETDONE_GATE        = 0,                       // 1: RX reset done stays low
    parameter logic [ 4:0] RX_RESET_TIMER_PRESC     = 0,                       // RX reset timers: a tick is 2N + 1 clocks
    parameter logic [ 4:0] RX_PMA_RESET_TIME        = 3,                       // RX reset sequence: PMA, timer ticks
    parameter logic [ 4:0] RX_EQA_RESET_TIME        = 3,                       // ... equaliser
    parameter logic [ 4:0] RX_CDR_RESET_TIME        = 3,                       // ... CDR
    parameter logic [ 4:0] RX_PCS_RESET_TIME        = 3,                       // ... PCS
    parameter logic [ 4:0] RX_BUF_RESET_TIME        = 3,                       // ... RX buffer
    parameter int          RX_CALIB_OVR             = 0,                       // RX termination calibration override: analog, not modelled
    parameter logic [ 3:0] RX_CALIB_VAL             = 0,                       // ... its value: analog, not modelled
    parameter logic [ 2:0] RX_RTERM_VCMSEL          = 4,                       // RX termination common mode: analog, not modelled
    parameter int          RX_RTERM_PD              = 0,                       // RX termination power down: analog, not modelled
    parameter logic [ 7:0] RX_EQA_CKP_HF            = 8'b101_00011,            // RX equaliser adaptation: analog, not modelled
    parameter logic [ 7:0] RX_EQA_CKP_LF            = 8'b101_00011,            // ... analog, not modelled
    parameter logic [15:0] RX_EQA_CONFIG            = 16'h01C0,                // ... analog, not modelled
    parameter logic [ 7:0] RX_EQA_CKP_OFFSET        = 8'b000_00001,            // ... analog, not modelled
    parameter int          RX_EN_EQA                = 0,                       // RX equaliser adaptation on: analog, not modelled
    parameter logic [ 3:0] RX_EQA_LOCK_CFG          = 0,                       // ... its lock detector: analog, not modelled
    parameter int          RX_TH_MON1_OVR           = 0,                       // reserved (DS1001 Table 2.44): 0; RX_TAPW_OVR covers it
    parameter int          RX_TH_MON2_OVR           = 0,                       // reserved: 0; RX_AFE_OFFSET_OVR covers it
    parameter int          RX_TAPW_OVR              = 0,                       // override of RX_TAPW and RX_TH_MON1: analog, not modelled
    parameter int          RX_AFE_OFFSET_OVR        = 0,                       // override of RX_AFE_OFFSET and RX_TH_MON2: analog, not modelled
    parameter logic [ 4:0] RX_TH_MON1               = 8,                       // RX monitor threshold 1: analog, not modelled
    parameter logic [ 4:0] RX_TH_MON2               = 8,                       // RX monitor threshold 2: analog, not modelled
    parameter logic [ 4:0] RX_TAPW                  = 8,                       // RX equaliser tap weight: analog, not modelled
    parameter logic [ 4:0] RX_AFE_OFFSET            = 8,                       // RX front end: offset, analog, not modelled
    parameter logic [ 2:0] RX_AFE_VCMSEL            = 4,                       // ... common mode, analog, not modelled
    parameter logic [ 3:0] RX_AFE_GAIN              = 8,                       // ... gain, analog, not modelled
    parameter logic [ 4:0] RX_AFE_PEAK              = 16,                      // ... peaking, analog, not modelled
    parameter logic [ 7:0] RX_CDR_CKP               = {3'b101, 5'b01111},      // CDR loop gains: not modelled (BHV_CDR_KP)
    parameter logic [ 7:0] RX_CDR_CKI               = {3'b000, 5'b00000},      // ... not modelled
    parameter logic [14:0] RX_CDR_LOCK_CFG          = 15'b000_1000_1101_0101,  // CDR lock detector: not modelled (BHV_CDR_LOCK_EDGES)
    parameter logic [ 1:0] RX_CDR_SET_ACC_CONFIG    = 2'b00,                   // CDR accumulator presets: not modelled
    parameter int          RX_CDR_FORCE_LOCK        = 0,                       // 1: the CDR reports lock at once
    parameter logic [14:0] RX_CDR_FREQ_ACC          = 15'h0,                   // CDR accumulator preset: not modelled
    parameter logic [15:0] RX_CDR_PHASE_ACC         = 16'h0,                   // ... not modelled
    parameter logic [ 9:0] ALIGN_MCOMMA_VALUE       = 10'b1010000011,          // minus comma, 10 bits in line order
    parameter logic [ 9:0] ALIGN_PCOMMA_VALUE       = 10'b0101111100,          // plus comma
    parameter logic [ 9:0] ALIGN_COMMA_ENABLE       = 10'b1111111111,          // comma bits compared
    parameter logic [ 1:0] ALIGN_COMMA_WORD         = 2'b00,                   // comma lane: 00 any, 01 even, 1x 0 or 4
    parameter logic [ 1:0] RX_SLIDE_MODE            = 0,                       // RX_SLIDE_I: 0 off, 1 a bit, 2 a symbol, 3 both
    parameter logic [14:0] RX_EYE_MEAS_CFG          = 0,                       // eye monitor: not modelled
    parameter logic [ 5:0] RX_MON_PH_OFFSET         = 0,                       // ... not modelled
    parameter logic [ 3:0] RX_EI_BIAS               = 4,                       // electrical-idle detector: 0 off
    parameter logic [ 3:0] RX_EI_BW_SEL             = 4,                       // ... its filter: reference clocks, 0 to 8
    parameter int          RX_BUF_BYPASS            = 0,                       // 1: no RX elastic buffer
    parameter int          RX_CLKCOR_USE            = 0,                       // 1: clock correction on
    parameter logic [ 9:0] RX_CLKCOR_SEQ_1_0        = 10'b0111110111,          // clock-correction sequence, symbol 0
    parameter logic [ 9:0] RX_CLKCOR_SEQ_1_1        = 10'b0111110111,          // ... symbol 1
    parameter logic [ 9:0] RX_CLKCOR_SEQ_1_2        = 10'b0111110111,          // ... symbol 2
    parameter logic [ 9:0] RX_CLKCOR_SEQ_1_3        = 10'b0111110111,          // ... symbol 3
    parameter logic [ 5:0] RX_CLKCOR_MIN_LAT        = 32,                      // RX buffer fill: reads start here; a sequence goes in below it - 1
    parameter logic [ 5:0] RX_CLKCOR_MAX_LAT        = 39,                      // ... and one comes out above it
    parameter logic [ 1:0] RX_DATAPATH_SEL          = 3,                       // RX word: 0 16, 1 32, 2 or 3 64 bits
    parameter logic [ 5:0] RX_DBG_SRAM_DELAY        = 6'b00_01_01,             // RX debug: not modelled
    parameter logic [ 3:0] RX_DBG_SEL               = 0,                       // ... not modelled
    parameter int          RX_DBG_MODE              = 0,                       // ... not modelled
    parameter logic [ 4:0] TX_SEL_PRE               = 0,                       // TX driver, de-emphasis: analog, not modelled
    parameter logic [ 4:0] TX_SEL_POST              = 0,                       // ... analog, not modelled
    parameter logic [ 2:0] TX_TAIL_CASCODE          = 3'b100,                  // TX driver: analog, not modelled
    parameter logic [ 4:0] TX_BRANCH_EN_PRE         = 0,                       // TX driver branches: analog, not modelled
    parameter logic [ 5:0] TX_BRANCH_EN_MAIN        = 6'b111111,               // ... analog, not modelled
    parameter logic [ 4:0] TX_BRANCH_EN_POST        = 0,                       // ... analog, not modelled
    parameter logic [ 6:0] TX_DC_ENABLE             = 63,                      // TX driver: analog, not modelled
    parameter logic [ 4:0] TX_AMP                   = 15,                      // TX swing: analog, not modelled
    parameter logic [ 4:0] TX_AMP_EI                = TX_AMP,                  // ... in electrical idle: analog, not modelled
    parameter logic [ 4:0] TX_AMP_RXDET             = TX_AMP,                  // ... in receiver detection: analog, not modelled
    parameter logic [ 4:0] TX_DC_OFFSET             = 0,                       // TX driver: analog, not modelled
    parameter logic [ 4:0] TX_CM_RAISE              = 0,                       // TX common mode: analog, not modelled
    parameter logic [ 4:0] TX_CM_THRESHOLD_0        = 14,                      // ... analog, not modelled
    parameter logic [ 4:0] TX_CM_THRESHOLD_1        = 16,                      // ... analog, not modelled
    parameter int          TX_CALIB_OVR             = 0,                       // TX termination calibration override: analog, not modelled
    parameter logic [ 3:0] TX_CALIB_VAL             = 0,                       // ... its value: analog, not modelled
    parameter int          TX_CM_REG_EN             = 1,                       // TX common-mode regulator: analog, not modelled
    parameter logic [ 7:0] TX_CM_REG_KI             = 8'h80,                   // ... analog, not modelled
    parameter logic [ 4:0] TX_PMA_RESET_TIME        = 3,                       // TX reset sequence: PMA, timer ticks
    parameter logic [ 4:0] TX_PCS_RESET_TIME        = 3,                       // ... PCS
    parameter int          TX_PMA_LOOPBACK          = 0,                       // LOOPBACK_I = 010 loops only with this != 0
    parameter logic [ 1:0] TX_DATAPATH_SEL          = 3,                       // TX word, as RX_DATAPATH_SEL; bit 1: M4 = 2
    parameter int          SERDES_ENABLE            = SERDES_ENABLE_DEFAULT,   // not in the vendor model (ccfpga_serdes_pkg):
    parameter int          SERDES_AUTO_INIT         = SERDES_AUTO_INIT_DEFAULT,// SERDES_CFG (0x5C) after reset, bit 0 SerDes on, bit 1 read back
    parameter int          PLL_EN_ADPLL_CTRL        = 0,                       // PLL_CFG0 after reset: bit 0, PLL on
    parameter int          PLL_CONFIG_SEL           = 0,                       // ... bit 1: 1 the line from PLL_CFG1, 0 fixed
    parameter int          PLL_SET_OP_LOCK          = 1,                       // ... read back only
    parameter int          PLL_ENFORCE_LOCK         = 0,                       // ... read back only
    parameter int          PLL_DISABLE_LOCK         = 0,                       // ... read back only
    parameter int          PLL_LOCK_WINDOW          = 1,                       // ... read back only
    parameter int          PLL_FAST_LOCK            = 1,                       // ... read back only
    parameter int          PLL_SYNC_BYPASS          = 0,                       // ... read back only
    parameter int          PLL_PFD_SELECT           = 0,                       // ... read back only
    parameter int          PLL_REF_BYPASS           = 0,                       // ... bit 9: PLL_CLK_O from the reference
    parameter int          PLL_REF_SEL              = 0,                       // ... bit 10, REFCLK_SEL_O
    parameter int          PLL_REF_RTERM            = 1,                       // ... bit 11, REFCLK_RTERM_O
    parameter logic [ 5:0] PLL_FCNTRL               = 58,                      // word clock divider M1 (DS1001 Table 2.17)
    parameter logic [ 5:0] PLL_MAIN_DIVSEL          = 27,                      // N1, N2, N3: the line rate
    parameter logic [ 1:0] PLL_OUT_DIVSEL           = 0,                       // M3: line rate / 1, 2 or 4
    parameter logic [ 4:0] PLL_CI                   = 1,                       // PLL loop: integral, +serdes_pll_loop=1 only
    parameter logic [ 9:0] PLL_CP                   = 60,                      // ... proportional, +serdes_pll_loop=1 only
    parameter logic [ 3:0] PLL_AO                   = 0,                       // ... analog, not modelled
    parameter logic [ 2:0] PLL_SCAP                 = 0,                       // ... analog, not modelled
    parameter int          PLL_SCAP_AUTO_CAL        = 1,                       // ... analog, not modelled
    parameter logic [ 1:0] PLL_FILTER_SHIFT         = 2,                       // ... analog, not modelled
    parameter logic [ 2:0] PLL_SAR_LIMIT            = 2,                       // ... analog, not modelled
    parameter logic [10:0] PLL_FT                   = 512,                     // ... analog, not modelled
    parameter int          PLL_OPEN_LOOP            = 0,                       // ... analog, not modelled
    parameter logic [ 2:0] PLL_BISC_MODE            = 3'b100,                  // PLL calibration: analog, not modelled
    parameter logic [ 3:0] PLL_BISC_TIMER_MAX       = 15,                      // ... analog, not modelled
    parameter logic [ 4:0] PLL_BISC_CP_MIN          = 4,                       // ... analog, not modelled
    parameter logic [ 4:0] PLL_BISC_CP_MAX          = 18,                      // ... analog, not modelled
    parameter logic [ 4:0] PLL_BISC_CP_START        = 12,                      // ... analog, not modelled
    parameter int          PLL_BISC_OPT_DET_IND     = 0,                       // ... analog, not modelled
    parameter int          PLL_BISC_PFD_SEL         = 0,                       // ... analog, not modelled
    parameter int          PLL_BISC_DLY_DIR         = 0,                       // ... analog, not modelled
    parameter int          PLL_BISC_CAL_SIGN        = 0,                       // ... analog, not modelled
    parameter int          PLL_BISC_CAL_AUTO        = 1,                       // ... analog, not modelled
    parameter logic [ 4:0] PLL_BISC_DLY_PFD_MON_REF = 0,                       // ... analog, not modelled
    parameter logic [ 4:0] PLL_BISC_DLY_PFD_MON_DIV = 2,                       // ... analog, not modelled
    parameter logic [ 2:0] PLL_BISC_COR_DLY         = 1                        // ... analog, not modelled
) (
    input  logic        clk_ref_i,
    input  logic        clk_reg_i,
    input  logic        clk_cfg_i,
    input  logic        clk_core_tx_i,
    input  logic        clk_core_rx_i,
    output logic        clk_core_rx_o = '0,
    input  logic        reset_n_i,
    input  logic        reset_reg_n_i,
    input  logic        reset_core_tx_n_i,
    input  logic        reset_core_rx_n_i,
    input  logic        testmode_i,
    input  logic        scan_enable_i,
    input  logic [ 6:0] scan_in_i,
    output logic [ 6:0] scan_out_o,  // an assign
    input  logic [ 2:0] loopback_i,
    input  logic        pll_reset_i,
    output logic        clk_core_pll_o = '0,
    output logic        reset_core_pll_n_o,  // an assign: 0 until the lock
    output logic        refclk_sel_o = '0,
    output logic        refclk_rterm_o = '0,
    input  logic        RX_SERIO_P_B,
    input  logic        RX_SERIO_N_B,
    output logic        TX_SERIO_P_B,       // driven by the serializer only (tx_line), from time 0
    output logic        TX_SERIO_N_B,
    input  logic        regfile_we_i,
    input  logic        regfile_en_i,
    input  logic [ 7:0] regfile_addr_i,
    input  logic [15:0] regfile_mask_i,
    input  logic [15:0] regfile_di_i,
    output logic [15:0] regfile_do_o = '0,
    output logic        regfile_rdy_o = '0,
    input  logic        cfg_en_i,
    input  logic        reset_cfg_i,
    input  logic [15:0] cfgfile_di_i,
    input  logic        cfgfile_valid_i,
    input  logic [ 7:0] cfgfile_addr_i,
    input  logic        tx_reset_i,
    input  logic        tx_pcs_reset_i,
    input  logic        tx_pma_reset_i,
    input  logic        tx_elec_idle_i,
    input  logic        tx_detect_rx_i,
    input  logic [ 2:0] tx_prbs_sel_i,
    input  logic        tx_prbs_force_err_i,
    input  logic        tx_powerdown_n_i,
    input  logic [63:0] tx_data_i,
    input  logic [ 7:0] tx_char_is_k_i,
    input  logic        tx_polarity_i,
    input  logic        tx_8b10b_en_i,
    input  logic [ 7:0] tx_8b10b_bypass_i,
    input  logic [ 7:0] tx_char_dispmode_i,
    input  logic [ 7:0] tx_char_dispval_i,
    output logic        tx_buf_err_o = '0,
    output logic        tx_resetdone_o = '0,
    output logic        rx_detect_done_o = '0,
    output logic        rx_present_o = '0,
    output logic        TERM_SERIO_O,       // termination calibration: not modelled, unconnected
    input  logic        rx_reset_i,
    input  logic        rx_pma_reset_i,
    input  logic        rx_eqa_reset_i,
    input  logic        rx_cdr_reset_i,
    input  logic        rx_pcs_reset_i,
    input  logic        rx_buf_reset_i,
    input  logic [ 2:0] rx_prbs_sel_i,
    input  logic        rx_prbs_cnt_reset_i,
    input  logic        rx_powerdown_n_i,
    input  logic        rx_en_ei_detector_i,
    input  logic        rx_comma_detect_en_i,
    input  logic        rx_slide_i,
    input  logic        rx_polarity_i,
    input  logic        rx_8b10b_en_i,
    input  logic [ 7:0] rx_8b10b_bypass_i,
    input  logic        rx_mcomma_align_i,
    input  logic        rx_pcomma_align_i,
    output logic        rx_prbs_err_o = '0,
    output logic [63:0] rx_data_o = '0,
    output logic [ 7:0] rx_char_is_k_o = '0,
    output logic [ 7:0] rx_char_is_comma_o = '0,
    output logic [ 7:0] rx_not_in_table_o = '0,
    output logic [ 7:0] rx_disp_err_o = '0,
    output logic        rx_buf_err_o = '0,
    output logic        rx_byte_is_aligned_o = '0,
    output logic        rx_byte_realign_o = '0,
    output logic        rx_resetdone_o = '0,
    output logic        rx_ei_en_o = '0
);

  //#########################################################################
  // 8b/10b decode table, built at time 0 by running the encoder forward,
  // 1000x faster than dec8b10b() (the decoder under proof) for every
  // symbol. tb_modes checks the two agree on all 1024 symbols. A symbol
  // not in the table decodes per sub-block (dec_part): a line error rarely
  // leaves the byte as it was. A sub-block
  // that is no code gives ones.
  //#########################################################################
  bit [9:0] dec_lut [1024];  // {valid, k, data}
  bit [3:0] dec_rd  [1024];  // dec_disp() at RD+ and RD-: {err, rd_out} x 2
  bit [7:0] dec_part[1024];  // the 6b and 4b sub-blocks on their own

  initial begin : build_dec_lut
    bit [10:0] e;
    bit [ 4:0] d5[64];
    bit [ 2:0] d3[16];
    bit [63:0] v5;
    bit [15:0] v3;
    v5 = '0;
    v3 = '0;
    for (int s = 0; s < 1024; s++) begin
      dec_lut[s] = 10'h0;
      dec_rd[s]  = {dec_disp(s[9:0], HI), dec_disp(s[9:0], LO)};
    end
    for (int r = 0; r < 2; r++) begin
      for (int d = 0; d < 256; d++) begin
        e                = enc8b10b(d[7:0], FALSE, r[0]);
        dec_lut[e[9:0]] = {2'b10, d[7:0]};
        d5[e[5:0]]       = d[4:0];
        d3[e[9:6]]       = d[7:5];
        v5[e[5:0]]       = HI;
        v3[e[9:6]]       = HI;
      end
    end
    for (int s = 0; s < 1024; s++) begin
      dec_part[s] = {v3[s[9:6]] ? d3[s[9:6]] : 3'h7, v5[s[5:0]] ? d5[s[5:0]] : 5'h1F};
    end
    // K codes last: they win a symbol they share with data
    for (int r = 0; r < 2; r++) begin
      for (int d = 0; d < 12; d++) begin
        e                = enc8b10b(kcode(d), TRUE, r[0]);
        dec_lut[e[9:0]] = {2'b11, kcode(d)};
      end
    end
  end

  //#########################################################################
  // Checks: the values UG1001 (Table 7.12 to 7.14) and DS1001 (Table 2.15
  // to 2.17, 2.51) allow, and what the BFM models. A wrong value is an
  // $error, then $fatal: fix the testbench. Parameters at time 0
  // (param_check); PLL_CFG1 when the PLL turns on, or at a write while it
  // is on; RX_BUF_CFG when an RX buffer reset ends.
  //#########################################################################
  function automatic int chk_range(string name, int v, int lo, int hi);
    if (v < lo || v > hi) begin
      $error("%m: %s = %0d: allowed %0d to %0d", name, v, lo, hi);
      return 1;
    end
    return 0;
  endfunction

  function automatic int chk_bad(bit bad, string name, int v, string why);
    if (bad) begin
      $error("%m: %s = %0d: %s", name, v, why);
    end
    return int'(bad);
  endfunction

  task automatic chk_stop(int n, string what);
    if (n != 0) begin
      $fatal(1, "%m: %0d error(s) in %s", n, what);
    end
  endtask

  // PLL_CFG1 = {OUT_DIVSEL, MAIN_DIVSEL, FCNTRL}
  function automatic int pll_cfg1_errors(bit [13:0] v);
    int n = 0;
    n += chk_bad(v[13:12] == 2'b10, "PLL_OUT_DIVSEL", int'(v[13:12]), "n.a. (DS1001 Table 2.15)");
    n += chk_bad(v[10:9] == 2'b01, "PLL_MAIN_DIVSEL", int'(v[11:6]), "[4:3] = 01 is n.a. (DS1001 Table 2.15)");
    n += chk_bad(v[11], "PLL_MAIN_DIVSEL", int'(v[11:6]), "[5] must stay 0 (DS1001 Table 2.15)");
    n += chk_bad(v[5:0] < 6'd2, "PLL_FCNTRL", int'(v[5:0]), "the alternative clock path is not modelled");
    return n;
  endfunction

  task automatic pll_cfg1_check(bit [13:0] v);
    chk_stop(pll_cfg1_errors(v), "PLL_CFG1");
  endtask

  // RX_BUF_CFG, with clock correction: MIN and MAX within the buffer's error
  // limits (3 and 60), MIN up to MAX
  function automatic int rx_buf_cfg_errors(rx_buf_cfg_t c);
    int n = 0;
    if (c.clkcor_use) begin
      n += chk_range("RX_CLKCOR_MIN_LAT", int'(c.min_lat), 3, 60);
      n += chk_range("RX_CLKCOR_MAX_LAT", int'(c.max_lat), 3, 60);
      n += chk_bad(c.min_lat > c.max_lat, "RX_CLKCOR_MIN_LAT", int'(c.min_lat), "above RX_CLKCOR_MAX_LAT");
    end
    return n;
  endfunction

  //#########################################################################
  // Register file and config file, on CLK_REG_I: the registers the model
  // uses; an access to any other gives a $warning, once per address. The
  // config file writes every register, also what a fabric write may not.
  //#########################################################################
  localparam bit [7:0] RX_BUF_CFG_ADDR = 8'h25;
  localparam bit [7:0] PLL_CFG0_ADDR   = 8'h50;
  localparam bit [7:0] PLL_CFG1_ADDR   = 8'h51;
  localparam bit [7:0] PLL_CFG5_ADDR   = 8'h55;  // status, read only
  localparam bit [7:0] PLL_CFG6_ADDR   = 8'h56;  // status, read only
  localparam bit [7:0] SERDES_CFG_ADDR = 8'h5C;

  localparam bit [15:0] RX_BUF_CFG_RESET = {
    2'b00, RX_CLKCOR_MAX_LAT, RX_CLKCOR_MIN_LAT, 1'(RX_CLKCOR_USE), 1'(RX_BUF_BYPASS)
  };

  // PLL_CFG0 / PLL_CFG1 after reset, from the parameters
  localparam bit [11:0] PLL_OP_RESET = {
    PLL_REF_RTERM[0],
    PLL_REF_SEL[0],
    PLL_REF_BYPASS[0],
    PLL_PFD_SELECT[0],
    PLL_SYNC_BYPASS[0],
    PLL_FAST_LOCK[0],
    PLL_LOCK_WINDOW[0],
    PLL_DISABLE_LOCK[0],
    PLL_ENFORCE_LOCK[0],
    PLL_SET_OP_LOCK[0],
    PLL_CONFIG_SEL[0],
    PLL_EN_ADPLL_CTRL[0]
  };
  localparam bit [13:0] PLL_DIV_RESET = {PLL_OUT_DIVSEL, PLL_MAIN_DIVSEL, PLL_FCNTRL};

  csr_t        csr;

  bit          regfile_en_d;
  bit  [255:0] rf_warned;

  bit          pll_enabled;
  bit          pll_locked;  // PLL_CFG5[0], PLL_LOCKED

  task automatic rf_reset();
    csr.rx_buf_cfg       = RX_BUF_CFG_RESET;
    csr.rx_clkcor_seq[0] = {6'h0, RX_CLKCOR_SEQ_1_0};
    csr.rx_clkcor_seq[1] = {6'h0, RX_CLKCOR_SEQ_1_1};
    csr.rx_clkcor_seq[2] = {6'h0, RX_CLKCOR_SEQ_1_2};
    csr.rx_clkcor_seq[3] = {6'h0, RX_CLKCOR_SEQ_1_3};
    csr.pll_cfg0         = PLL_OP_RESET;
    csr.pll_cfg1         = PLL_DIV_RESET;
    csr.serdes_cfg       = {1'b0, 1'(SERDES_AUTO_INIT), 1'(SERDES_ENABLE)};
    refclk_sel_o        <= csr.pll_cfg0[10];
    refclk_rterm_o      <= csr.pll_cfg0[11];
  endtask

  // the registers hold their reset values from the start, also with
  // RESET_REG_N_I tied high
  initial rf_reset();

  function automatic bit [15:0] masked(bit [15:0] old, bit [15:0] d, bit [15:0] m);
    return (old & ~m) | (d & m);
  endfunction

  task automatic rf_unmodelled(bit [7:0] a);
    if (!rf_warned[a]) begin
      rf_warned[a] = HI;
      $warning("%m: register 0x%02h is not modelled", a);
    end
  endtask

  // REGFILE_RDY_O, in clocks after the one that takes REGFILE_EN_I: 14 for
  // the PLL status (a capture in the reference clock domain), 1 for an
  // address no register has, 3 for the others
  function automatic int rf_latency(bit [7:0] a);
    if (a == PLL_CFG5_ADDR || a == PLL_CFG6_ADDR) begin
      return 14;
    end
    if ((a > 8'h42 && a < PLL_CFG0_ADDR) || a > SERDES_CFG_ADDR) begin
      return 1;
    end
    return 3;
  endfunction

  int        rf_wait;  // clocks to REGFILE_RDY_O; 0: no access
  bit [15:0] rf_do;    // REGFILE_DO_O then: the register, read or written

  // DS1001 2.5.7: a request holds REGFILE_EN_I, _WE_I, _ADDR_I, _DI_I and
  // _MASK_I for 4 clocks (a read: DI and MASK may change), and 16 clocks
  // pass from one access to the next. The BFM takes a request at the rise
  // of REGFILE_EN_I, as the vendor model; a broken rule gives a $warning.
  int        rf_held;      // clocks the request is held so far; 0: none to check
  int        rf_gap = 16;  // clocks since the last request, up to 16
  bit [40:0] rf_req;       // the request: WE, ADDR, DI, MASK

  function automatic bit [40:0] rf_req_now();
    return {regfile_we_i, regfile_addr_i,
            regfile_we_i ? regfile_di_i : 16'h0, regfile_we_i ? regfile_mask_i : 16'h0};
  endfunction

  // a register's value: 0 for one the model has not
  task automatic rf_read(input bit [7:0] a, output bit [15:0] d);
    unique case (a)
      RX_BUF_CFG_ADDR:            begin d = csr.rx_buf_cfg; end
      8'h26:                      begin d = csr.rx_clkcor_seq[0]; end
      8'h27:                      begin d = csr.rx_clkcor_seq[1]; end
      8'h28:                      begin d = csr.rx_clkcor_seq[2]; end
      8'h29:                      begin d = csr.rx_clkcor_seq[3]; end
      PLL_CFG0_ADDR:              begin d = {4'h0, csr.pll_cfg0}; end
      PLL_CFG1_ADDR:              begin d = {2'h0, csr.pll_cfg1}; end
      PLL_CFG5_ADDR:              begin d = {15'h0, pll_locked}; end
      PLL_CFG6_ADDR:              begin d = '0; end  // PLL_SYNC_VALUE: not modelled
      SERDES_CFG_ADDR: begin
        d = {13'h0, csr.serdes_cfg};
      end
      default: begin
        d = '0;
        rf_unmodelled(a);
      end
    endcase
  endtask

  // One access per rising REGFILE_EN_I; a rise while one is pending is
  // lost (no REGFILE_RDY_O). The config file writes every clock
  // CFGFILE_VALID_I is high. REGFILE_DO_O and REGFILE_RDY_O are
  // non-blocking: the fabric samples them on this edge.
  always @(posedge clk_reg_i or negedge reset_reg_n_i) begin : regfile
    bit        access, cfg_wr, on;
    bit [ 7:0] a;
    bit [ 8:0] f;
    bit [15:0] d, m;
    if (!reset_reg_n_i) begin
      rf_reset();
      regfile_en_d   = LO;
      rf_wait        = 0;
      rf_held        = 0;
      rf_gap         = 16;
      regfile_rdy_o <= LO;
      regfile_do_o  <= '0;
    end
    else begin
      if (rf_held != 0) begin  // the request of the last rise: held 4 clocks?
        if (!regfile_en_i || (rf_req_now() != rf_req)) begin
          $warning("%m: regfile request held %0d clock(s): DS1001 2.5.7 asks 4, the same values", rf_held);
          rf_held = 0;
        end
        else begin
          rf_held = (rf_held == 3) ? 0 : rf_held + 1;
        end
      end
      if (regfile_en_i && !regfile_en_d && !cfg_en_i) begin  // a new request
        if (rf_gap < 16) begin
          $warning("%m: regfile request %0d clock(s) after the last: DS1001 2.5.7 asks 16", rf_gap);
        end
        rf_gap  = 0;
        rf_held = 1;
        rf_req  = rf_req_now();
      end
      if (rf_gap < 16) begin
        rf_gap++;
      end
      access       = regfile_en_i && !regfile_en_d && !cfg_en_i && (rf_wait == 0);
      regfile_en_d = regfile_en_i;
      cfg_wr       = cfg_en_i && cfgfile_valid_i;
      if (regfile_rdy_o) begin
        regfile_rdy_o <= LO;
      end
      if (rf_wait != 0) begin
        rf_wait--;
        if (rf_wait == 0) begin
          regfile_do_o  <= rf_do;
          regfile_rdy_o <= HI;
        end
      end

      if (cfg_en_i && reset_cfg_i) begin
        rf_reset();
      end
      else if (cfg_wr || (access && regfile_we_i)) begin
        a = cfg_en_i ? cfgfile_addr_i : regfile_addr_i;
        d = cfg_en_i ? cfgfile_di_i : regfile_di_i;
        m = cfg_en_i ? 16'hFFFF : regfile_mask_i;
        // with clock correction on, a fabric write keeps the latencies and
        // the sequence (DS1001 is silent)
        if (csr.rx_buf_cfg.clkcor_use && !cfg_wr) begin
          if (a == RX_BUF_CFG_ADDR) begin
            m = m & 16'hC003;
          end
          if (a >= 8'h26 && a <= 8'h29) begin
            m = '0;
          end
        end
        unique case (a)
          RX_BUF_CFG_ADDR: begin
            csr.rx_buf_cfg = masked(csr.rx_buf_cfg, d, m);
          end
          8'h26: begin csr.rx_clkcor_seq[0] = masked(csr.rx_clkcor_seq[0], d, m); end
          8'h27: begin csr.rx_clkcor_seq[1] = masked(csr.rx_clkcor_seq[1], d, m); end
          8'h28: begin csr.rx_clkcor_seq[2] = masked(csr.rx_clkcor_seq[2], d, m); end
          8'h29: begin csr.rx_clkcor_seq[3] = masked(csr.rx_clkcor_seq[3], d, m); end
          SERDES_CFG_ADDR: begin  // the config file, or the regfile as on the chip
            csr.serdes_cfg = 3'(masked(16'(csr.serdes_cfg), d, m));
          end
          PLL_CFG0_ADDR: begin
            // [9:1] take only a write that leaves the PLL off (bit 0 = 0):
            // set them first, then turn the PLL on (DS1001 Table 2.18 note).
            // A dropped change gives a $warning: the PLL keeps its old line
            on = m[0] ? d[0] : csr.pll_cfg0[0];
            f  = 9'(masked(16'(csr.pll_cfg0[9:1]), 16'(d[9:1]), 16'(m[9:1])));
            if (!on || cfg_wr) begin
              csr.pll_cfg0[9:1] = f;
            end
            else if (f != csr.pll_cfg0[9:1]) begin
              $warning("%m: PLL_CFG0 = 0x%04h with the PLL on: [9:1] dropped, kept 0x%03h; write them with bit 0 = 0 first",
                       d, {csr.pll_cfg0[9:1], 1'b0});
            end
            if (m[0]) begin
              csr.pll_cfg0[0] = d[0];
            end
            if (m[10]) begin
              csr.pll_cfg0[10] = d[10];
            end
            if (m[11]) begin
              csr.pll_cfg0[11] = d[11];
            end
            refclk_sel_o   <= csr.pll_cfg0[10];
            refclk_rterm_o <= csr.pll_cfg0[11];
          end
          PLL_CFG1_ADDR: begin
            if (!csr.pll_cfg0[0] || cfg_wr) begin  // only while the PLL is off
              csr.pll_cfg1 = 14'(masked(16'(csr.pll_cfg1), d, m));
              if (pll_enabled) begin  // in use at once: else when the PLL turns on
                pll_cfg1_check(csr.pll_cfg1);
              end
            end
            else if (14'(masked(16'(csr.pll_cfg1), d, m)) != csr.pll_cfg1) begin
              $warning("%m: PLL_CFG1 = 0x%04h with the PLL on: dropped; write it with PLL_CFG0[0] = 0", d);
            end
          end
          default: begin
            rf_unmodelled(a);
          end
        endcase
        if (!cfg_en_i) begin
          rf_read(a, rf_do);  // REGFILE_DO_O: the register written
          rf_wait = rf_latency(a);
        end
      end
      else if (access) begin
        a = regfile_addr_i;
        rf_read(a, rf_do);
        rf_wait = rf_latency(a);
      end
    end
  end

  // words: 2, 4 or 8 symbols
  localparam int TX_BYTES = (TX_DATAPATH_SEL == 2'b00) ? 2 : (TX_DATAPATH_SEL == 2'b01) ? 4 : 8;
  localparam int RX_BYTES = (RX_DATAPATH_SEL == 2'b00) ? 2 : (RX_DATAPATH_SEL == 2'b01) ? 4 : 8;
  localparam int TX_WORD_BITS = TX_BYTES * 10;

  //#########################################################################
  // PLL: line rate f_ref * N1*N2*N3*2 / M3; PLL_CLK_O = 2 UI * M1 * M4
  // (DS1001 Eq. 2.1 to 2.3); recovered RX clock = a word of RX_BYTES
  // symbols. PLL_CONFIG_SEL = 0 (PLL_CFG0[1]) leaves PLL_CFG1 out of the
  // line: N = 20, M3 = 1 (4 Gb/s from 100 MHz); PLL_CLK_O still takes M3
  // from PLL_OUT_DIVSEL (DS1001 Table 2.18 says no more). PLL_REF_BYPASS
  // (PLL_CFG0[9]): PLL_CLK_O = f_ref / (M3 * M4), from the PLL on, before
  // the lock. The rates follow dco_period: the reference period at once,
  // or with +serdes_pll_loop=1 what the ADPLL loop makes of it (below).
  //#########################################################################
  real ui;           // the line UI
  real core_period;  // the recovered RX clock: a word of RX_BYTES symbols
  real pll_period;   // PLL_CLK_O
  real ref_period = (BHV_REF_CLK_MHZ > 0.0) ? (1000.0 / BHV_REF_CLK_MHZ) : 10.0;
  real dco_period = (BHV_REF_CLK_MHZ > 0.0) ? (1000.0 / BHV_REF_CLK_MHZ) : 10.0;  // ref_period, as the PLL makes it
  bit  ref_seen = (BHV_REF_CLK_MHZ > 0.0);
  bit  pll_loop_run;             // the loop owns dco_period

  // now, in ns at any time unit: a time literal takes the module's unit
  function automatic real now_ns();
    return $realtime / 1ns;
  endfunction

  // The reference period is measured unless BHV_REF_CLK_MHZ gives it
  initial if (BHV_REF_CLK_MHZ <= 0.0) begin : ref_meter
    real last;
    @(posedge clk_ref_i);
    last = now_ns();
    forever begin
      @(posedge clk_ref_i);
      ref_period = now_ns() - last;
      ref_seen   = TRUE;
      last       = now_ns();
      if (!pll_loop_run) begin
        dco_period = ref_period;
      end
    end
  end

  // The dividers from PLL_CFG1, and the periods; a 0.4 ns UI (Gen1) until
  // the reference period is known
  always @(csr.pll_cfg1 or csr.pll_cfg0 or ref_seen or ref_period or dco_period) begin : pll_rates
    int  n1, n2, n3, m3;
    real m4;
    n1 = csr.pll_cfg1[8] ? 2 : 1;  // MAIN_DIVSEL[2]
    unique case (csr.pll_cfg1[7:6])  // MAIN_DIVSEL[1:0]
      2'b00:   begin n2 = 3; end
      2'b01:   begin n2 = 2; end
      2'b10:   begin n2 = 4; end
      default: begin n2 = 5; end
    endcase
    unique case (csr.pll_cfg1[10:9])  // MAIN_DIVSEL[4:3]
      2'b00:   begin n3 = 3; end
      2'b10:   begin n3 = 4; end
      2'b11:   begin n3 = 5; end
      default: begin n3 = 1; end
    endcase
    unique case (csr.pll_cfg1[13:12])  // OUT_DIVSEL
      2'b01:   begin m3 = 2; end
      2'b11:   begin m3 = 4; end
      default: begin m3 = 1; end
    endcase

    m4 = TX_DATAPATH_SEL[1] ? 2.0 : 1.0;
    if (!csr.pll_cfg0[1]) begin  // PLL_CONFIG_SEL = 0
      n1 = 1;
      n2 = 4;
      n3 = 5;
    end
    ui = (ref_seen && (dco_period > 0.0)) ? dco_period / (2.0 * n1 * n2 * n3) : 0.4;
    // DS1001 Eq. 2.2, 2.3: the bit rate clock is 2 UI; M1 from FCNTRL,
    // M4 = 2 for the 64-bit datapath
    pll_period = ui * 2.0 * (pll_m1_x4(csr.pll_cfg1[5:0]) / 4.0) * m4;
    if (csr.pll_cfg0[1]) begin
      ui = ui * m3;  // M3 divides the line
    end
    pll_period = pll_period * m3;
    if (csr.pll_cfg0[9]) begin  // PLL_REF_BYPASS
      pll_period = ref_period * m3 * m4;
    end
    core_period = ui * 10.0 * RX_BYTES;
  end

  bit  pll_clk_run;         // PLL_CLK_O runs
  real pll_rise_t = -1.0;  // ... and rose last here

  // the PLL state: continuous assignments, no procedure, so no order
  assign pll_enabled        = reset_n_i & ~pll_reset_i & csr.serdes_cfg.en & csr.pll_cfg0[0];
  assign pll_clk_run        = pll_locked | (pll_enabled & csr.pll_cfg0[9]);
  assign reset_core_pll_n_o = pll_locked & reset_n_i;

  // Lock BHV_PLL_LOCK_TIME_NS after the PLL turns on, at the first rise of
  // CLK_REF_I from then on; by level: a zero-width off-on glitch is no
  // restart, a real one restarts the lock time. One process, no fork, no
  // delay; pll_locked starts low as declared.
  always begin : pll_lock_seq
    real t0;
    wait (pll_enabled);
    pll_cfg1_check(csr.pll_cfg1);
    t0 = now_ns();
    while (pll_enabled && ((now_ns() - t0) < BHV_PLL_LOCK_TIME_NS - 0.001)) begin
      @(posedge clk_ref_i or negedge pll_enabled);
    end
    if (pll_enabled) begin
      pll_locked = HI;
      if (BHV_VERBOSE) begin
        $display("[%0t] %m: PLL locked, line rate %.3f Gb/s, PLL clk %.3f MHz", $time,
                 1.0 / ui, 1000.0 / pll_period);
      end
      wait (!pll_enabled);
      pll_locked = LO;
    end
  end

  //-------------------------------------------------------------------------
  // The ADPLL loop: +serdes_pll_loop=1 (run time, every instance). Off, the
  // PLL takes each reference period at once, an ideal PLL. On, from the
  // lock, at each CLK_REF_I rise: a bang-bang phase-frequency detector
  // (DCO edge early or late; as a PFD, it keeps its sign past a whole
  // period), then a PI filter. The integral steps CI x BHV_PLL_KI_PPM, the
  // proportional path adds CP x BHV_PLL_KP_PPM; the sum sets the DCO. So
  // the integral follows a frequency ramp of one step a clock at most: a
  // steeper SSC ramp leaves the DCO behind, and its phase swings off. The
  // DCO starts at the lock time's mean reference period, in phase (the
  // fast lock-in). Not modelled: lock loss, PLL_FILTER_SHIFT, BISC (CP as
  // set). For the bench and the waves:
  //   pll_phase_err  ns the DCO edge is after the reference edge
  //   pll_slips      cycle slips since the lock: the phase error passed
  //                  another whole reference period (the PFD's range)
  //   pll_ci         the loop's PLL_CI: the parameter, or +serdes_pll_ci=N
  //                  (every instance), to try another without a rebuild
  //-------------------------------------------------------------------------
  int  pll_loop = 0;
  real pll_phase_err;
  int  pll_slips;
  int  pll_ci = int'(PLL_CI);

  initial begin : pll_loop_filter
    real p0, fb_t, x, integ, y, t0, ki, kp;
    int  n, cyc, d;
    pll_loop_run = FALSE;
    void'($value$plusargs("serdes_pll_loop=%d", pll_loop));
    void'($value$plusargs("serdes_pll_ci=%d", pll_ci));
    ki = pll_ci * BHV_PLL_KI_PPM * 1.0e-6;
    kp = int'(PLL_CP) * BHV_PLL_KP_PPM * 1.0e-6;
    if (pll_loop != 0) begin
      $display("%m: ADPLL loop on (+serdes_pll_loop): PLL_CI %0d, PLL_CP %0d, %.1f and %.0f ppm", pll_ci, PLL_CP,
               ki * 1.0e6, kp * 1.0e6);
      forever begin
        pll_loop_run = FALSE;
        dco_period   = ref_period;
        wait (pll_enabled);
        @(posedge clk_ref_i or negedge pll_enabled);
        t0 = now_ns();
        wait (pll_locked || !pll_enabled);  // pll_locked rises on a CLK_REF_I rise
        if (pll_locked) begin
          n             = int'($floor((now_ns() - t0) / ref_period + 0.5));
          p0            = (n > 0) ? (now_ns() - t0) / n : ref_period;
          fb_t          = now_ns();
          integ         = 0.0;
          cyc           = 0;
          pll_slips     = 0;
          pll_phase_err = 0.0;
          dco_period    = p0;
          pll_loop_run  = TRUE;
          while (pll_locked) begin
            @(posedge clk_ref_i or negedge pll_locked);
            if (pll_locked) begin
              fb_t = fb_t + dco_period;
              x    = (fb_t - now_ns()) / p0;  // + late, in reference periods
              n    = (x < 0.0) ? -int'($floor(-x)) : int'($floor(x));  // whole periods
              if ((n > cyc && n > 0) || (n < cyc && n < 0)) begin
                pll_slips++;
                if (pll_slips == 1) begin
                  $warning("%m: PLL cycle slip: the DCO does not follow CLK_REF_I (PLL_CI %0d); pll_slips counts",
                           pll_ci);
                end
              end
              cyc           = n;
              d             = (x > 0.0) ? 1 : -1;
              integ         = integ + d * ki;
              y             = integ + d * kp;
              dco_period    = p0 / (1.0 + y);
              pll_phase_err = x * p0;
            end
          end
        end
      end
    end
  end

  // PLL_CLK_O: its edges on an absolute grid from the lock, so it keeps the
  // serializer's pace at any UI, also one the time precision can't hold
  always begin : core_clk_gen
    real    t0, half;
    longint k;
    clk_core_pll_o = LO;
    wait (pll_clk_run && (pll_period > 0.0));
    t0   = now_ns();
    half = pll_period / 2.0;
    k    = 0;
    while (pll_clk_run) begin
      if (pll_period / 2.0 != half) begin  // a new rate: a new grid
        t0   = t0 + k * half;
        half = pll_period / 2.0;
        k    = 0;
      end
      k++;
      #((t0 + k * half - now_ns()) * 1ns);
      if (pll_clk_run) begin
        clk_core_pll_o = ~clk_core_pll_o;
        if (clk_core_pll_o) begin
          pll_rise_t = now_ns();
        end
      end
    end
  end

  //#########################################################################
  // Resets and reset-done, in PLL_CLK_O clocks. A reset port runs its
  // stage and the later ones once it is released; held, it only keeps
  // RESET_DONE_O low. TX: PMA, PCS (TX_RESET_I acts as TX_PMA_RESET_I).
  // RX: PMA, EQA, CDR, the CDR lock (RX_WAIT_CDR_LOCK), PCS, BUF. A stage
  // is TIME + 1 clocks; on RX a tick is 2 x RX_RESET_TIMER_PRESC + 1
  // clocks (DS1001 Table 2.40). RESET_DONE_O rises 7 clocks after the last
  // stage; 4 more after the PLL lock, which runs all stages. While a
  // sequence runs, a port is lost, but RX_RESET_I restarts RX. Power down
  // stops the line, not the resets.
  //#########################################################################
  bit tx_core_rst_n;  // the PLL is locked, RESET_CORE_TX_N_I high
  bit rx_core_rst_n;
  bit tx_pcs_rst_n;   // the stages
  bit tx_pma_rst_n;
  bit rx_pcs_rst_n;
  bit rx_pma_rst_n;
  bit rx_cdr_rst_n;
  bit rx_buf_rst_n;

  bit rx_cdr_locked;
  bit near_loopback;  // LOOPBACK_I: the TX pins back to the RX (001, or 010)
  bit far_loopback;   // ... the RX data back to the TX (100, 110)
  bit near_pcs;       // ... 001: no CDR lock wait

  always @(reset_core_pll_n_o or reset_core_tx_n_i or reset_core_rx_n_i) begin : core_resets
    tx_core_rst_n = reset_core_pll_n_o & reset_core_tx_n_i;
    rx_core_rst_n = reset_core_pll_n_o & reset_core_rx_n_i;
  end

  // One process per side, no fork: each clock wait also ends at the core
  // reset (ok = FALSE), on RX also at RX_RESET_I (a restart). n clocks:
  task automatic tx_clks(int n, inout bit ok);
    while (ok && (n > 0)) begin
      @(posedge clk_core_pll_o or negedge tx_core_rst_n);
      ok = tx_core_rst_n;
      n--;
    end
  endtask

  // a TX stage, s = 0 PMA, 1 PCS
  task automatic tx_rst_stage(int s, inout bit ok);
    if (s == 0) begin
      tx_pma_rst_n = LO;
      tx_clks(int'(TX_PMA_RESET_TIME) + 1, ok);
      if (ok) tx_pma_rst_n = HI;
    end
    else begin
      tx_pcs_rst_n = LO;
      tx_clks(int'(TX_PCS_RESET_TIME) + 1, ok);
      if (ok) tx_pcs_rst_n = HI;
    end
  endtask

  // a reset port tied off makes a wait constant: still a model
  /* verilator lint_off WAITCONST */
  always begin : tx_reset_seq
    int first, extra;
    bit ok;
    tx_resetdone_o = LO;
    tx_pma_rst_n   = LO;
    tx_pcs_rst_n   = LO;
    wait (tx_core_rst_n);
    first = 0;
    extra = 4;
    while (tx_core_rst_n) begin
      if (tx_reset_i | tx_pma_reset_i | tx_pcs_reset_i) begin  // held
        if (tx_reset_i | tx_pma_reset_i) begin
          first = 0;
        end
        // the release, or a full reset over a PCS-only one; a level wait,
        // not @(...): Vivado XSIM 2026.1 died on that event control in a fork
        wait (!(tx_reset_i | tx_pma_reset_i | tx_pcs_reset_i) ||
              ((tx_reset_i | tx_pma_reset_i) && (first != 0)) || !tx_core_rst_n);
      end
      else begin
        ok = TRUE;
        tx_clks(3 + extra, ok);
        for (int s = first; ok && (s < 2); s++) begin
          tx_rst_stage(s, ok);
        end
        tx_clks(4, ok);
        if (ok) begin
          tx_resetdone_o <= HI;
          wait (tx_reset_i | tx_pma_reset_i | tx_pcs_reset_i | !tx_core_rst_n);
        end
        if (tx_core_rst_n) begin
          tx_resetdone_o = LO;
          first          = 1;
          extra          = 0;
        end
      end
    end
  end

  // RX: a run starts with RX_RESET_I low, so RX_RESET_I high is its rise
  task automatic rx_clks(int n, inout bit ok);
    while (ok && (n > 0)) begin
      @(posedge clk_core_pll_o or negedge rx_core_rst_n or posedge rx_reset_i);
      ok = rx_core_rst_n & ~rx_reset_i;
      n--;
    end
  endtask

  // an RX stage, s = 0 PMA, 1 EQA, 2 CDR, 3 PCS, 4 BUF
  task automatic rx_rst_stage(int s, inout bit ok);
    int n;
    n = int'(RX_PMA_RESET_TIME);
    unique case (s)
      1: begin n = int'(RX_EQA_RESET_TIME); end
      2: begin n = int'(RX_CDR_RESET_TIME); end
      3: begin n = int'(RX_PCS_RESET_TIME); end
      4: begin n = int'(RX_BUF_RESET_TIME); end
      default: begin end
    endcase
    n = n * (2 * int'(RX_RESET_TIMER_PRESC) + 1) + 1;
    unique case (s)
      0: begin rx_pma_rst_n <= LO; rx_clks(n, ok); if (ok) rx_pma_rst_n <= HI; end
      2: begin rx_cdr_rst_n <= LO; rx_clks(n, ok); if (ok) rx_cdr_rst_n <= HI; end
      3: begin rx_pcs_rst_n <= LO; rx_clks(n, ok); if (ok) rx_pcs_rst_n <= HI; end
      4: begin rx_buf_rst_n <= LO; rx_clks(n, ok); if (ok) rx_buf_rst_n <= HI; end
      default: begin rx_clks(n, ok); end  // the equaliser: nothing to reset here
    endcase
  endtask

  // the RX ports, by stage; 5: none
  function automatic int rx_rst_port();
    if (rx_reset_i || rx_pma_reset_i) begin
      return 0;
    end
    if (rx_eqa_reset_i) begin
      return 1;
    end
    if (rx_cdr_reset_i) begin
      return 2;
    end
    if (rx_pcs_reset_i) begin
      return 3;
    end
    return rx_buf_reset_i ? 4 : 5;
  endfunction

  // the stages from first; RX_RESETDONE_GATE holds RX_RESET_DONE_O low
  task automatic rx_rst_run(int first, int extra, inout bit ok);
    rx_clks(3 + extra, ok);
    for (int s = first; ok && (s < 5); s++) begin
      if (s == 3) begin
        while (ok && (RX_WAIT_CDR_LOCK != 0) && !rx_cdr_locked && !near_pcs) begin
          rx_clks(1, ok);
        end
      end
      if (ok) rx_rst_stage(s, ok);
    end
    rx_clks(4, ok);
    if (ok) rx_resetdone_o <= (RX_RESETDONE_GATE == 0);
  endtask

  always begin : rx_reset_seq
    int first, extra;
    bit ok;
    rx_resetdone_o = LO;
    rx_pma_rst_n  <= LO;
    rx_cdr_rst_n  <= LO;
    rx_pcs_rst_n  <= LO;
    rx_buf_rst_n  <= LO;
    wait (rx_core_rst_n);
    first = 0;
    extra = 4;
    while (rx_core_rst_n) begin
      if (rx_rst_port() != 5) begin  // held
        if (rx_rst_port() < first) begin
          first = rx_rst_port();
        end
        @(rx_reset_i or rx_pma_reset_i or rx_eqa_reset_i or rx_cdr_reset_i or rx_pcs_reset_i
          or rx_buf_reset_i or negedge rx_core_rst_n);
      end
      else begin
        ok = TRUE;
        rx_rst_run(first, extra, ok);
        if (ok) begin
          // the signals themselves: a wait does not look into functions
          wait (rx_reset_i | rx_pma_reset_i | rx_eqa_reset_i | rx_cdr_reset_i | rx_pcs_reset_i
                | rx_buf_reset_i | !rx_core_rst_n);
        end
        if (rx_core_rst_n) begin  // a port, or a restart
          rx_resetdone_o = LO;
          rx_pma_rst_n  <= HI;
          rx_cdr_rst_n  <= HI;
          rx_pcs_rst_n  <= HI;
          rx_buf_rst_n  <= HI;
          first          = 5;
          extra          = 0;
        end
      end
    end
  end
  /* verilator lint_on WAITCONST */

  // the parameters, with the checks at the top of the module
  initial begin : param_check
    int n;
    n = chk_range("RX_WAIT_CDR_LOCK", RX_WAIT_CDR_LOCK, 0, 1);
    n += chk_range("RX_CDR_FORCE_LOCK", RX_CDR_FORCE_LOCK, 0, 1);
    n += chk_range("RX_BUF_BYPASS", RX_BUF_BYPASS, 0, 1);
    n += chk_range("RX_CLKCOR_USE", RX_CLKCOR_USE, 0, 1);
    n += chk_range("RX_RESETDONE_GATE", RX_RESETDONE_GATE, 0, 1);
    n += chk_range("SERDES_ENABLE", SERDES_ENABLE, 0, 1);
    n += chk_range("SERDES_AUTO_INIT", SERDES_AUTO_INIT, 0, 1);
    n += chk_range("PLL_EN_ADPLL_CTRL", PLL_EN_ADPLL_CTRL, 0, 1);
    n += chk_range("PLL_CONFIG_SEL", PLL_CONFIG_SEL, 0, 1);
    n += chk_range("PLL_SET_OP_LOCK", PLL_SET_OP_LOCK, 0, 1);
    n += chk_range("PLL_ENFORCE_LOCK", PLL_ENFORCE_LOCK, 0, 1);
    n += chk_range("PLL_DISABLE_LOCK", PLL_DISABLE_LOCK, 0, 1);
    n += chk_range("PLL_LOCK_WINDOW", PLL_LOCK_WINDOW, 0, 1);
    n += chk_range("PLL_FAST_LOCK", PLL_FAST_LOCK, 0, 1);
    n += chk_range("PLL_SYNC_BYPASS", PLL_SYNC_BYPASS, 0, 1);
    n += chk_range("PLL_PFD_SELECT", PLL_PFD_SELECT, 0, 1);
    n += chk_range("PLL_REF_BYPASS", PLL_REF_BYPASS, 0, 1);
    n += chk_range("PLL_REF_SEL", PLL_REF_SEL, 0, 1);
    n += chk_range("PLL_REF_RTERM", PLL_REF_RTERM, 0, 1);
    n += chk_range("TX_PMA_LOOPBACK", TX_PMA_LOOPBACK, 0, 3);
    // DS1001 (November 2026) Table 2.44: RX_EN_EQA_EXT_VALUE bits 0 and 1
    // are reserved, bit 2 (RX_TAPW_OVR) also overrides RX_TH_MON1 and bit 3
    // (RX_AFE_OFFSET_OVR) RX_TH_MON2. The vendor model still takes four
    // separate overrides.
    n += chk_range("RX_TH_MON1_OVR", RX_TH_MON1_OVR, 0, 0);
    n += chk_range("RX_TH_MON2_OVR", RX_TH_MON2_OVR, 0, 0);
    n += chk_range("RX_TAPW_OVR", RX_TAPW_OVR, 0, 1);
    n += chk_range("RX_AFE_OFFSET_OVR", RX_AFE_OFFSET_OVR, 0, 1);
    // not in UG1001: the TX buffer stays 32
    // words deep (address width 5)
    n += chk_range("TX_BUFFER_ADDR_WIDTH", TX_BUFFER_ADDR_WIDTH, 5, 5);
    n += pll_cfg1_errors(PLL_DIV_RESET);
    n += rx_buf_cfg_errors(RX_BUF_CFG_RESET);
    chk_stop(n, "the parameters");
  end : param_check

  // DS1001 Table 2.24: 001 near-end PCS, 010 near-end PMA, 100 far-end
  // PMA, 110 far-end PCS, the rest normal. Near-end PMA needs
  // TX_PMA_LOOPBACK != 0 (DS1001 Table 2.25). Near-end, the TX pins go to
  // the RX (PCS: with no CDR lock wait); far-end, the RX data to the TX.
  // Continuous assignments: no procedure, so no order with their readers.
  assign near_pcs      = (loopback_i == 3'b001);
  assign near_loopback = near_pcs || ((loopback_i == 3'b010) && (TX_PMA_LOOPBACK != 0));
  assign far_loopback  = (loopback_i == 3'b100) || (loopback_i == 3'b110);

  //#########################################################################
  // TX: fabric word in, serial line out
  //#########################################################################

  //=========================================================================
  // TX: 8b/10b encoder, pattern generator and elastic buffer, on TX_CLK_I
  //
  // The encoder runs all 8 lanes: lane i takes its running disparity from
  // lane i - 1, lane 0 from the last lane of the word before; RD+ after a
  // TX PCS reset. A bypassed byte moves the RD as if it were encoded. In
  // 16/32-bit mode the line takes the quarters / halves of TX_DATA_I in
  // turn (DS1001 2.5.5.1), so a lane sent takes its RD from lanes not
  // sent: encode in the fabric there, and repeat the word in every
  // quarter / half. The pattern generator works the same way, on words.
  //=========================================================================
  bit        tx_rd;
  bit [30:0] tx_prbs_lfsr;          // the PRBS, a word on each clock
  bit [79:0] tx_pat;                // the pattern word: PRBS or square wave
  bit        tx_err;                // TX_BUF_ERR_O: sticky until a TX PCS reset
  bit        tx_uflow;              // the serializer found the buffer empty, TX_CLK_I running
  real       tx_clk_t = -1.0e9;     // the last TX_CLK_I edge
  bit        tx_ser_run;            // the serializer runs

  bit [79:0] tx_q[$];  // the elastic buffer, 1 << TX_BUFFER_ADDR_WIDTH words

  // Until the serializer runs (TX reset done), at most the newest half of
  // the buffer waits: a large TX reset time no longer overflows it
  localparam int TX_BUF_START = (1 << TX_BUFFER_ADDR_WIDTH) / 2;

  // DS1001 Tables 2.34 and 2.52: 001 PRBS-7, 010 PRBS-15; TX 110 a 2-UI
  // square wave, 111 half a word high, half low. As the vendor model, also
  // 011 PRBS-23, 100 PRBS-31 (reserved in DS1001). TX 101 sends data, RX 101
  // to 111 check nothing: a code neither defines gives a $warning, once.
  bit [1:0] prbs_warned;

  task automatic prbs_sel_check(bit [2:0] sel, int side);
    if (((side == 0) ? (sel == 3'b101) : (sel > 3'b100)) && !prbs_warned[side]) begin
      prbs_warned[side] = HI;
      $warning("%m: %s_PRBS_SEL_I = %b is reserved (DS1001 Table %s)", (side == 0) ? "TX" : "RX", sel,
               (side == 0) ? "2.34" : "2.52");
    end
  endtask

  // TX_BUF_ERR_O: an overflow here, or an underflow the serializer saw;
  // sticky, and the buffer stops. One driver, non-blocking: the fabric
  // samples it on this edge.
  always @(posedge clk_core_tx_i or negedge tx_pcs_rst_n) begin : tx_buf
    bit [10:0] enc;
    bit [ 7:0] byte_v;
    bit [79:0] word_v;
    bit [30:0] st;
    bit        rd_v, rd_last;
    bit [63:0] src_data;
    bit [ 7:0] src_k;
    if (!tx_pcs_rst_n) begin
      tx_q.delete();
      tx_rd         = HI;
      tx_prbs_lfsr  = '1;
      tx_pat        = '1;
      tx_err        = LO;
      tx_uflow      = LO;
      tx_buf_err_o <= LO;
    end
    else begin
      tx_clk_t = now_ns();
      src_data = far_loopback ? rx_data_o : tx_data_i;
      src_k    = far_loopback ? rx_char_is_k_o : tx_char_is_k_i;

      rd_v    = tx_rd;
      rd_last = tx_rd;
      for (int i = 0; i < 8; i++) begin
        byte_v = src_data[i*8+:8];
        if (tx_char_dispmode_i[i]) begin
          rd_v = tx_char_dispval_i[i];  // DS1001 Table 2.30, 1x: DISPVAL is the RD before the byte
        end
        enc = enc8b10b(byte_v, src_k[i], rd_v);
        if (!tx_8b10b_en_i || tx_8b10b_bypass_i[i]) begin
          word_v[i*10+:10] = {tx_char_dispmode_i[i], tx_char_dispval_i[i], byte_v};  // DS1001 Fig. 2.34: bit 9 DISPMODE, bit 8 DISPVAL
        end
        else begin
          word_v[i*10+:10] = enc[9:0];
        end
        rd_v = enc[10];
        if (i == TX_BYTES - 1) begin
          rd_last = rd_v;
        end
      end
      tx_rd = rd_last;

      // the pattern: 80 bits from the PRBS, which moves on by a word
      prbs_sel_check(tx_prbs_sel_i, 0);
      unique case (tx_prbs_sel_i)
        3'b001, 3'b010, 3'b011, 3'b100: begin
          st = tx_prbs_lfsr;
          for (int b = 0; b < 80; b++) begin
            st        = prbs_next(st, tx_prbs_sel_i);
            tx_pat[b] = st[0];
            if (b == TX_WORD_BITS - 1) begin
              tx_prbs_lfsr = st;
            end
          end
          tx_pat[0] = tx_pat[0] ^ tx_prbs_force_err_i;  // a wrong first bit each clock it is high
          word_v    = tx_pat;
        end
        3'b110: begin
          tx_pat = {40{2'b10}};
          word_v = tx_pat;
        end
        3'b111: begin
          for (int b = 0; b < TX_WORD_BITS; b++) begin
            tx_pat[b] = (b >= TX_WORD_BITS / 2);
          end
          word_v = tx_pat;
        end
        default: begin
        end
      endcase

      if (tx_uflow) begin
        tx_err = HI;
      end
      if (!tx_err) begin
        if (tx_q.size() < (1 << TX_BUFFER_ADDR_WIDTH)) begin
          tx_q.push_back(word_v);
        end
        else begin
          tx_err = HI;
          if (BHV_VERBOSE) begin
            $display("[%0t] %m: TX elastic buffer overflow", $time);
          end
        end
      end
      if (!tx_ser_run) begin
        while (tx_q.size() > TX_BUF_START) begin
          void'(tx_q.pop_front());
        end
      end
      tx_buf_err_o <= tx_err;
    end
  end

  //=========================================================================
  // TX serializer: one bit a UI on the line (CDR_MODEL = FAST, ACCURATE),
  // or one word a word time on the side channel (NONE)
  //=========================================================================
  bit [79:0] tx_shift;
  int        tx_bit_idx;
  bit        tx_bit;
  int        tx_rot;      // words sent since the start, mod 8
  bit        tx_starved;  // the buffer ran empty with TX_CLK_I stopped

  // the RX pads: the RX pins, or in near-end loopback the TX pins
  bit rx_pad_p;
  bit rx_pad_n;

  // the TX pins, N first: in CDR_MODEL = NONE, P clocks N. Electrical idle
  // is 0/0 and power down 1/1 on the pins: P = N, no X or Z.
  task automatic tx_line(logic p, logic n);
    TX_SERIO_N_B = n;
    TX_SERIO_P_B = p;
    if (near_loopback) begin
      rx_pad_n = n;
      rx_pad_p = p;
    end
  endtask

  always @(pll_locked or tx_pma_rst_n or tx_resetdone_o) begin : tx_run
    tx_ser_run = pll_locked & tx_pma_rst_n & tx_resetdone_o;
  end

  // The next word on the line: the buffer's front word; in 16/32-bit mode
  // its quarters / halves in turn, the second first. Zeros while the
  // buffer is empty, and after TX_BUF_ERR_O. Empty with TX_CLK_I running
  // is an underflow; with it stopped the words come back once two wait.
  task automatic tx_next_word(output bit [79:0] w);
    int q;
    w = '0;
    if (!tx_pcs_rst_n) begin
      tx_starved = TRUE;
      tx_rot     = 0;
    end
    else if (tx_err || tx_uflow) begin
    end
    else if ((tx_q.size() != 0) && !(tx_starved && (tx_q.size() < 2))) begin
      tx_starved = FALSE;
      q          = (TX_BYTES == 8) ? 0 : ((tx_rot + 1) % (8 / TX_BYTES));
      w          = tx_q.pop_front() >> (q * TX_WORD_BITS);
      tx_rot     = (tx_rot + 1) % 8;
    end
    else if (!tx_starved && ((now_ns() - tx_clk_t) < 2.0 * TX_WORD_BITS * ui)) begin
      tx_uflow = HI;
      if (BHV_VERBOSE) begin
        $display("[%0t] %m: TX elastic buffer underflow", $time);
      end
    end
    else begin
      tx_starved = TRUE;
    end
  endtask

  // the line: power down 1/1, electrical idle 0/0 (P = N, the same on every
  // simulator), else the bit
  task automatic tx_drive(bit b);
    if (!tx_powerdown_n_i) begin
      tx_line(1'b1, 1'b1);
    end
    else if (tx_elec_idle_i) begin
      tx_line(1'b0, 1'b0);
    end
    else begin
      tx_line(b ^ tx_polarity_i, ~(b ^ tx_polarity_i));
    end
  endtask

  // CDR_MODEL = NONE: this BFM's ID, and its peer's, the TX at the far end
  // of the RX pins. Both are set once, at the start (enumeration), and
  // survive every reset. One variable, so no type of its own.
  // verilog_lint: waive typedef-structs-unions
  struct packed {
    int my_id;
    int peer_id;
  } cdr_none = '1;  // -1, -1: none yet

  initial if (CDR_MODEL == NONE) begin
    cdr_none.my_id = cdr_none_new_id(TX_BYTES);
  end

  // the next bit or word time on an absolute grid from t0: it keeps pace
  // with PLL_CLK_O at any UI, also one the time precision can't hold
  task automatic tx_grid_wait(inout real t0, inout real step, inout longint k, input real now_step);
    if (now_step != step) begin  // a new rate: a new grid
      t0   = t0 + k * step;
      step = now_step;
      k    = 0;
    end
    k++;
    #((t0 + k * step - now_ns()) * 1ns);
  endtask

  // CDR_MODEL = FAST, ACCURATE: a bit a UI on the line
  initial if (CDR_MODEL != NONE) begin : tx_bit_serializer
    real    t0, step;
    longint k;
    forever begin
      tx_bit_idx = 0;
      tx_starved = TRUE;
      tx_rot     = 0;
      tx_line(LO, LO);
      wait (tx_ser_run && (ui > 0.0));
      t0   = now_ns();
      step = ui;
      k    = 0;
      while (tx_ser_run) begin
        tx_grid_wait(t0, step, k, ui);
        if (tx_bit_idx == 0) begin
          tx_next_word(tx_shift);
        end
        tx_bit     = tx_shift[tx_bit_idx];
        tx_bit_idx = (tx_bit_idx + 1) % TX_WORD_BITS;
        tx_drive(tx_bit);
      end
    end
  end

  // CDR_MODEL = NONE. Enumeration first: once, from 1 ns, after every BFM
  // took its ID, a DDR SPI tells the far end who this TX is: a start bit
  // (1), then the ID, LSB first, on N; each bit clocked by an edge of P
  // half a ns later. Then a word a word time, posted as this TX's last
  // word and counted at its start; P and N stay quiet.
  initial if (CDR_MODEL == NONE) begin : tx_none_serializer
    bit [CDR_NONE_ID_BITS:0] frame;
    bit [79:0]               w;
    real                     t0, step;
    longint                  k;
    tx_line(LO, LO);   // electrical idle until the ID goes out
    #1.0ns;
    // read the ID only now: at time 0 its initial block may not have run yet
    frame = {CDR_NONE_ID_BITS'(cdr_none.my_id), HI};
    for (int i = 0; i <= CDR_NONE_ID_BITS; i++) begin
      tx_line(TX_SERIO_P_B, frame[i]);
      #0.5ns;
      tx_line(~TX_SERIO_P_B, frame[i]);
      #0.5ns;
    end
    tx_line(TX_SERIO_P_B, LO);

    forever begin
      tx_starved = TRUE;
      tx_rot     = 0;
      wait (tx_ser_run && (ui > 0.0));
      t0   = now_ns();
      step = ui;
      k    = 0;
      tx_grid_wait(t0, step, k, ui);  // the first word a UI in, as the bits'
      t0   = now_ns();
      step = ui * TX_WORD_BITS;
      k    = 0;
      while (tx_ser_run) begin
        tx_next_word(w);
        tx_shift = w;
        if (!tx_elec_idle_i && tx_powerdown_n_i) begin
          cdr_none_last[cdr_none.my_id] = w ^ {80{tx_polarity_i}};
          cdr_none_words[cdr_none.my_id]++;
        end
        tx_grid_wait(t0, step, k, ui * TX_WORD_BITS);
      end
    end
  end

  //#########################################################################
  // RX: serial line in, fabric word out
  //#########################################################################

  //=========================================================================
  // RX: electrical-idle detector
  //=========================================================================
  // the RX pins, unless near-end loopback: then tx_line() drives the pads.
  // N first: in CDR_MODEL = NONE, P clocks N. X and Z are 0 on the pads.
  always @(RX_SERIO_P_B or RX_SERIO_N_B or near_loopback) begin : rx_pins
    if (!near_loopback) begin
      rx_pad_n = RX_SERIO_N_B;
      rx_pad_p = RX_SERIO_P_B;
    end
  end

  // Idle: P = N for EI_WINDOW_UI, as a TX in electrical idle (0/0) or power
  // down (1/1) drives them; X or Z from other drivers read 0 on the pads
  // (DS1001 2.5.6.2 gives no criterion). Data keeps P and N apart, so no run
  // length looks idle.
  // NONE has no bits on the pins: there, idle is no word for EI_WINDOW_UI
  // (rx_none_words).
  localparam real EI_WINDOW_UI = (CDR_MODEL == NONE) ? 200.0 : 20.0;

  bit  rx_ei_filt  = HI;  // idle, filtered
  bit  rx_ei_quiet = HI;  // P = N, or NONE: since rx_ei_deadline - window
  real rx_ei_deadline;

  // RX_EI_EN_O, on the reference clock (DS1001 gives no clock for it): idle
  // for RX_EI_BW_SEL clocks (1 to 8; the field: DS1001 Table 2.43);
  // RX_EI_BIAS = 0 turns the detector off.
  int rx_ei_run;

  always @(posedge clk_ref_i) begin : rx_ei_out
    int n;
    n         = (int'(RX_EI_BW_SEL) > 8) ? 8 : (RX_EI_BW_SEL == 0) ? 1 : int'(RX_EI_BW_SEL);
    rx_ei_run = !rx_ei_filt ? 0 : (rx_ei_run < 8) ? rx_ei_run + 1 : 8;
    rx_ei_en_o <= rx_en_ei_detector_i && (RX_EI_BIAS != 0) && (rx_ei_run >= n);
  end

  always @(rx_pad_p or rx_pad_n) begin : rx_ei_line
    if (CDR_MODEL != NONE) begin
      if (rx_pad_p != rx_pad_n) begin
        rx_ei_filt  = LO;
        rx_ei_quiet = FALSE;
      end
      else if (!rx_ei_quiet) begin
        rx_ei_quiet    = TRUE;
        rx_ei_deadline = now_ns() + (EI_WINDOW_UI * ui);
      end
    end
  end

  // A wait to the deadline, checked again after it (the deadline moves with
  // the line). Under half a time step to go, the wait rounds to #0: no time
  // passes, and that counts as the deadline, so it never loops at #0, at any
  // time precision. (One whole-window wait in fork/join_any with disable fork
  // would need no remainder, but crashes the XSIM 2026.1 engine.)
  always begin : ei_watchdog
    real t, d;
    if (!rx_ei_filt && rx_ei_quiet) begin
      t = now_ns();
      d = rx_ei_deadline;
      if (t >= d) begin
        rx_ei_filt = HI;
      end
      else begin
        #((d - t) * 1ns);  // then again: it may have moved
        // under half a time step to go, the wait was #0: that is the deadline
        if ((now_ns() == t) && (rx_ei_deadline == d) && rx_ei_quiet) begin
          rx_ei_filt = HI;
        end
      end
    end
    else begin
      @(rx_ei_filt or rx_ei_quiet);
    end
  end

  //=========================================================================
  // RX: deserializer, one bit at a time, from any of the three receivers
  // below: comma alignment, slide, PRBS check, words of RX_BYTES symbols
  //=========================================================================
  bit [ 9:0] rx_shift;
  int        rx_bit_cnt;    // bits of the symbol so far; -1 after a bit slip
  int        rx_sym_cnt;
  bit        rx_drop_sym;   // the next symbol is dropped: a lane correction
  bit [79:0] rx_word;       // being filled
  bit [81:0] rx_word_q[$];  // complete, for the recovered clock (rx_raw_t: Icarus 13.0 has no queue of structs)
  rx_raw_t   rx_word_c;     // the word on the recovered clock
  event      rx_word_done;  // a word went into rx_word_q

  // bit by bit; the outputs take them on CLK_CORE_RX_I (rx_status), each
  // through a copy by non-blocking assignment: a bit at the clock edge
  // waits for the next clock, in any process order. Counts, not flags
  // rx_status clears: one writer each.
  bit        rx_aligned;     // RX_BYTE_IS_ALIGNED_O
  int        rx_realign_n;   // RX_BYTE_REALIGN_O: the alignment moved
  int        rx_prbs_err_n;  // RX_PRBS_ERR_O: a word with PRBS errors
  bit        rx_aligned_q;
  int        rx_realign_q, rx_prbs_err_q;
  always @(rx_aligned) rx_aligned_q <= rx_aligned;
  always @(rx_realign_n) rx_realign_q <= rx_realign_n;
  always @(rx_prbs_err_n) rx_prbs_err_q <= rx_prbs_err_n;

  int        rx_bits_seen;

  //-------------------------------------------------------------------------
  // Comma alignment, a word at a time (DS1001 Figures 2.40, 2.41; DS1001
  // gives no rule, this is the model's):
  // - hunt: 16 words with a comma on the symbol boundary and none off it;
  //   a comma off it slips the boundary a bit later, then 16 words pause;
  // - then the next such word: a comma in a lane ALIGN_COMMA_WORD does not
  //   allow drops a symbol (RX_BYTE_REALIGN_O), and the hunt starts over;
  //   else RX_BYTE_IS_ALIGNED_O, locked;
  // - locked: a comma off the boundary starts the hunt over
  //   (RX_BYTE_REALIGN_O); a comma in another lane is not corrected.
  // RX_MCOMMA/PCOMMA_ALIGN_I (each through its synchronizer, below) both
  // low, or the PRBS checker on, freeze the alignment; RX_COMMA_DETECT_EN_I low ends it. Decoded data holds until
  // locked, and in slide mode: bypass the decoder there.
  // Slide mode (RX_SLIDE_MODE != 0, RX_COMMA_DETECT_EN_I high): no
  // automatic alignment. An RX_SLIDE_I strobe drops a symbol (bit 1), and
  // slips a bit (bit 0) if 16 words passed since the last strobe.
  //-------------------------------------------------------------------------
  localparam int AL_OFF    = 0;  // alignment off, or frozen
  localparam int AL_HUNT   = 1;  // counting commas on the boundary
  localparam int AL_PAUSE  = 2;  // after a bit slip
  localparam int AL_LANE   = 3;  // the next comma picks the lane
  localparam int AL_LOCK   = 4;
  localparam int AL_MANUAL = 5;  // slide mode

  localparam bit [9:0] COMMA_MASK = ALIGN_COMMA_ENABLE;
  // ALIGN_COMMA_WORD: an aligned comma sits in any lane (00), an even
  // lane (01), or lane 0 or 4 (1x); these lanes it must not sit in
  localparam bit [7:0] COMMA_BAD_LANES = (ALIGN_COMMA_WORD == 2'b00) ? 8'h00 :
                                         (ALIGN_COMMA_WORD == 2'b01) ? 8'hAA : 8'hEE;

  int       rx_al_mode;
  int       rx_al_cnt;
  bit       rx_m_on, rx_m_off;  // this word: a minus comma on the boundary, off it
  bit       rx_p_on, rx_p_off;  // ... a plus comma
  bit [7:0] rx_m_lanes;         // ... the lanes of those on it
  bit [7:0] rx_p_lanes;
  bit       rx_slide_req;       // an RX_SLIDE_I strobe waits

  // RX_MCOMMA_ALIGN_I and RX_PCOMMA_ALIGN_I reach the aligner each on its
  // own path: a port flop of CLK_CORE_RX_I, then 2 flops of the recovered
  // clock (a word each here). The first of the 2 takes a port flop that
  // changed since the last word, or keeps the old value a word longer, at
  // random and for each pin on its own (+serdes_comma_sync_skew=0: always
  // takes it). So a design that drives both from one flop sees, for a word,
  // one enable on and the other still off; and the aligner follows a pin 3
  // to 4 words late. (+serdes_comma_sync_skew: our name, like
  // +serdes_rx_pol_lat.)
  bit       rx_m_port, rx_p_port;  // the port flops
  bit [1:0] rx_m_sync, rx_p_sync;  // the recovered-clock flops, [1] to the aligner
  bit       rx_sync_skew = TRUE;

  initial begin : rx_comma_sync_cfg
    int v;
    v = 1;
    void'($value$plusargs("serdes_comma_sync_skew=%d", v));
    rx_sync_skew = (v != 0);
  end

  always @(posedge clk_core_rx_i or negedge rx_pcs_rst_n) begin : rx_comma_port
    if (!rx_pcs_rst_n) begin
      rx_m_port <= LO;
      rx_p_port <= LO;
    end
    else begin
      rx_m_port <= rx_mcomma_align_i;
      rx_p_port <= rx_pcomma_align_i;
    end
  end

  // the first synchronizer flop: the port flop, or, on a change, maybe its old value
  function automatic bit rx_sync_take(bit port, bit first);
    return (rx_sync_skew && (port != first) && ($urandom_range(1) != 0)) ? first : port;
  endfunction

  //-------------------------------------------------------------------------
  // PRBS checker (DS1001 Table 2.52), a word at a time: once a word not 0
  // is predicted bit for bit from the bits before it, the PRBS locks and
  // runs on its own, for good. Then each word with an error counts one,
  // up to 0x7FFF, and flags RX_PRBS_ERR_O. PRBS-23/31 need 32 or 64 bits.
  // While it runs (001 to 100), comma alignment holds.
  //-------------------------------------------------------------------------
  bit [30:0] rx_prbs_lfsr = 31'h7FFF_FFFF;
  bit        rx_prbs_synced;
  int        rx_prbs_err_cnt;  // the error count, words
  int        rx_prbs_nbits;    // bits taken since the start, to 200
  bit        rx_prbs_wbad;     // this word: a bit not as predicted
  bit        rx_prbs_wnz;      // ... a 1
  bit [ 2:0] rx_prbs_sel_d;    // the PRBS the checker is synced to

  function automatic bit rx_prbs_on();
    return (rx_prbs_sel_i != 3'b000) && (rx_prbs_sel_i <= 3'b100);
  endfunction

  function automatic bit rx_prbs_check();
    return rx_prbs_on() && ((rx_prbs_sel_i <= 3'b010) || (RX_BYTES > 2));
  endfunction

  // the PRBS checker starts over: a stop, or a new PRBS
  task automatic rx_prbs_reset();
    rx_prbs_lfsr    = 31'h7FFF_FFFF;
    rx_prbs_synced  = FALSE;
    rx_prbs_nbits   = 0;
    rx_prbs_wbad    = LO;
    rx_prbs_wnz     = LO;
  endtask

  bit  rx_word_started;  // the counters are set, since the last stop
  real rx_bit_t;         // the centre of the bit going in

  // The counters at an RX start: in phase with PLL_CLK_O, whose TX sends
  // its words a UI after it rises; so the CDR models start alike, and a
  // loopback without delay needs no bit slip. The word counter is random
  // with BHV_RX_WORD_PHASE_RANDOM.
  task automatic rx_word_start();
    int k;
    if (!rx_word_started) begin
      k = 0;
      if (pll_rise_t >= 0.0 && ui > 0.0) begin
        k = int'($floor((rx_bit_t - pll_rise_t) / ui)) - 1;
        k = ((k % (10 * RX_BYTES)) + 10 * RX_BYTES) % (10 * RX_BYTES);
      end
      rx_bit_cnt      = k % 10;
      rx_sym_cnt      = BHV_RX_WORD_PHASE_RANDOM ? int'($urandom_range(RX_BYTES - 1)) : k / 10;
      rx_word_started = TRUE;
    end
  endtask

  // the aligner, at the end of a word
  task automatic rx_align_step(bit m_en, bit p_en);
    bit       good, found;
    bit [7:0] lanes;
    good  = (m_en && rx_m_on && !rx_m_off) || (p_en && rx_p_on && !rx_p_off);
    found = (m_en && (rx_m_on || rx_m_off)) || (p_en && (rx_p_on || rx_p_off));
    lanes = ((m_en && rx_m_on && !rx_m_off) ? rx_m_lanes : 8'h00) |
            ((p_en && rx_p_on && !rx_p_off) ? rx_p_lanes : 8'h00);
    if (!rx_pcs_rst_n || !rx_comma_detect_en_i) begin
      rx_al_mode = AL_OFF;
      rx_aligned = LO;
    end
    else begin
      unique case (rx_al_mode)
        AL_OFF: begin
          if (RX_SLIDE_MODE != 0) begin
            rx_al_mode = AL_MANUAL;
            rx_al_cnt  = 0;
            rx_aligned = LO;
          end
          else if (m_en || p_en) begin
            rx_al_mode = AL_HUNT;
            rx_al_cnt  = 0;
            rx_aligned = LO;
          end
        end
        AL_HUNT: begin
          if (!m_en && !p_en) begin
            rx_al_mode = AL_OFF;
          end
          else if (good) begin
            rx_al_cnt++;
            if (rx_al_cnt == 16) begin
              rx_al_mode = AL_LANE;
            end
          end
          else if (found) begin
            rx_bit_cnt--;  // the boundary a bit later
            rx_al_mode = AL_PAUSE;
            rx_al_cnt  = 0;
          end
        end
        AL_PAUSE: begin
          rx_al_cnt++;
          if (rx_al_cnt == 16) begin
            rx_al_mode = AL_HUNT;
            rx_al_cnt  = 0;
          end
        end
        AL_LANE: begin
          if (!m_en && !p_en) begin
            rx_al_mode = AL_OFF;
          end
          else if (good && ((lanes & COMMA_BAD_LANES) != 8'h00)) begin
            rx_drop_sym     = TRUE;
            rx_realign_n++;
            rx_al_mode      = AL_HUNT;
            rx_al_cnt       = 0;
            if (BHV_VERBOSE) begin
              $display("[%0t] %m: RX comma in a wrong lane: a symbol dropped", $time);
            end
          end
          else if (good) begin
            rx_aligned = HI;
            rx_al_mode = AL_LOCK;
            if (BHV_VERBOSE) begin
              $display("[%0t] %m: RX byte alignment acquired", $time);
            end
          end
          else if (found) begin
            rx_al_mode = AL_HUNT;
            rx_al_cnt  = 0;
          end
        end
        AL_LOCK: begin
          if (!m_en && !p_en) begin
            rx_al_mode = AL_OFF;  // frozen: RX_BYTE_IS_ALIGNED_O stays
          end
          else if (found && !good) begin
            rx_aligned      = LO;
            rx_realign_n++;
            rx_al_mode      = AL_HUNT;
            rx_al_cnt       = 0;
            if (BHV_VERBOSE) begin
              $display("[%0t] %m: RX comma off the boundary: alignment lost", $time);
            end
          end
        end
        default: begin  // AL_MANUAL
          if (rx_slide_req) begin
            if (RX_SLIDE_MODE[0] && (rx_al_cnt == 0)) begin
              rx_bit_cnt--;
            end
            if (RX_SLIDE_MODE[1]) begin
              rx_drop_sym = TRUE;
            end
            rx_al_cnt = (rx_al_cnt + 1) % 16;
          end
          else if (rx_al_cnt != 0) begin
            rx_al_cnt = (rx_al_cnt + 1) % 16;
          end
        end
      endcase
    end
    rx_slide_req = FALSE;
  endtask

  // A word is complete: out to the recovered clock, with what the aligner
  // lets through. Through: locked, alignment off, frozen once aligned, or
  // slide mode; decoded: not in slide mode. Then the aligner, the PRBS.
  task automatic rx_word_end();
    rx_raw_t w;
    bit      m_en, p_en, open;
    rx_m_sync = {rx_m_sync[0], rx_sync_take(rx_m_port, rx_m_sync[0])};
    rx_p_sync = {rx_p_sync[0], rx_sync_take(rx_p_port, rx_p_sync[0])};
    m_en   = rx_m_sync[1] && !rx_prbs_on();
    p_en   = rx_p_sync[1] && !rx_prbs_on();
    open   = !rx_comma_detect_en_i || (rx_al_mode == AL_LOCK) || ((rx_al_mode == AL_OFF) && rx_aligned);
    w.pass = open || (rx_al_mode == AL_MANUAL);
    w.open = open;
    w.sym  = rx_word;
    rx_word_q.push_back(w);
    ->rx_word_done;

    rx_align_step(m_en, p_en);
    rx_m_on    = FALSE;
    rx_m_off   = FALSE;
    rx_p_on    = FALSE;
    rx_p_off   = FALSE;
    rx_m_lanes = 8'h00;
    rx_p_lanes = 8'h00;

    if (rx_prbs_check()) begin
      if (!rx_prbs_synced) begin
        rx_prbs_synced = rx_prbs_wnz && !rx_prbs_wbad && (rx_prbs_nbits >= 31 + 10 * RX_BYTES);
      end
      else if (rx_prbs_wbad) begin
        rx_prbs_err_n++;
        if (rx_prbs_err_cnt < 32'h7FFF) begin
          rx_prbs_err_cnt++;
        end
      end
    end
    if (rx_prbs_cnt_reset_i) begin
      rx_prbs_err_cnt = 0;
    end
    rx_prbs_wbad = LO;
    rx_prbs_wnz  = LO;
  endtask

  task automatic rx_bit_in(bit b);
    bit [30:0] pred;
    rx_word_start();
    rx_bits_seen++;
    rx_shift = {b, rx_shift[9:1]};

    if (rx_prbs_sel_i != rx_prbs_sel_d) begin
      rx_prbs_reset();
      rx_prbs_sel_d = rx_prbs_sel_i;
      prbs_sel_check(rx_prbs_sel_i, 1);
    end
    if (rx_prbs_check()) begin
      // unlocked, the next bit from the bits received; locked, the PRBS
      // runs on its own: a line error is one wrong bit
      pred = prbs_next(rx_prbs_lfsr, rx_prbs_sel_i);
      if (pred[0] != b) begin
        rx_prbs_wbad = HI;
      end
      rx_prbs_lfsr = rx_prbs_synced ? pred : {rx_prbs_lfsr[29:0], b};
      rx_prbs_wnz  = rx_prbs_wnz | b;
      if (rx_prbs_nbits < 200) begin
        rx_prbs_nbits++;
      end
    end

    // a comma ends with this bit: on the symbol boundary, or off it
    if (rx_bits_seen >= 10) begin
      if ((rx_shift & COMMA_MASK) == (ALIGN_MCOMMA_VALUE & COMMA_MASK)) begin
        if (rx_bit_cnt == 9) begin
          rx_m_on                = TRUE;
          rx_m_lanes[rx_sym_cnt] = HI;
        end
        else begin
          rx_m_off = TRUE;
        end
      end
      if ((rx_shift & COMMA_MASK) == (ALIGN_PCOMMA_VALUE & COMMA_MASK)) begin
        if (rx_bit_cnt == 9) begin
          rx_p_on                = TRUE;
          rx_p_lanes[rx_sym_cnt] = HI;
        end
        else begin
          rx_p_off = TRUE;
        end
      end
    end

    if (rx_bit_cnt == 9) begin
      rx_bit_cnt = 0;
      if (rx_drop_sym) begin
        rx_drop_sym = FALSE;  // a lane correction: this symbol goes
      end
      else begin
        rx_word[rx_sym_cnt*10+:10] = rx_shift;
        if (rx_sym_cnt == (RX_BYTES - 1)) begin
          rx_sym_cnt = 0;
          rx_word_end();
        end
        else begin
          rx_sym_cnt++;
        end
      end
    end
    else begin
      rx_bit_cnt++;
    end
  endtask

  task automatic rx_bits_stop();
    rx_bit_cnt      = 0;
    rx_sym_cnt      = 0;
    rx_bits_seen    = 0;
    rx_word_started = FALSE;
    rx_drop_sym     = FALSE;
    rx_aligned      = LO;
    rx_al_mode      = AL_OFF;
    rx_al_cnt       = 0;
    rx_m_on         = FALSE;
    rx_m_off        = FALSE;
    rx_p_on         = FALSE;
    rx_p_off        = FALSE;
    rx_m_lanes      = 8'h00;
    rx_p_lanes      = 8'h00;
    rx_prbs_reset();
  endtask

  // RX PCS reset: the aligner and the PRBS checker start over
  always @(negedge rx_pcs_rst_n) begin : rx_pcs_reset
    rx_aligned      = LO;
    rx_al_mode      = AL_OFF;
    rx_al_cnt       = 0;
    rx_m_sync       = 2'b00;
    rx_p_sync       = 2'b00;
    rx_drop_sym     = FALSE;
    rx_prbs_err_cnt = 0;
    rx_prbs_reset();
  end

  always @(posedge rx_prbs_cnt_reset_i) begin
    rx_prbs_err_cnt = 0;
  end

  // RX_SLIDE_I, on CLK_CORE_RX_I: a rise is a strobe; one within 4 clocks
  // of the last is the same strobe (DS1001 Table 2.50 says RX_CLK_O and 11)
  bit rx_slide_d;
  int rx_slide_ext;

  always @(posedge clk_core_rx_i) begin : rx_slide_sample
    if (rx_slide_i && !rx_slide_d && (rx_slide_ext == 0)) begin
      rx_slide_req = TRUE;
      rx_slide_ext = 3;
    end
    else if (rx_slide_ext != 0) begin
      rx_slide_ext--;
    end
    rx_slide_d = rx_slide_i;
  end

  // RX_BYTE_IS_ALIGNED_O, RX_BYTE_REALIGN_O (a clock per move) and
  // RX_PRBS_ERR_O (a clock with an error since the clock before), on
  // CLK_CORE_RX_I. RX_BYTE_IS_ALIGNED_O tells of the aligner: it leads the
  // aligned data out by the RX buffer and BHV_RX_PIPE_STAGES. It crosses
  // from the recovered clock through 2 synchronizer flops of CLK_CORE_RX_I
  // before its port flop: 3 clocks.
  int       rx_realign_seen, rx_prbs_err_seen;  // the counts at the last clock
  bit [1:0] rx_aligned_s;                       // the synchronizer

  always @(posedge clk_core_rx_i or negedge rx_pcs_rst_n) begin : rx_status
    if (!rx_pcs_rst_n) begin
      rx_realign_seen       = rx_realign_q;
      rx_prbs_err_seen      = rx_prbs_err_q;
      rx_aligned_s         <= 2'b00;
      rx_byte_is_aligned_o <= LO;
      rx_byte_realign_o    <= LO;
      rx_prbs_err_o        <= LO;
    end
    else begin
      rx_aligned_s         <= {rx_aligned_s[0], rx_aligned_q};
      rx_byte_is_aligned_o <= rx_aligned_s[1];
      rx_byte_realign_o    <= (rx_realign_q != rx_realign_seen);
      rx_prbs_err_o        <= (rx_prbs_err_q != rx_prbs_err_seen);
      rx_realign_seen       = rx_realign_q;
      rx_prbs_err_seen      = rx_prbs_err_q;
    end
  end

  //=========================================================================
  // RX: the receivers, by CDR_MODEL. ACCURATE: a sampler every UI, steered
  // by a CDR loop. FAST: bits from the time between line edges, at the
  // ideal phase. NONE: whole words from the side channel.
  //=========================================================================
  real rx_last_sample_t;
  real rx_phase_adj;
  real rx_err;  // last phase error, for the waveform
  int  rx_lock_cnt;
  int  rx_bad_cnt;  // edges off the bit grid in a row
  bit  rx_cdr_locked_r;
  bit  rx_sampler_run;  // for event controls; a level: rx_run_now()

  // the receiver runs: from its inputs, not rx_sampler_run, which another
  // process sets a delta later
  function automatic bit rx_run_now();
    return pll_locked & rx_pma_rst_n & rx_cdr_rst_n & ~rx_ei_filt & rx_powerdown_n_i;
  endfunction

  always @(rx_cdr_locked_r or pll_locked or rx_pma_rst_n or rx_cdr_rst_n or rx_ei_filt or
           rx_powerdown_n_i) begin : rx_run
    rx_cdr_locked  = rx_cdr_locked_r | (RX_CDR_FORCE_LOCK != 0);
    rx_sampler_run = rx_run_now();
  end

  // a receiver stops: the deserializer and the CDR start over
  task automatic rx_stop();
    rx_bits_stop();
    rx_cdr_locked_r = LO;
    rx_lock_cnt     = 0;
    rx_bad_cnt      = 0;
    rx_phase_adj    = 0.0;
  endtask

  // BHV_CDR_LOCK_EDGES edges on the bit grid lock the CDR; as many off it
  // in a row lose the lock
  task automatic rx_lock_count();
    rx_bad_cnt = 0;
    if (rx_lock_cnt < BHV_CDR_LOCK_EDGES) begin
      rx_lock_cnt++;
    end
    else if (!rx_cdr_locked_r) begin
      rx_cdr_locked_r = HI;
      if (BHV_VERBOSE) begin
        $display("[%0t] %m: RX CDR locked", $time);
      end
    end
  endtask

  task automatic rx_bad_edge();
    rx_lock_cnt = 0;
    if (rx_bad_cnt < BHV_CDR_LOCK_EDGES) begin
      rx_bad_cnt++;
    end
    else if (rx_cdr_locked_r) begin
      rx_cdr_locked_r = LO;
      if (BHV_VERBOSE) begin
        $display("[%0t] %m: RX CDR lost lock", $time);
      end
    end
  endtask

  //-------------------------------------------------------------------------
  // RX polarity: RX_POLARITY_I acts on the line at once (DS1001 gives no
  // latency), or rx_pol_lat RX words later (+serdes_rx_pol_lat=N, run time,
  // every instance): a PHY that applies the inversion late, to test a MAC's
  // polarity detection against it. Counted in the deserializer's words
  // (rx_word_done, a word into rx_word_q), the same for every CDR_MODEL
  //-------------------------------------------------------------------------
  int   rx_pol_lat = 0;
  bit   rx_pol_d[$];         // RX_POLARITY_I, one entry a word
  bit   rx_pol_late = LO;
  logic rx_pol_eff;          // what the samplers apply

  initial begin : rx_pol_cfg
    void'($value$plusargs("serdes_rx_pol_lat=%d", rx_pol_lat));
    if (rx_pol_lat < 0) begin
      rx_pol_lat = 0;
    end
    if (rx_pol_lat > 0) begin
      $display("%m: RX_POLARITY_I applies %0d RX words late (+serdes_rx_pol_lat)", rx_pol_lat);
    end
  end : rx_pol_cfg

  always @(rx_word_done) begin : rx_pol_delay
    if (rx_pol_lat > 0) begin
      rx_pol_d.push_back(rx_polarity_i);
      if (rx_pol_d.size() > rx_pol_lat) begin
        rx_pol_late = rx_pol_d.pop_front();
      end
    end
  end : rx_pol_delay

  assign rx_pol_eff = (rx_pol_lat == 0) ? rx_polarity_i : rx_pol_late;

  //-------------------------------------------------------------------------
  // CDR_MODEL = ACCURATE: a sampler every UI, steered by a CDR loop
  //-------------------------------------------------------------------------
  always @(rx_pad_p) begin : rx_cdr_phase_detector
    real e;
    if (CDR_MODEL == ACCURATE) begin
      if (rx_sampler_run && (ui > 0.0)) begin
        e = now_ns() - (rx_last_sample_t + (ui / 2.0));
        while (e > ui / 2.0) begin
          e = e - ui;
        end
        while (e <= -ui / 2.0) begin
          e = e + ui;
        end

        rx_err       = e;
        rx_phase_adj = rx_phase_adj + e * BHV_CDR_KP;

        if ((e < ui / 4.0) && (e > -ui / 4.0)) begin
          rx_lock_count();
        end
        else begin
          rx_bad_edge();
        end
      end
    end
  end

  initial if (CDR_MODEL == ACCURATE) begin : rx_accurate_sampler
    real step, x;
    bit  fresh;
    fresh = TRUE;
    forever begin
      if (rx_sampler_run && (ui > 0.0)) begin
        if (fresh && (pll_rise_t >= 0.0)) begin  // a start: mid-bit on the PLL_CLK_O grid
          x = (now_ns() - pll_rise_t) / ui;
          #(($floor(x - 0.5) + 1.5 - x) * ui * 1ns);
        end
        fresh = FALSE;
        step  = ui + rx_phase_adj;
        if (step < (ui / 8.0)) begin
          step = ui / 8.0;
        end
        if (step > (ui * 2.0)) begin
          step = ui * 2.0;
        end
        rx_phase_adj = 0.0;
        #(step * 1ns);
        rx_last_sample_t = now_ns();
        rx_bit_t         = now_ns();
        rx_bit_in(rx_pad_p ^ rx_pol_eff);
      end
      else begin
        rx_stop();
        fresh = TRUE;
        @(rx_sampler_run or pll_locked);
      end
    end
  end

  //-------------------------------------------------------------------------
  // CDR_MODEL = FAST: an ideal sampler. Bit centres on a grid of UIs, taken
  // in bulk at each line edge, or after a word without one (the timeout).
  // One process owns both, and all the state below. An edge within UI/4
  // of the grid moves the
  // grid to it (the CDR, at once); others, like a glitch, do not, until
  // the lock is lost: then the next edge starts a new grid. 8b/10b runs
  // are 5 bits at most, so a word is late by 5 UI at most. At a stop
  // (electrical idle) the bits up to it are taken first, as ACCURATE's
  // sampler does.
  //-------------------------------------------------------------------------
  real rx_fast_grid_t = -1.0;  // a bit boundary; < 0: none yet
  int  rx_fast_grid_n;         // bits taken since it
  bit  rx_fast_level;          // the line since the last edge
  real rx_fast_x;              // now, in UI since the grid
  bit  rx_fast_prov;           // the grid is the timeout's, not an edge's

  // the bits whose centres lie before now
  task automatic rx_fast_take();
    int n;
    rx_fast_x = (now_ns() - rx_fast_grid_t) / ui;
    n         = int'($ceil(rx_fast_x - 0.5));
    for (int i = rx_fast_grid_n; i < n; i++) begin
      rx_bit_t = rx_fast_grid_t + (i + 0.5) * ui;
      rx_bit_in(rx_fast_level ^ rx_pol_eff);
    end
    rx_fast_grid_n = n;
  endtask

  // a stop: the bits up to now, then the receiver starts over
  task automatic rx_fast_stop();
    if ((rx_fast_grid_t >= 0.0) && (ui > 0.0)) begin
      rx_fast_take();
    end
    rx_fast_grid_t = -1.0;
    rx_fast_prov   = FALSE;
    rx_stop();
  endtask

  // a line edge: the bits up to it, then the grid (the CDR)
  task automatic rx_fast_edge();
    real x;
    if (rx_fast_grid_t >= 0.0) begin
      rx_fast_take();
      x = rx_fast_x;
      if (rx_fast_prov) begin  // the timeout's grid: the first edge sets it
        rx_fast_grid_t = now_ns();
        rx_fast_grid_n = 0;
        rx_fast_prov   = FALSE;
      end
      else if ((x - $floor(x + 0.5) < 0.25) && (x - $floor(x + 0.5) > -0.25)) begin
        rx_fast_grid_t = now_ns();
        rx_fast_grid_n = 0;
        rx_lock_count();
      end
      else begin
        rx_bad_edge();
        if (!rx_cdr_locked_r && (rx_bad_cnt >= BHV_CDR_LOCK_EDGES)) begin
          rx_fast_grid_t = now_ns();  // lost: a new grid from here
          rx_fast_grid_n = 0;
          rx_bad_cnt     = 0;
        end
      end
    end
    else begin
      rx_fast_grid_t = now_ns();
      rx_fast_grid_n = 0;
    end
    rx_fast_level = rx_pad_p;
  endtask

  // still since t0 for a word: half a UI short of it, so the times'
  // rounding can't decide
  function automatic bit rx_fast_still(real t0);
    return (now_ns() - t0) >= (10 * RX_BYTES - 0.5) * ui;
  endfunction

  // A line without edges for a word: the bits up to now, as ACCURATE's sampler takes them, so the recovered
  // clock runs on and the RX buffer doesn't underflow. With no grid yet (a
  // start on a still line), one from t0, until the first edge. A peer TX in
  // reset can put out such a line.
  task automatic rx_fast_quiet(real t0);
    if (rx_fast_grid_t < 0.0) begin
      rx_fast_grid_t = t0;
      rx_fast_grid_n = 0;
      rx_fast_level  = rx_pad_p;
      rx_fast_prov   = TRUE;
    end
    rx_fast_take();
  endtask

  // The receiver, one process: a line edge, a start or stop, and the
  // timeout, with no fork and no delay. The timeout is PLL_CLK_O: at each
  // rise, a line still for a word (t0: the last edge or the start) gives
  // its bits. An edge after such a still line gives them first too, so an
  // edge and a rise at the same time end the same in either order.
  initial if (CDR_MODEL == FAST) begin : rx_fast_rx
    real t0;
    bit  lvl, ran;
    ran = FALSE;
    forever begin
      @(rx_pad_p or rx_sampler_run or posedge clk_core_pll_o);
      if (!rx_sampler_run || (ui <= 0.0)) begin
        if (ran) begin
          rx_fast_stop();
          ran = FALSE;
        end
      end
      else if (!ran) begin  // a start
        ran = TRUE;
        t0  = now_ns();
        lvl = rx_pad_p;
      end
      else if (rx_pad_p != lvl) begin  // an edge
        if ((rx_fast_grid_t < 0.0) && rx_fast_still(t0)) begin
          rx_fast_quiet(t0);
        end
        rx_fast_edge();
        lvl = rx_pad_p;
        t0  = now_ns();
      end
      else if (rx_fast_still(t0)) begin  // a PLL_CLK_O rise on a still line
        rx_fast_quiet(t0);
      end
    end
  end

  //-------------------------------------------------------------------------
  // CDR_MODEL = NONE. Enumeration first: after the start bit, the next
  // CDR_NONE_ID_BITS edges of P clock the peer's ID in from N, for good;
  // not gated by resets or idle, it comes once, before the PLLs lock. Then
  // the peer's words come through the package: at each count of
  // cdr_none_words[peer] a word starts, and this RX reads it from
  // cdr_none_last[peer]; any number of receivers can listen to one TX.
  // Each word is handed to the deserializer as a line would: the bits up
  // to the next word boundary of the comma alignment when that boundary
  // passes, the rest when the next word starts, or half a UI after the
  // word ends if none does (idle). So the latency is a line's at any
  // alignment phase, with no wire delay. TX and RX words must be as wide.
  // P and N are quiet then: an edge on P is a glitch on the line, like the
  // testbench's flip, and inverts the bits it covers.
  //-------------------------------------------------------------------------
  real       rx_none_word_t = -1.0;  // the last word started here
  bit [79:0] rx_none_flips;          // the bits a glitch inverted since
  real       rx_none_glitch_t;       // a glitch started here
  bit        rx_none_glitch;         // ... and is on
  bit        rx_none_open;           // a word started at rx_none_word_t

  // the TX this RX hears: the peer, or with PMA loopback itself
  function automatic int rx_none_peer();
    return near_loopback ? cdr_none.my_id : cdr_none.peer_id;
  endfunction

  // the bits whose centres lie in [t0, t1), with a margin for rounding
  task automatic rx_none_flip(real t0, real t1);
    int k0, k1;
    k0 = int'($ceil((t0 - rx_none_word_t) / ui - 0.5 - 1.0e-6));
    k1 = int'($ceil((t1 - rx_none_word_t) / ui - 0.5 - 1.0e-6));
    for (int k = (k0 < 0) ? 0 : k0; k < k1 && k < 80; k++) begin
      rx_none_flips[k] = ~rx_none_flips[k];
    end
  endtask

  bit [79:0] rx_none_w;    // the word on the line
  int        rx_none_pos;  // its bits handed to the deserializer so far

  // its bits [rx_none_pos, upto), with what a glitch inverted
  task automatic rx_none_feed(int upto);
    if (rx_none_glitch) begin  // still on: what it covered so far
      rx_none_flip(rx_none_glitch_t, now_ns());
      rx_none_glitch_t = now_ns();
    end
    for (int b = rx_none_pos; b < upto; b++) begin
      rx_bit_t = rx_none_word_t + (b + 0.5) * ui;
      rx_bit_in(rx_none_w[b] ^ rx_none_flips[b]);
    end
    rx_none_pos = upto;
  endtask

  real rx_none_last_t = -1.0e9;  // the peer's last word started here

  // the peer's word that started last, from bit pos: the bits up to the
  // next word boundary of the comma alignment when that boundary passes;
  // the rest comes from rx_none_words
  task automatic rx_none_start(int p, int pos);
    int r;
    if (rx_none_open) begin
      rx_none_feed(10 * RX_BYTES);  // the rest of the word before
    end
    rx_none_word_t = rx_none_last_t;
    rx_none_flips  = '0;
    rx_none_pos    = pos;
    rx_none_open   = FALSE;
    if (cdr_none_bytes[p] != RX_BYTES) begin
      $fatal(1, "%m: CDR_MODEL = NONE: the TX sends %0d symbols a word, this RX takes %0d",
             cdr_none_bytes[p], RX_BYTES);
    end
    if (cdr_none_words[p] > 0) begin
      rx_none_w       = cdr_none_last[p] ^ {80{rx_pol_eff}};
      rx_none_open    = TRUE;
      rx_cdr_locked_r = HI;  // no CDR: locked with the first word
      rx_bit_t        = rx_none_word_t + (pos + 0.5) * ui;
      rx_word_start();
      r = (10 - rx_bit_cnt) + 10 * (RX_BYTES - 1 - rx_sym_cnt + int'(rx_drop_sym));
      if (pos + r < 10 * RX_BYTES) begin
        #((rx_none_word_t + (pos + r) * ui - now_ns()) * 1ns);
        if (rx_none_open) begin
          rx_none_feed(pos + r);
        end
      end
    end
  endtask

  // the pins: enumeration, then glitches
  initial if (CDR_MODEL == NONE) begin : rx_none_pins
    int id;
    do begin
      @(rx_pad_p);
    end while (!rx_pad_n);
    id = 0;
    for (int i = 0; i < CDR_NONE_ID_BITS; i++) begin
      @(rx_pad_p);
      id[i] = rx_pad_n;
    end
    cdr_none.peer_id = id;
    if (near_loopback) begin
      $warning("%m: CDR_MODEL = NONE: near-end loopback at enumeration (1 to 10 ns): the peer is unknown");
    end

    forever begin
      @(rx_pad_p or negedge rx_sampler_run);
      if (!rx_sampler_run) begin
        rx_none_word_t = -1.0;
        rx_none_glitch = FALSE;
        rx_none_open   = FALSE;
        rx_stop();
      end
      else if (rx_none_open && !rx_none_glitch) begin
        rx_none_glitch   = TRUE;
        rx_none_glitch_t = now_ns();
      end
      else if (rx_none_open) begin
        rx_none_glitch = FALSE;
        rx_none_flip(rx_none_glitch_t, now_ns());
      end
    end
  end

  event rx_none_never;  // never triggered

  // the words, once enumeration (by 10.5 ns) found a peer; a TX sends no
  // word before its enumeration ends
  initial if (CDR_MODEL == NONE) begin : rx_none_words
    int  p, n;
    real tail;
    bit  ended;
    // enumeration ends by 10.5 ns, the first word comes after the PLL lock
    // (BHV_PLL_LOCK_TIME_NS, 500 ns): one wait, no fork
    #20.0ns;
    if (!cdr_none_valid(rx_none_peer())) begin
      $warning("%m: CDR_MODEL = NONE, but no peer: is the far end NONE too?");
    end
    forever begin
      // the signals themselves: a wait does not look into functions
      wait ((near_loopback ? cdr_none.my_id : cdr_none.peer_id) >= 0);
      p     = rx_none_peer();
      n     = cdr_none_words[p];
      tail  = rx_none_word_t + (10.0 * RX_BYTES + 0.5) * ui - now_ns();
      ended = FALSE;
      // the next word, or the end of this one: a fork, as the end is half a
      // UI after the word, finer than any clock here
      fork
        begin
          @(cdr_none_words[p] or near_loopback or posedge rx_sampler_run);
        end
        begin
          if (rx_none_open) begin  // no next word: the rest after the word end
            #(((tail > 0.0) ? tail : 0.0) * 1ns);
            ended = TRUE;
          end
          else begin
            @(rx_none_never);
          end
        end
      join_any
      disable fork;
      if (ended) begin
        if (rx_none_open) begin
          rx_none_feed(10 * RX_BYTES);
          rx_none_open = FALSE;
        end
      end
      else if (p == rx_none_peer() && cdr_none_words[p] != n) begin  // a word starts
        rx_none_last_t = now_ns();
        rx_ei_filt     = LO;
        rx_ei_quiet    = TRUE;  // idle again unless a word comes in the window
        rx_ei_deadline = now_ns() + (EI_WINDOW_UI * ui);
        if (rx_sampler_run && (ui > 0.0)) begin
          rx_none_start(p, 0);
        end
      end
      else if (rx_sampler_run && (ui > 0.0) && !rx_none_open
               && (now_ns() < rx_none_last_t + 10 * RX_BYTES * ui)) begin
        // the receiver starts inside a word: the bits still to come
        rx_none_start(p, int'($ceil((now_ns() - rx_none_last_t) / ui - 0.5 - 1.0e-6)));
      end
    end
  end

  //=========================================================================
  // RX: recovered clock. It rises with each word the deserializer
  // completes, so it follows the far end's rate (RX_CLK_O), and stays high
  // for half a symbol; a dropped symbol stretches its period. With the
  // sampler stopped it runs from the local PLL, half high. Words wait in
  // rx_word_q, so two that complete within one clock (a bulk take) both
  // go out.
  //=========================================================================
  // From the PLL, edge k of a run is k half periods after the run's start:
  // each edge rounds to the time precision on its own, so the rate stays
  // exact at any precision (a fixed #(half) would lose the fraction each edge)
  real    rx_idle_t0, rx_idle_half;
  longint rx_idle_k;
  bit     rx_idle_run = FALSE;

  always begin : rx_rec_clk_gen
    if (!(pll_locked && (core_period > 0.0) && (rx_word_q.size() == 0) && !(rx_run_now() && (ui > 0.0)))) begin
      rx_idle_run = FALSE;
    end
    if (rx_word_q.size() != 0) begin
      if (clk_core_rx_o) begin  // high from the PLL: an edge first
        clk_core_rx_o = LO;
        #(ui * 1ns);
      end
      rx_word_c     = rx_word_q.pop_front();
      clk_core_rx_o = HI;
      #(ui * 5.0 * 1ns);
      clk_core_rx_o = LO;
      if (rx_word_q.size() != 0) begin
        #(ui * 1ns);  // a word waits: a short low phase
      end
    end
    else if (rx_run_now() && (ui > 0.0)) begin
      @(rx_word_done or negedge rx_sampler_run);
    end
    else if (pll_locked && (core_period > 0.0)) begin
      if (!rx_idle_run || (rx_idle_half != core_period / 2.0)) begin  // a new run
        rx_idle_run  = TRUE;
        rx_idle_t0   = now_ns();
        rx_idle_half = core_period / 2.0;
        rx_idle_k    = 0;
      end
      rx_idle_k++;
      #((rx_idle_t0 + rx_idle_k * rx_idle_half - now_ns()) * 1ns);
      clk_core_rx_o = ~clk_core_rx_o;
    end
    else begin
      clk_core_rx_o = LO;
      @(pll_locked or rx_sampler_run or rx_word_done);
    end
  end

  //=========================================================================
  // RX: 8b/10b decoder, run by the buffer's write side on the recovered
  // clock, after it took the word before
  //=========================================================================
  rx_word_t  rx_dec;      // the decoded word
  bit        rx_dec_rd;   // running disparity
  bit [79:0] rx_dec_raw;  // the aligner's word: it holds while the aligner does

  // Bypassed, a symbol's bits 8 and 9 come out on RX_CHAR_IS_K_O and
  // RX_DISP_ERR_O (DS1001 Figure 2.39). Decoded, the running disparity is
  // checked per 6b and 4b sub-block (dec_disp); it runs through bypassed
  // lanes too, from RD+ after an RX PCS reset. Until the aligner locks,
  // decoded bytes hold, with K, DISP_ERR and NOT_IN_TABLE 0; bypassed ones
  // pass, NOT_IN_TABLE 0. IS_COMMA holds then. Locked, NOT_IN_TABLE and
  // IS_COMMA come from the symbol, bypassed or not. Unused lanes hold.
  task automatic rx_decode();
    rx_byte_t b;
    bit [9:0] sym, ent;
    bit [1:0] dr;
    if (rx_word_c.pass) begin
      rx_dec_raw = rx_word_c.sym;
    end
    for (int i = 0; i < RX_BYTES; i++) begin
      b         = rx_dec[i];  // Icarus 13.0 takes no rx_dec[i].field with a variable i
      sym       = rx_dec_raw[i*10+:10];
      ent       = dec_lut[sym];
      dr        = rx_dec_rd ? dec_rd[sym][3:2] : dec_rd[sym][1:0];
      rx_dec_rd = dr[0];
      if (!rx_8b10b_en_i || rx_8b10b_bypass_i[i]) begin
        b.d    = sym[7:0];
        b.k    = sym[8];
        b.disp = sym[9];
        b.nit  = rx_word_c.open & ~ent[9];
      end
      else if (rx_word_c.open) begin
        b.d    = ent[9] ? ent[7:0] : dec_part[sym];
        b.k    = ent[8];
        b.nit  = ~ent[9];
        b.disp = dr[1];
      end
      else begin
        b.k    = LO;
        b.disp = LO;
        b.nit  = LO;
      end
      if (rx_word_c.open) begin
        b.comma = ent[8] && ((ent[7:0] == 8'h3C) || (ent[7:0] == 8'hBC) || (ent[7:0] == 8'hFC));
      end
      rx_dec[i] = b;
    end
  endtask

  //=========================================================================
  // RX: elastic buffer (DS1001 2.5.6.8)
  //
  // A queue of decoded words: written on the recovered clock, read on
  // CLK_CORE_RX_I. Each side takes the other's word count 2 clocks late.
  // - The first words after a buffer reset were never written: 0 here,
  //   flagged by eb_r_stale. Such a word might be a correction word: when
  //   it could stall the read, eb_r_lost flags all until the next reset.
  // - RX_BUF_BYPASS and RX_CLKCOR_USE apply at a buffer reset ($warning
  //   on a change without one); a bad RX_BUF_CFG stops the simulation
  //   there (rx_buf_cfg_errors).
  // - After RX_BUF_ERR_O the data is undefined until a buffer reset.
  // - The queue is bounded (EB_DEPTH): with CLK_CORE_RX_I stopped, the
  //   oldest go, and RX_BUF_ERR_O follows.
  //
  // Buffer mode: reading starts MIN words behind. Occupancy below 3 or
  // above 60 sets RX_BUF_ERR_O. Clock correction (RX_CLKCOR_USE = 1):
  // - above MAX, the second of two correction words in a row is dropped;
  // - below MIN - 1, a correction word stalls the read for a clock, and
  //   the word before it is repeated.
  // Without clock correction MIN and MAX are 4 and 60.
  // Bypass mode: one write stage, reads while not empty, full sets
  // RX_BUF_ERR_O.
  //
  // Each side is one process with blocking assignments, in reverse
  // pipeline order. Only what crosses to the other side is non-blocking.
  //=========================================================================
  bit       eb_w_rst_n, eb_r_rst_n;
  rx_word_t eb_r_word;
  bit       eb_r_stale, eb_r_lost, eb_r_err;

  rx_word_t eb_q[$];    // the words in the buffer
  int       eb_q_head;  // the number of eb_q[0]
  int       eb_w_pub;   // words written, as the read side gets it
  int       eb_r_pub;   // words read, as the write side gets it
  bit       eb_w_full;  // bypass mode: the buffer ran full
  bit       eb_w_ovf;   // the queue overflowed: the read side stopped

  localparam int EB_DEPTH = 64 + 8;  // 64 words, and those still crossing

  // RX_BUF_RESET: on at once, off 2 clocks later on each side. One process
  // each, no fork: the clock wait also ends at a new buffer reset.
  always begin : eb_w_rst_seq
    int n;
    eb_w_rst_n = LO;
    wait (rx_buf_rst_n);
    n = 0;
    while (rx_buf_rst_n && (n < 2)) begin
      @(posedge clk_core_rx_o or negedge rx_buf_rst_n);
      n++;
    end
    if (rx_buf_rst_n) begin
      eb_w_rst_n <= HI;
      @(negedge rx_buf_rst_n);
    end
  end

  always begin : eb_r_rst_seq
    int n;
    eb_r_rst_n = LO;
    wait (rx_buf_rst_n);
    n = 0;
    while (rx_buf_rst_n && (n < 2)) begin
      @(posedge clk_core_rx_i or negedge rx_buf_rst_n);
      n++;
    end
    if (rx_buf_rst_n) begin
      eb_r_rst_n <= HI;
      chk_stop(rx_buf_cfg_errors(csr.rx_buf_cfg), "RX_BUF_CFG");
      @(negedge rx_buf_rst_n);
    end
  end

  // MIN after a buffer reset, and the clock-correction sequence
  function automatic bit [5:0] buf_min();
    return csr.rx_buf_cfg.clkcor_use ? csr.rx_buf_cfg.min_lat : 6'd4;
  endfunction

  function automatic bit [3:0][9:0] clkcor_seq();
    return {csr.rx_clkcor_seq[3][9:0], csr.rx_clkcor_seq[2][9:0], csr.rx_clkcor_seq[1][9:0],
            csr.rx_clkcor_seq[0][9:0]};
  endfunction

  always @(csr.rx_buf_cfg.bypass or csr.rx_buf_cfg.clkcor_use) begin
    if (eb_w_rst_n === HI || eb_r_rst_n === HI) begin
      $warning("%m: RX_BUF_BYPASS/RX_CLKCOR_USE change applies at the next RX_BUF_RESET");
    end
  end

  //-------------------------------------------------------------------------
  // write side: two stages, then into the queue; then the decoder
  //-------------------------------------------------------------------------
  bit       eb_w_bypass, eb_w_clkcor;  // taken at the buffer reset
  rx_word_t eb_w_d, eb_w_d2;           // the two stages
  bit       eb_w_match_d;              // eb_w_d2 is a correction word
  bit       eb_w_en;                   // the next word goes in
  int       eb_w_cnt;                  // words written, from MIN (0 in bypass)
  int       eb_w_rcnt[2];              // eb_r_pub, 1 and 2 clocks late
  bit [5:0] eb_w_occ;

  always @(posedge clk_core_rx_o or negedge rx_core_rst_n) begin : eb_write
    bit m, en;
    bit [5:0] max;
    if (!rx_core_rst_n || !eb_w_rst_n) begin
      // a core reset clears the counts, a buffer reset sets them to MIN
      eb_q.delete();
      eb_q_head    = (!rx_core_rst_n || csr.rx_buf_cfg.bypass) ? 0 : int'(buf_min());
      eb_w_bypass  = csr.rx_buf_cfg.bypass;
      eb_w_clkcor  = csr.rx_buf_cfg.clkcor_use;
      eb_w_d       = '0;
      eb_w_d2      = '0;
      eb_w_match_d = LO;
      eb_w_en      = HI;
      eb_w_cnt     = (!rx_core_rst_n || csr.rx_buf_cfg.bypass) ? 0 : int'(buf_min());
      eb_w_pub    <= (!rx_core_rst_n || csr.rx_buf_cfg.bypass) ? 0 : int'(buf_min()) + 2;
      eb_w_rcnt[0] = 0;
      eb_w_rcnt[1] = 0;
      eb_w_occ     = !rx_core_rst_n ? 6'd0 : buf_min();
      eb_w_full   <= LO;
      eb_w_ovf    <= LO;
    end
    else begin
      max = eb_w_clkcor ? csr.rx_buf_cfg.max_lat : 6'd60;
      m   = clkcor_match(eb_w_d, clkcor_seq(), RX_DATAPATH_SEL);
      // the second of two correction words in a row is not written
      en  = !(m && eb_w_match_d && eb_w_clkcor && (eb_w_occ > max));
      if (eb_w_bypass && eb_w_en && !eb_w_full && (7'(eb_w_pub - eb_w_rcnt[1]) == 7'd64)) begin
        eb_w_full <= HI;
      end
      if (eb_w_en) begin
        eb_q.push_back(eb_w_bypass ? eb_w_d : eb_w_d2);
        if (eb_q.size() > EB_DEPTH) begin
          void'(eb_q.pop_front());
          eb_q_head++;
          eb_w_ovf <= HI;
        end
      end
      eb_w_pub <= eb_w_bypass ? eb_w_cnt : eb_w_cnt + 2;
      if (!eb_w_bypass) begin
        eb_w_occ     = 6'(eb_w_cnt - eb_w_rcnt[1]);
        eb_w_d2      = dp_keep(eb_w_d2, eb_w_d, RX_DATAPATH_SEL);
        eb_w_match_d = m;
      end
      eb_w_cnt     = eb_w_cnt + int'(eb_w_en);
      eb_w_en      = en;
      eb_w_rcnt[1] = eb_w_rcnt[0];
      eb_w_rcnt[0] = eb_r_pub;
      eb_w_d       = dp_keep(eb_w_d, rx_dec, RX_DATAPATH_SEL);
    end
    if (rx_pcs_rst_n) begin
      rx_decode();
    end
  end

  //-------------------------------------------------------------------------
  // read side: the front word, two stages to the outputs, then an output
  // delay of BHV_RX_PIPE_STAGES clocks, for data and RX_BUF_ERR_O alike
  //-------------------------------------------------------------------------
  bit       eb_r_bypass, eb_r_clkcor;          // taken at the buffer reset
  rx_word_t eb_r_q, eb_r_d, eb_r_d2;           // front word, next stage, held copy
  bit       eb_r_q_st, eb_r_d_st, eb_r_d2_st;  // ... is stale
  bit       eb_r_match;                        // eb_r_q is a correction word
  bit       eb_r_en, eb_r_en_d;                // the read moves on
  int       eb_r_cnt;                          // words read
  int       eb_r_wcnt[2];                      // eb_w_pub, 1 and 2 clocks late
  bit [5:0] eb_r_occ;
  bit       eb_r_empty_d1, eb_r_empty_d2, eb_r_full1, eb_r_full2;

  rx_word_t rx_pipe[$];
  rx_word_t rx_pipe_o;
  bit       rx_err_pipe[$];
  bit       rx_err_pipe_o;

  // RX_PCS_RESET: the decoder and the output delay start over
  always @(negedge rx_pcs_rst_n) begin
    rx_dec     = '0;
    rx_dec_rd  = HI;
    rx_dec_raw = '0;
    rx_pipe.delete();
    rx_pipe_o = '0;
    rx_err_pipe.delete();
    rx_err_pipe_o = LO;
  end

  always @(posedge clk_core_rx_i or negedge rx_core_rst_n) begin : eb_read
    bit       empty, low, d_st;
    bit [5:0] min;
    rx_word_t d;
    if (!rx_core_rst_n) begin
      eb_r_bypass   = csr.rx_buf_cfg.bypass;
      eb_r_clkcor   = csr.rx_buf_cfg.clkcor_use;
      eb_r_q        = '0;
      eb_r_d        = '0;
      eb_r_d2       = '0;
      eb_r_q_st     = LO;
      eb_r_d_st     = LO;
      eb_r_d2_st    = LO;
      eb_r_en_d     = LO;
      eb_r_cnt      = 0;
      eb_r_pub     <= 0;
      eb_r_wcnt[0]  = 0;
      eb_r_wcnt[1]  = 0;
      eb_r_occ      = '0;
      eb_r_empty_d1 = HI;
      eb_r_empty_d2 = HI;
      eb_r_full1    = LO;
      eb_r_full2    = LO;
      eb_r_err      = LO;
      eb_r_word     = '0;
      eb_r_stale    = LO;
      eb_r_lost     = LO;
    end
    else begin
      if (rx_pcs_rst_n) begin
        rx_pipe.push_back(eb_r_word);
        rx_err_pipe.push_back(eb_r_err);
        if (rx_pipe.size() >= BHV_RX_PIPE_STAGES) begin
          rx_pipe_o     = rx_pipe.pop_front();
          rx_err_pipe_o = rx_err_pipe.pop_front();
        end
      end

      min        = eb_r_clkcor ? csr.rx_buf_cfg.min_lat : 6'd4;
      low        = eb_r_clkcor && !eb_r_bypass && (eb_r_occ < 6'(min - 6'd1));
      eb_r_match = !eb_r_q_st && !eb_r_bypass && clkcor_match(eb_r_q, clkcor_seq(), RX_DATAPATH_SEL);
      empty      = (7'(eb_r_wcnt[1]) == 7'(eb_r_pub));
      eb_r_en    = eb_r_bypass ? (!empty && !eb_r_empty_d2) : !(eb_r_match && low);

      if (!eb_r_rst_n) begin
        eb_r_bypass   = csr.rx_buf_cfg.bypass;
        eb_r_clkcor   = csr.rx_buf_cfg.clkcor_use;
        eb_r_err      = LO;
        eb_r_word     = '0;
        eb_r_stale    = LO;
        eb_r_lost     = LO;
      end
      else begin
        if ((eb_r_occ > 6'd60) || (eb_r_occ < 6'd3 && !eb_r_bypass) || eb_r_full2 || eb_w_ovf) begin
          // once, as RX_BUF_ERR_O rises (it holds until RX_BUF_RESET_I): a
          // design that leaves the flag open still sees the slip in the log
          if (!eb_r_err) begin
            $display("[%0t] %m: RX elastic buffer %s, %0d words (RX_BUF_ERR_O)", $time,
                     (eb_r_occ < 6'd3 && !eb_r_bypass) ? "underflow" : "overflow", eb_r_occ);
          end
          eb_r_err = HI;
        end
        eb_r_word  = dp_keep(eb_r_word, eb_r_d, RX_DATAPATH_SEL);
        eb_r_stale = eb_r_d_st || eb_r_lost;
        // a stale word might be a correction word, and stall the read
        if (eb_r_q_st && low) begin
          eb_r_lost = HI;
        end
      end

      // after a stall, the held copy unless the word is a correction
      // word; a stale word may be one, so the pick is stale too
      if (!eb_r_en_d && !eb_r_match) begin
        d    = eb_r_d2;
        d_st = eb_r_d2_st || eb_r_q_st;
      end
      else begin
        d    = eb_r_q;
        d_st = eb_r_q_st;
      end

      // the held copy moves in a buffer reset too
      if (!eb_r_en) begin
        eb_r_d2    = dp_keep(eb_r_d2, eb_r_d, RX_DATAPATH_SEL);
        eb_r_d2_st = eb_r_d_st;
      end

      if (!eb_r_rst_n) begin
        eb_r_d        = '0;
        eb_r_d_st     = LO;
        eb_r_en_d     = LO;
        eb_r_cnt      = 0;
        eb_r_pub     <= 0;
        eb_r_wcnt[0]  = csr.rx_buf_cfg.bypass ? 0 : int'(buf_min()) + 2;
        eb_r_wcnt[1]  = eb_r_wcnt[0];
        eb_r_occ      = buf_min();
        eb_r_empty_d1 = HI;
        eb_r_empty_d2 = HI;
        eb_r_full1    = LO;
        eb_r_full2    = LO;
      end
      else begin
        eb_r_d    = dp_keep(eb_r_d, d, RX_DATAPATH_SEL);
        eb_r_d_st = d_st;
        if (!eb_r_bypass) begin
          eb_r_occ = 6'(eb_r_wcnt[1] - eb_r_cnt);
        end
        else begin
          eb_r_empty_d2 = eb_r_empty_d1;
          eb_r_empty_d1 = empty;
          eb_r_full2    = eb_r_full1;
          eb_r_full1    = eb_w_full;
        end
        eb_r_pub    <= eb_r_cnt + 2;
        eb_r_wcnt[1] = eb_r_wcnt[0];
        eb_r_wcnt[0] = eb_w_pub;
      end

      // the word numbered eb_r_cnt, stale if not written yet; it moves in
      // a buffer reset too
      while ((eb_q.size() != 0) && (eb_q_head < eb_r_cnt)) begin
        void'(eb_q.pop_front());
        eb_q_head++;
      end
      if (eb_r_rst_n && (eb_q.size() != 0) && (eb_q_head == eb_r_cnt)) begin
        eb_r_q    = dp_keep(eb_r_q, eb_q[0], RX_DATAPATH_SEL);
        eb_r_q_st = LO;
      end
      else begin
        eb_r_q    = dp_keep(eb_r_q, '0, RX_DATAPATH_SEL);
        eb_r_q_st = HI;
      end

      if (eb_r_rst_n) begin
        eb_r_en_d = eb_r_en;
        eb_r_cnt  = eb_r_cnt + int'(eb_r_en);
      end
    end
  end

  //=========================================================================
  // RX: outputs, no delay after the clock
  //=========================================================================
  always @(eb_r_word or rx_pipe_o or eb_r_err or rx_err_pipe_o) begin : rx_outputs
    rx_word_t  w;
    rx_byte_t  b;
    bit [63:0] d;
    bit [ 7:0] k, c, nit, disp;
    bit        err;
    w   = (BHV_RX_PIPE_STAGES == 0) ? eb_r_word : rx_pipe_o;
    err = (BHV_RX_PIPE_STAGES == 0) ? eb_r_err : rx_err_pipe_o;
    for (int i = 0; i < 8; i++) begin
      b         = w[i];  // Icarus 13.0 takes no w[i].field
      d[i*8+:8] = b.d;
      k[i]      = b.k;
      c[i]      = b.comma;
      nit[i]    = b.nit;
      disp[i]   = b.disp;
    end
    rx_data_o          <= d;
    rx_char_is_k_o     <= k;
    rx_char_is_comma_o <= c;
    rx_not_in_table_o  <= nit;
    rx_disp_err_o      <= disp;
    rx_buf_err_o       <= err;
  end

  //#########################################################################
  // Receiver detection
  //#########################################################################

  // As the vendor model, clock for clock: TX_DETECT_RX_I through 2
  // CLK_CORE_TX_I flops and 2 CLK_REF_I sync flops; its rise starts 112
  // CLK_REF_I clocks (electrical idle 10, detect 90, sample 1, hold 1, quiet
  // 10), the far end sampled at clock 101. DONE then holds until the next
  // rise, PRESENT until the next sample; a low request neither aborts nor
  // clears. Both out through 3 CLK_CORE_RX_I flops. Flops: no fork, no delay.
  bit [1:0] det_tx_q;                 // CLK_CORE_TX_I
  bit [2:0] det_ref_q;                // CLK_REF_I: 2 sync flops, the edge detect
  bit [6:0] det_left;                 // CLK_REF_I clocks left; 0: idle or done
  bit       det_done, det_present;
  bit [1:0] det_done_q, det_present_q;  // CLK_CORE_RX_I sync, then the port flop

  always @(posedge clk_core_tx_i or negedge reset_core_tx_n_i) begin : rx_detect_in
    if (!reset_core_tx_n_i) det_tx_q <= '0;
    else                    det_tx_q <= {det_tx_q[0], tx_detect_rx_i === HI};
  end

  always @(posedge clk_ref_i or negedge reset_n_i) begin : rx_detect_fsm
    if (!reset_n_i) begin
      det_ref_q   <= '0;
      det_left    <= '0;
      det_done    <= LO;
      det_present <= LO;
    end else begin
      det_ref_q <= {det_ref_q[1:0], det_tx_q[1]};
      if (det_left == 0) begin
        if (det_ref_q[1] && !det_ref_q[2]) begin
          det_left <= 7'd112;
          det_done <= LO;
        end
      end else begin
        det_left <= det_left - 7'd1;
        if (det_left == 7'd12) det_present <= (BHV_RX_PRESENT != 0);
        if (det_left == 7'd1) begin
          det_done <= HI;
          if (BHV_VERBOSE) begin
            $display("[%0t] %m: receiver detect done, present=%b", $time, det_present);
          end
        end
      end
    end
  end

  always @(posedge clk_core_rx_i or negedge reset_core_rx_n_i) begin : rx_detect_out
    if (!reset_core_rx_n_i) begin
      {det_done_q, det_present_q}       <= '0;
      {rx_detect_done_o, rx_present_o}  <= '0;
    end else begin
      det_done_q       <= {det_done_q[0], det_done};
      det_present_q    <= {det_present_q[0], det_present};
      rx_detect_done_o <= det_done_q[1];
      rx_present_o     <= det_present_q[1];
    end
  end

  //=========================================================================
  // Pin timing: each input against the clock that samples it in the macro
  //=========================================================================
  // A flop of the sampling clock changes its pin in the time step of the
  // clock edge (zero-delay RTL): always legal. A flop of the falling edge
  // changes it half a period away: legal too. A pin that changes within
  // PIN_WIN of a period before a rising edge (setup) or after it (hold), but
  // not in the edge's time step, comes from another clock: a clock domain
  // crossing at the pin. It changes at random points of the period, so a
  // functional simulation catches it within a few changes.
  // - TX pins, on TX_CLK_I (clk_core_tx_i): the data path, PRBS, polarity,
  //   power down, electrical idle, receiver detection
  // - RX control pins, on RX_CLK_I (clk_core_rx_i): polarity, comma
  //   alignment and detection, slide, decoder, PRBS, the EI detector enable
  // - REGFILE pins, on REGFILE_CLK_I (clk_reg_i)
  // Not checked: the resets, RX_POWERDOWN_N_I and LOOPBACK_I (asynchronous),
  // the config file, and anything in test mode. The setup check takes the
  // period before the edge, so a clock that stopped and starts again gives
  // no false hit; no check before a group's clock has risen twice.
  // One process per group, woken by its clock or a pin: it keeps its own
  // state (no variable shared between processes, no race). A violation
  // gives a $warning (the first 10 of a group) and counts in
  // pin_timing_errors; +pin_timing=0 turns the check off.
  localparam real PIN_WIN = 0.25;  // of the period, each side of a rising edge
  localparam int PT_W = 105;  // the widest group, TX

  function automatic bit pt_enabled();
    int v;
    v = 1;
    void'($value$plusargs("pin_timing=%d", v));
    return v != 0;
  endfunction

  // a wake-up of a group: clk_q and pins_q, its clock and pins last seen;
  // edge_t its last rising edge (ns, < 0 none yet), per the period that
  // ended there (0: not known), hold the hold window after it (0: none),
  // chg_t its last change (< 0: none yet). A rising edge checks setup
  // against the period that just ended (a clock that stopped gives a long
  // one: no false hit), then sets the hold window from the shorter of the
  // last two periods (a clock that slows down: a miss, never a false hit).
  // A pin change checks hold. An edge and a change in one time step are
  // legal, in either order.
  task automatic pt_step(input string grp, input string clk_name, input logic clk,
                         input logic [PT_W-1:0] pins, input bit on, inout logic clk_q,
                         inout logic [PT_W-1:0] pins_q, inout real edge_t, inout real per,
                         inout real hold, inout real chg_t, inout int errors);
    real t, p, d, pp;
    string side;
    t    = now_ns();
    side = "";
    if ((clk === 1'b1) && (clk_q !== 1'b1)) begin
      p = (edge_t >= 0.0) ? t - edge_t : 0.0;
      if ((per > 0.0) && (p > 0.0) && (chg_t > edge_t) && (chg_t < t) &&
          ((t - chg_t) < PIN_WIN * p)) begin
        side = "before";
        d    = t - chg_t;
        pp   = p;
      end
      hold   = ((per > 0.0) && (p > 0.0)) ? PIN_WIN * ((p < per) ? p : per) : 0.0;
      per    = p;
      edge_t = t;
    end
    clk_q = clk;
    if (pins !== pins_q) begin
      if ((hold > 0.0) && (t > edge_t) && ((t - edge_t) < hold)) begin
        side = "after";
        d    = t - edge_t;
        pp   = hold / PIN_WIN;
      end
      pins_q = pins;
      chg_t  = t;
    end
    if (on && (side != "")) begin
      errors++;
      if (errors <= 10) begin
        $warning("pin timing: %0s changed %0.3f ns (%0.0f%% of a period) %0s a rising edge of %0s, at %0.3f ns: a signal of another clock?",
                 grp, d, 100.0 * d / pp, side, clk_name, t);
      end
      if (errors == 10) begin
        $warning("pin timing: no more warnings for %0s; pin_timing_errors keeps counting", grp);
      end
    end
  endtask

  wire [PT_W-1:0] pt_tx_pins = {
    tx_data_i, tx_char_is_k_i, tx_char_dispmode_i, tx_char_dispval_i, tx_8b10b_bypass_i,
    tx_8b10b_en_i, tx_prbs_sel_i, tx_prbs_force_err_i, tx_polarity_i, tx_powerdown_n_i,
    tx_elec_idle_i, tx_detect_rx_i
  };
  wire [PT_W-1:0] pt_rx_pins = PT_W'({
    rx_polarity_i, rx_mcomma_align_i, rx_pcomma_align_i, rx_comma_detect_en_i, rx_slide_i,
    rx_8b10b_en_i, rx_8b10b_bypass_i, rx_prbs_sel_i, rx_prbs_cnt_reset_i, rx_en_ei_detector_i
  });
  wire [PT_W-1:0] pt_reg_pins = PT_W'({
    regfile_we_i, regfile_en_i, regfile_addr_i, regfile_mask_i, regfile_di_i
  });

  // each group's state, written by its process only
  logic            pt_tx_clk = 1'bx, pt_rx_clk = 1'bx, pt_reg_clk = 1'bx;
  logic [PT_W-1:0] pt_tx_q = 'x, pt_rx_q = 'x, pt_reg_q = 'x;
  real pt_tx_edge = -1.0, pt_rx_edge = -1.0, pt_reg_edge = -1.0;
  real pt_tx_per = 0.0, pt_rx_per = 0.0, pt_reg_per = 0.0;
  real pt_tx_hold = 0.0, pt_rx_hold = 0.0, pt_reg_hold = 0.0;
  real pt_tx_chg = -1.0, pt_rx_chg = -1.0, pt_reg_chg = -1.0;
  int pt_tx_err = 0, pt_rx_err = 0, pt_reg_err = 0;
  bit pt_tx_on, pt_rx_on, pt_reg_on;

  int pin_timing_errors;
  assign pin_timing_errors = pt_tx_err + pt_rx_err + pt_reg_err;

  initial begin : pt_tx_chk
    pt_tx_on = pt_enabled();
    forever begin
      pt_step("a TX pin", "TX_CLK_I", clk_core_tx_i, pt_tx_pins, pt_tx_on && (testmode_i !== 1'b1),
              pt_tx_clk, pt_tx_q, pt_tx_edge, pt_tx_per, pt_tx_hold, pt_tx_chg, pt_tx_err);
      @(clk_core_tx_i or pt_tx_pins);
    end
  end : pt_tx_chk

  initial begin : pt_rx_chk
    pt_rx_on = pt_enabled();
    forever begin
      pt_step("an RX control pin", "RX_CLK_I", clk_core_rx_i, pt_rx_pins,
              pt_rx_on && (testmode_i !== 1'b1), pt_rx_clk, pt_rx_q, pt_rx_edge, pt_rx_per,
              pt_rx_hold, pt_rx_chg, pt_rx_err);
      @(clk_core_rx_i or pt_rx_pins);
    end
  end : pt_rx_chk

  initial begin : pt_reg_chk
    pt_reg_on = pt_enabled();
    forever begin
      pt_step("a REGFILE pin", "REGFILE_CLK_I", clk_reg_i, pt_reg_pins,
              pt_reg_on && (testmode_i !== 1'b1), pt_reg_clk, pt_reg_q, pt_reg_edge, pt_reg_per,
              pt_reg_hold, pt_reg_chg, pt_reg_err);
      @(clk_reg_i or pt_reg_pins);
    end
  end : pt_reg_chk

  // a continuous assignment: an initial plus an always could miss a change
  // at time 0 (the always not waiting yet)
  assign scan_out_o = scan_enable_i ? scan_in_i : 7'h0;

endmodule

// -----------------------------------------------------------------------------
// Project:     openSERDES_BFM
// Description: open-source SerDes BFM
// -----------------------------------------------------------------------------
