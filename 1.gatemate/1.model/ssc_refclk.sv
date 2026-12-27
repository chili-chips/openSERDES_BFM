// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause

//==========================================================================
// openSERDES_BFM * open-source SerDes BFM
//--------------------------------------------------------------------------
// Description:
//   A reference clock for simulation, with an optional spread spectrum
//   (SSC): down-spread from 0 to -SSC_PPM, at SSC_KHZ, triangle or sine.
//   PCIe: up to 5000 ppm down, 30 to 33 kHz (PCIe 2.1 base spec 4.3.7.1).
//   OFFSET_PPM shifts the whole clock (+: faster). One clock to both link
//   ends is a common-clock system, as a PCIe slot and its card.
//
//   The SerDes BFM's PLL follows its reference at once, so SSC alone moves
//   both ends together. With +serdes_pll_loop=1 the BFM's ADPLL loop must
//   track it, with PLL_CI and PLL_CP (ccfpga_serdes.BFM.sv).
//
//   Run-time overrides, every instance: +ssc_ppm=<depth> (0: off),
//   +ssc_khz=<modulation>, +ssc_profile=triangle|sine.
//
//   Each edge time is the integral of the frequency, kept in real ns from
//   time 0, so rounding to the time precision does not add up.
//   Not part of bfm.filelist: a test bench compiles it when it needs it.
//==========================================================================
module ssc_refclk
  import ccfpga_serdes_pkg::*;
#(
    parameter real          FREQ_MHZ    = 100.0,        // nominal
    parameter real          OFFSET_PPM  = 0.0,          // +: faster
    parameter real          SSC_PPM     = 0.0,          // down-spread depth; 0: off
    parameter real          SSC_KHZ     = 31.5,         // modulation
    parameter ssc_profile_t SSC_PROFILE = SSC_TRIANGLE
) (
    output logic clk_o
);

  real          ssc_ppm = SSC_PPM;
  real          ssc_khz = SSC_KHZ;
  ssc_profile_t profile = SSC_PROFILE;

  // the frequency offset at t ns, relative: 0 down to -ssc_ppm
  function automatic real ssc_dev(real t);
    real ph, shape;
    ph = t * ssc_khz * 1.0e-6;
    ph = ph - $floor(ph);
    if (profile == SSC_SINE) begin
      shape = 0.5 - 0.5 * $cos(2.0 * 3.14159265358979 * ph);
    end
    else begin
      shape = (ph < 0.5) ? 2.0 * ph : 2.0 - 2.0 * ph;
    end
    return -ssc_ppm * 1.0e-6 * shape;
  endfunction

  initial begin : gen
    real   t, f;
    string s;
    void'($value$plusargs("ssc_ppm=%f", ssc_ppm));
    void'($value$plusargs("ssc_khz=%f", ssc_khz));
    if ($value$plusargs("ssc_profile=%s", s)) begin
      profile = (s == "sine") ? SSC_SINE : SSC_TRIANGLE;
    end
    if (ssc_ppm != 0.0) begin
      $display("%m: SSC %.0f ppm down-spread at %.2f kHz, %0s", ssc_ppm, ssc_khz,
               (profile == SSC_SINE) ? "sine" : "triangle");
    end
    clk_o = 1'b0;
    t     = 0.0;
    forever begin
      f = FREQ_MHZ * (1.0 + OFFSET_PPM * 1.0e-6 + ssc_dev(t));
      t = t + 500.0 / f;  // half a period, ns
      /* verilator lint_off ZERODLY */  // never 0: t grows each edge
      #(t * 1ns - $realtime);
      /* verilator lint_on ZERODLY */
      clk_o = ~clk_o;
    end
  end : gen

endmodule : ssc_refclk

// -----------------------------------------------------------------------------
// Project:     openSERDES_BFM
// Description: open-source SerDes BFM
// -----------------------------------------------------------------------------
