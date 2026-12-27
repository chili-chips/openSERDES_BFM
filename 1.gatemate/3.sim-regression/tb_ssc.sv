// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause

//==========================================================================
// SerDes BFM on a spread-spectrum REFCLK (SSC), common clock: one
// ssc_refclk for all, as a PCIe slot and its card. A (the host) sends
// tb_ppm's counter stream at 2.5 Gb/s, 64 bits; two receivers, B1 and B4,
// take it, with PLL_CI 1 and 4 (PLL_CP 80, as openCologne-PCIE). Each
// runs its RX fabric clock on its own PLL clock (CLK_CORE_PLL_O), as
// openCologne-PCIE does, so the phase-only RX buffer takes whatever phase
// the PLLs leave between the ends. Clock correction off.
//   +ssc_ppm=N +ssc_khz=F  the SSC (ssc_refclk.sv); 0: a plain clock
//   +serdes_pll_loop=1     the BFM's ADPLL loop; off, an ideal PLL
//   +must_fail=CI          the receiver with this PLL_CI must fail
//   +run_us=N              the run (default 200 us, 6 SSC periods)
// PASS, per receiver: every byte right, no RX_BUF_ERR_O, no realignment,
// no stop, no PLL cycle slip; for +must_fail, any of them. Each line also
// gives the range of the PLL's phase against REFCLK (pll_phase_err, + late).
// CDR_MODEL=ACCURATE: the receiver that tracks a frequency change.
// openCologne-PCIE #82: on the board, CI 1 failed on an SSC REFCLK, CI 4
// ran clean.
//==========================================================================
module tb_ssc;

  localparam int LANES = 8;
  localparam int NRX = 2;
  localparam logic [15:0] PLL_CFG1 = 16'h16FA;  // 2.5 Gb/s, 64 bits (tb_modes)
  localparam logic [4:0] RX_CI[NRX] = '{5'd1, 5'd4};

  logic clk_ref, clk_reg, arst_n;
  logic clk_tx_a, clk_rx_a_o, rst_core_a_n;
  logic a_txp, a_txn, b_txp, b_txn;
  logic serdes_reset;
  logic reg_en, reg_we, cfg_en;
  logic [7:0] reg_addr;
  logic [15:0] reg_data;
  logic [63:0] tx_d;
  logic [7:0] tx_k;
  logic a_tx_ready;

  int  run_us = 200;
  int  must_fail = -1;
  int  pll_loop = 0;
  real ssc_ppm = 0.0;
  real ssc_khz = 31.5;

  initial begin : _args
    void'($value$plusargs("run_us=%d", run_us));
    void'($value$plusargs("must_fail=%d", must_fail));
    void'($value$plusargs("serdes_pll_loop=%d", pll_loop));
    void'($value$plusargs("ssc_ppm=%f", ssc_ppm));
    void'($value$plusargs("ssc_khz=%f", ssc_khz));
  end : _args

  ssc_refclk u_refclk (.clk_o(clk_ref));  // 100 MHz, +ssc_ppm

  initial begin : _clk_reg
    clk_reg = 1'b0;
    forever #50ns clk_reg = ~clk_reg;  // 10 MHz regfile clock
  end : _clk_reg

  // A: the host, a PLL that tracks (PLL_CI 31); its RX takes B4's TX, unchecked
  ccfpga_serdes #(
      .RX_DATAPATH_SEL(2'd3),
      .TX_DATAPATH_SEL(2'd3),
      .PLL_CI         (5'd31),
      .PLL_CP         (10'd80)
  ) u_a (
      .clk_ref_i            (clk_ref),
      .clk_reg_i            (clk_reg),
      .clk_cfg_i            (clk_reg),
      .clk_core_tx_i        (clk_tx_a),
      .clk_core_rx_i        (clk_rx_a_o),
      .clk_core_rx_o        (clk_rx_a_o),
      .reset_n_i            (arst_n),
      .reset_reg_n_i        (arst_n),
      .reset_core_tx_n_i    (rst_core_a_n),
      .reset_core_rx_n_i    (rst_core_a_n),
      .testmode_i           (1'b0),
      .scan_enable_i        (1'b0),
      .scan_in_i            (7'h0),
      .scan_out_o           (),
      .loopback_i           (3'b000),
      .pll_reset_i          (1'b0),
      .clk_core_pll_o       (clk_tx_a),
      .reset_core_pll_n_o   (rst_core_a_n),
      .refclk_sel_o         (),
      .refclk_rterm_o       (),
      .RX_SERIO_P_B         (b_txp),
      .RX_SERIO_N_B         (b_txn),
      .TX_SERIO_P_B         (a_txp),
      .TX_SERIO_N_B         (a_txn),
      .regfile_we_i         (reg_we),
      .regfile_en_i         (reg_en),
      .regfile_addr_i       (reg_addr),
      .regfile_mask_i       (16'hFFFF),
      .regfile_di_i         (reg_data),
      .regfile_do_o         (),
      .regfile_rdy_o        (),
      .cfg_en_i             (cfg_en),
      .reset_cfg_i          (1'b0),
      .cfgfile_di_i         (reg_data),
      .cfgfile_valid_i      (cfg_en),
      .cfgfile_addr_i       (reg_addr),
      .tx_reset_i           (serdes_reset),
      .tx_pcs_reset_i       (1'b0),
      .tx_pma_reset_i       (1'b0),
      .tx_elec_idle_i       (1'b0),
      .tx_detect_rx_i       (1'b0),
      .tx_prbs_sel_i        (3'b000),
      .tx_prbs_force_err_i  (1'b0),
      .tx_powerdown_n_i     (1'b1),
      .tx_data_i            (tx_d),
      .tx_char_is_k_i       (tx_k),
      .tx_polarity_i        (1'b0),
      .tx_8b10b_en_i        (1'b1),
      .tx_8b10b_bypass_i    ('0),
      .tx_char_dispmode_i   ('0),
      .tx_char_dispval_i    ('0),
      .tx_buf_err_o         (),
      .tx_resetdone_o       (a_tx_ready),
      .rx_detect_done_o     (),
      .rx_present_o         (),
      .TERM_SERIO_O         (),
      .rx_reset_i           (serdes_reset),
      .rx_pma_reset_i       (1'b0),
      .rx_eqa_reset_i       (1'b0),
      .rx_cdr_reset_i       (1'b0),
      .rx_pcs_reset_i       (1'b0),
      .rx_buf_reset_i       (1'b0),
      .rx_prbs_sel_i        (3'b000),
      .rx_prbs_cnt_reset_i  (1'b0),
      .rx_powerdown_n_i     (1'b1),
      .rx_en_ei_detector_i  (1'b0),
      .rx_comma_detect_en_i (1'b1),
      .rx_slide_i           (1'b0),
      .rx_polarity_i        (1'b0),
      .rx_8b10b_en_i        (1'b1),
      .rx_8b10b_bypass_i    ('0),
      .rx_mcomma_align_i    (1'b1),
      .rx_pcomma_align_i    (1'b1),
      .rx_prbs_err_o        (),
      .rx_data_o            (),
      .rx_char_is_k_o       (),
      .rx_char_is_comma_o   (),
      .rx_not_in_table_o    (),
      .rx_disp_err_o        (),
      .rx_buf_err_o         (),
      .rx_byte_is_aligned_o (),
      .rx_byte_realign_o    (),
      .rx_resetdone_o       (),
      .rx_ei_en_o           ()
  );

  // all three get every write
  task automatic reg_write(logic [7:0] a, logic [15:0] d);
    @(posedge clk_reg);
    reg_addr <= a;
    reg_data <= d;
    reg_en   <= (a != 8'h5C);
    reg_we   <= 1'b1;
    cfg_en   <= (a == 8'h5C);
    @(posedge clk_reg);
    reg_en <= 1'b0;
    reg_we <= 1'b0;
    cfg_en <= 1'b0;
    repeat (16) @(posedge clk_reg);
  endtask

  //-----------------------------------------------------------------------
  // TX (A): tb_ppm's counter, a comma every 16 words in lane 0
  //-----------------------------------------------------------------------
  int tx_n = 0;

  initial forever begin : _tx
    logic [63:0] d;
    logic [ 7:0] k;
    @(posedge clk_tx_a);
    d = '0;
    k = '0;
    for (int b = 0; b < LANES; b++) begin
      d[b*8+:8] = 8'(tx_n * LANES + b);
    end
    d[(LANES-1)*8+:8] = 8'(tx_n >> 5);
    if (tx_n % 16 == 0) begin
      d[7:0] = 8'hBC;
      k[0]   = 1'b1;
    end
    tx_d <= d;
    tx_k <= k;
    tx_n++;
  end : _tx

  //-----------------------------------------------------------------------
  // The receivers: each with its own copy of what A sent, its checker
  // (tb_ppm's) and its counts
  //-----------------------------------------------------------------------
  localparam int FIND = 64;
  int  bad[NRX], got[NRX], buf_err[NRX], realigns[NRX], stops[NRX], slips[NRX];
  bit  locked[NRX];
  real ph_lo[NRX], ph_hi[NRX];

  for (genvar g = 0; g < NRX; g++) begin : g_rx
    logic clk_pll, rst_core_n, rx_ready, aligned, realign, buf_e;
    logic [63:0] rx_d;
    logic [7:0] rx_k, rx_nit, rx_disp;
    logic txp, txn;
    bit [8:0] sent[$];
    bit [8:0] got_q[$];

    ccfpga_serdes #(
        .RX_DATAPATH_SEL(2'd3),
        .TX_DATAPATH_SEL(2'd3),
        .PLL_CI         (RX_CI[g]),
        .PLL_CP         (10'd80)
    ) u_b (
        .clk_ref_i            (clk_ref),
        .clk_reg_i            (clk_reg),
        .clk_cfg_i            (clk_reg),
        .clk_core_tx_i        (clk_pll),
        .clk_core_rx_i        (clk_pll),
        .clk_core_rx_o        (),
        .reset_n_i            (arst_n),
        .reset_reg_n_i        (arst_n),
        .reset_core_tx_n_i    (rst_core_n),
        .reset_core_rx_n_i    (rst_core_n),
        .testmode_i           (1'b0),
        .scan_enable_i        (1'b0),
        .scan_in_i            (7'h0),
        .scan_out_o           (),
        .loopback_i           (3'b000),
        .pll_reset_i          (1'b0),
        .clk_core_pll_o       (clk_pll),
        .reset_core_pll_n_o   (rst_core_n),
        .refclk_sel_o         (),
        .refclk_rterm_o       (),
        .RX_SERIO_P_B         (a_txp),
        .RX_SERIO_N_B         (a_txn),
        .TX_SERIO_P_B         (txp),
        .TX_SERIO_N_B         (txn),
        .regfile_we_i         (reg_we),
        .regfile_en_i         (reg_en),
        .regfile_addr_i       (reg_addr),
        .regfile_mask_i       (16'hFFFF),
        .regfile_di_i         (reg_data),
        .regfile_do_o         (),
        .regfile_rdy_o        (),
        .cfg_en_i             (cfg_en),
        .reset_cfg_i          (1'b0),
        .cfgfile_di_i         (reg_data),
        .cfgfile_valid_i      (cfg_en),
        .cfgfile_addr_i       (reg_addr),
        .tx_reset_i           (serdes_reset),
        .tx_pcs_reset_i       (1'b0),
        .tx_pma_reset_i       (1'b0),
        .tx_elec_idle_i       (1'b0),
        .tx_detect_rx_i       (1'b0),
        .tx_prbs_sel_i        (3'b000),
        .tx_prbs_force_err_i  (1'b0),
        .tx_powerdown_n_i     (1'b1),
        .tx_data_i            (64'h0000_0000_0000_00BC),
        .tx_char_is_k_i       (8'h01),
        .tx_polarity_i        (1'b0),
        .tx_8b10b_en_i        (1'b1),
        .tx_8b10b_bypass_i    ('0),
        .tx_char_dispmode_i   ('0),
        .tx_char_dispval_i    ('0),
        .tx_buf_err_o         (),
        .tx_resetdone_o       (),
        .rx_detect_done_o     (),
        .rx_present_o         (),
        .TERM_SERIO_O         (),
        .rx_reset_i           (serdes_reset),
        .rx_pma_reset_i       (1'b0),
        .rx_eqa_reset_i       (1'b0),
        .rx_cdr_reset_i       (1'b0),
        .rx_pcs_reset_i       (1'b0),
        .rx_buf_reset_i       (1'b0),
        .rx_prbs_sel_i        (3'b000),
        .rx_prbs_cnt_reset_i  (1'b0),
        .rx_powerdown_n_i     (1'b1),
        .rx_en_ei_detector_i  (1'b0),
        .rx_comma_detect_en_i (1'b1),
        .rx_slide_i           (1'b0),
        .rx_polarity_i        (1'b0),
        .rx_8b10b_en_i        (1'b1),
        .rx_8b10b_bypass_i    ('0),
        .rx_mcomma_align_i    (1'b1),
        .rx_pcomma_align_i    (1'b1),
        .rx_prbs_err_o        (),
        .rx_data_o            (rx_d),
        .rx_char_is_k_o       (rx_k),
        .rx_char_is_comma_o   (),
        .rx_not_in_table_o    (rx_nit),
        .rx_disp_err_o        (rx_disp),
        .rx_buf_err_o         (buf_e),
        .rx_byte_is_aligned_o (aligned),
        .rx_byte_realign_o    (realign),
        .rx_resetdone_o       (rx_ready),
        .rx_ei_en_o           ()
    );

    if (g == NRX - 1) begin : g_back  // the last one talks back to A
      assign b_txp = txp;
      assign b_txn = txn;
    end

    // what A's SerDes takes at each TX clock, once its TX is out of reset
    initial forever begin : _sent
      @(posedge clk_tx_a);
      if (a_tx_ready) begin
        for (int b = 0; b < LANES; b++) begin
          sent.push_back({tx_k[b], tx_d[b*8+:8]});
        end
        if (sent.size() > 32768) begin
          void'(sent.pop_front());
        end
      end
    end : _sent

    function automatic bit found_at(int i);
      for (int j = 0; j < got_q.size(); j++) begin
        if (sent[i+j] != got_q[j]) begin
          return 1'b0;
        end
      end
      return 1'b1;
    endfunction

    task automatic check(bit [8:0] s, bit err);
      got[g]++;
      if (sent.size() == 0 || sent[0] != s || err) begin
        bad[g]++;
      end
      if (sent.size() > 0) begin
        void'(sent.pop_front());
      end
    endtask

    // from the first comma, find the stream in sent, then byte for byte
    initial forever begin : _rx
      bit [8:0] s;
      @(posedge clk_pll);
      if (rx_ready && aligned) begin
        for (int b = 0; b < LANES; b++) begin
          s = {rx_k[b], rx_d[b*8+:8]};
          if (locked[g]) begin
            check(s, rx_nit[b] | rx_disp[b]);
          end
          else if (got_q.size() > 0 || s[8]) begin
            got_q.push_back(s);
            if (got_q.size() == FIND) begin
              for (int i = 0; i + FIND <= sent.size(); i++) begin
                if (found_at(i)) begin
                  repeat (i) void'(sent.pop_front());
                  locked[g] = 1'b1;
                  break;
                end
              end
              if (locked[g]) begin
                for (int j = 0; j < FIND; j++) begin
                  check(got_q[j], 1'b0);
                end
              end
              got_q.delete();
            end
          end
        end
      end
      if (locked[g] && buf_e) begin
        buf_err[g]++;
      end
      if (locked[g] && realign) begin
        realigns[g]++;
      end
    end : _rx

    initial forever begin : _stops
      @(negedge u_b.rx_sampler_run);
      if (locked[g]) begin
        stops[g]++;
      end
    end : _stops

    always @(u_b.pll_slips or u_b.pll_phase_err) begin : _pll
      slips[g] = u_b.pll_slips;
      ph_lo[g] = (u_b.pll_phase_err < ph_lo[g]) ? u_b.pll_phase_err : ph_lo[g];
      ph_hi[g] = (u_b.pll_phase_err > ph_hi[g]) ? u_b.pll_phase_err : ph_hi[g];
    end : _pll
  end : g_rx

  initial begin
    int    errors;
    bit    fail;
    string ssc;
    arst_n       = 1'b0;
    serdes_reset = 1'b1;
    reg_en       = 1'b0;
    reg_we       = 1'b0;
    cfg_en       = 1'b0;
    reg_addr     = '0;
    reg_data     = '0;
    repeat (4) @(posedge clk_reg);
    arst_n = 1'b1;
    reg_write(8'h51, PLL_CFG1);  // the line rate and word clock
    reg_write(8'h5C, 16'h0001);  // SerDes enable
    reg_write(8'h50, 16'h0C62);  // PLL_CFG0 with the PLL off, then on (tb_modes)
    reg_write(8'h50, 16'h0C63);
    #1us;
    serdes_reset = 1'b0;
    /* verilator lint_off ZERODLY */  // run_us > 0
    #(run_us * 1us);
    /* verilator lint_on ZERODLY */
    ssc    = (ssc_ppm == 0.0) ? "SSC off" : $sformatf("SSC %0.0f ppm %0.1f kHz", ssc_ppm, ssc_khz);
    errors = 0;
    for (int r = 0; r < NRX; r++) begin
      fail = !locked[r] || bad[r] != 0 || buf_err[r] != 0 || realigns[r] != 0 || stops[r] != 0 || slips[r] != 0;
      if (fail != (int'(RX_CI[r]) == must_fail)) begin
        errors++;
      end
      $display("TB_SSC: %0s, loop %0s, PLL_CI %0d: %0d bytes, %0d wrong, %0d buf err, %0d realign, %0d stops, %0d slips, phase %0.2f to %0.2f ns: %0s",
               ssc, (pll_loop != 0) ? "on" : "off", RX_CI[r], got[r], bad[r], buf_err[r], realigns[r], stops[r],
               slips[r], ph_lo[r], ph_hi[r], (fail != (int'(RX_CI[r]) == must_fail)) ? "FAIL" :
               fail ? "PASS (fails, as it must)" : "PASS");
    end
    $finish;
  end

endmodule : tb_ssc

// -----------------------------------------------------------------------------
// Project:     openSERDES_BFM
// Description: open-source SerDes BFM
// -----------------------------------------------------------------------------
