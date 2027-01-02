[![Stars](https://badgen.net/github/stars/chili-chips/openSERDES_BFM?label=Stars)](https://github.com/chili-chips/openSERDES_BFM/stargazers)
[![GitLab:Mirror](https://badgen.net/badge/GitLab/Mirror/08C)](https://gitlab.com/chili-chips/openSERDES_BFM)
[![License:BSD-3](https://badgen.net/badge/License/BSD-3/blue)](LICENSES)
[![REUSE:Compliant](https://badgen.net/badge/REUSE/Compliant/green)](REUSE.toml)
[![GateMate:Pass](https://badgen.net/badge/GateMate/Pass/green)](1.gatemate)
[![IHP-SG13G2:TODO](https://badgen.net/badge/IHP%20SG13G2/TODO/red)](2.ihp-sg13g2)
[![GF180MCU:TODO](https://badgen.net/badge/GF180MCU/TODO/red)](3.gf180mcu)
[![Verilator:Pass](https://badgen.net/badge/Verilator/Pass/green)](#self-test)
[![Icarus:Pass](https://badgen.net/badge/Icarus/Pass/green)](#self-test)
[![XSIM:WIP](https://badgen.net/badge/XSIM/WIP/orange)](#self-test)
[![JanusHDL:YES](https://badgen.net/badge/JanusHDL/YES/green)](#self-test)
[![8b10b-Formal:Pass](https://badgen.net/badge/8b10b%20Formal/Pass/green)](1.gatemate/2.formal)
[![WaveCrux:YES](https://badgen.net/badge/WaveCrux/YES/green)](https://wavecrux.app)
[![Verible:YES](https://badgen.net/badge/Verible/YES/green)](https://github.com/chipsalliance/verible)

# openSERDES_BFM

<div align="center">
  <img alt="openSERDES_BFM logo" width="25%" src="0.doc/artwork/openSERDES_BFM.hex.png">
</div>

Open-source simulation models (bus functional models, BFMs) of SerDes hard macros and IP. One Target per SerDes. Each BFM has the SerDes's ports and parameters, so a design simulates as built, with open tools, and builds for silicon from the same instance.

### Made for portability

| Target | SerDes | Process / vendor | Status |
|-----|---|---|---|
| [1.gatemate](1.gatemate/README.md) | GateMate `CC_SERDES` hard macro, at its `ccfpga_serdes` wrapper level | [CologneChip](https://colognechip.com) GateMate FPGA | 🟢 working: Verilator, Icarus, XSIM, JanusHDL and the 8b/10b proofs pass ([self-test](#self-test)) |
| [2.ihp-sg13g2](2.ihp-sg13g2/README.md) | [BRICD](https://www.thebricd.org)'s Open-SERDES | 130 nm SiGe BiCMOS, [IHP](https://www.ihp-microelectronics.com) [SG13G2](https://github.com/IHP-GmbH/IHP-Open-PDK) | 🔴 TODO: the BFM follows the silicon design |
| [3.gf180mcu](3.gf180mcu/README.md) | open-source SerDes | 180 nm CMOS, GlobalFoundries [GF180MCU](https://github.com/google/gf180mcu-pdk) | 🔴 TODO: the BFM follows the silicon design |

### How is it made?!

<div align="center">
  <img alt="openSERDES_BFM block diagram, Target 1: a design instantiates ccfpga_serdes once; the file list picks ccfpga_serdes.SYNTH.sv (CC_SERDES in the GateMate) or ccfpga_serdes.BFM.sv, which has the register file, PLL, reset sequencers and loopbacks, a TX path (8b/10b encoder and PRBS, TX buffer, serializer) and an RX path (receiver by CDR_MODEL, comma alignment, 8b/10b decoder and PRBS checker, RX buffer with clock correction)" width="100%" src="0.doc/images/openSERDES_BFM.block-diagram.drawio.png">
</div>

---
---
# Target 1: GateMate

<div align="center">
  <a href="https://colognechip.com"><img width="30%" alt="CologneChip logo" src="0.doc/artwork/Cologne-Chip.logo.png"></a>
  &nbsp;&nbsp;
  <a href="https://colognechip.com/programmable-logic/gatemate/"><img width="30%" alt="GateMate logo" src="0.doc/artwork/GateMate.png"></a>
</div>

A behavioural model of the SerDes of CologneChip's [GateMate FPGA](https://colognechip.com/programmable-logic/gatemate/), the `CC_SERDES` hard macro, made from CologneChip's datasheet DS1001 and their simulation model. It takes the module name, ports and parameters of their simulation model, `ccfpga_serdes`, so it drops in for it. `ccfpga_serdes.SYNTH.sv` puts `CC_SERDES` behind the same ports for the chip: the file list picks one.

Three levels of serial line and receiver (`CDR_MODEL`: `NONE`, `FAST`, `ACCURATE`), 8b/10b, PRBS, comma alignment, RX buffer with clock correction, reset sequencers, register file, PLL (with an optional ADPLL loop for a spread-spectrum REFCLK), electrical idle, receiver detection, loopback. Details, settings and where it differs from DS1001: [1.gatemate](1.gatemate/README.md).

### Self-test

```sh
cd 1.gatemate/3.sim-regression
make sim_modes    # Verilator: the CDR_MODELs against each other, PRBS, registers, then tb_rules
make sim_ssc      # Verilator: a spread-spectrum REFCLK, the ADPLL loop with PLL_CI 1 and 4
make sim_icarus   # Icarus: tb_modes and tb_rules, each CDR_MODEL
make sim_xsim     # Vivado XSIM: tb_modes at 64 bits, each CDR_MODEL, then tb_rules
make sim_janushdl # JanusHDL: as sim_xsim
make formal       # 8b/10b proofs: Yosys (read_slang) and Icarus
make              # sim_modes, sim_icarus, formal
make sanity       # the sanity list
make regression   # the regression list
make waves        # the waveforms for WaveCrux (below)
make lint         # Verible on the BFM and the test benches (lint.verible)
make clean        # removes work/
```

CI runs `make lint` (`lint.yml`) and [qa-kit](qa-kit)'s hygiene: reuse, line endings, local paths, AI credits (`hygiene.yml`; locally `bash qa-kit/hygiene/run-hygiene.sh` from the top).

The Makefile has one target per simulator; there is no `SIM=` switch. Builds and logs go to `work/` (git-ignored).

- **Sanity** (`make sanity`, after every change): the proofs and a few runs on each simulator, about 2 minutes.
- **Regression** (`make regression`, before a push): every simulator target in full and the proofs, about 12 minutes.
- XSIM's `tb_rules` runs are listed as known failures (below): they do not fail a list, and pass it once the simulator is fixed.
- Sanity also runs JanusHDL `--race-detect` on `tb_rules`: a race not on the known list (`RACES_OK` in `run-sanity.sh`, empty now) fails it.

Results (WSL2 Ubuntu 24.04, wall clock with the build; 🟢 passes, 🟠 partly, 🔴 does not run):

| Simulator | `tb_modes` | `tb_rules` | Time |
|---|---|---|---|
| 🟢 Verilator 5.055 | PASS, 38 runs, 9 mode comparisons | PASS, 6 runs | 561 s for `make sim_modes` (16 builds); one run 0.04 s |
| 🟢 Icarus 14.0 (devel) | PASS, 15 runs | PASS, 6 runs | 33 s for `make sim_icarus` |
| 🟠 Vivado XSIM 2026.2 | PASS, 64 bits, each `CDR_MODEL` | no: the simulator kernel dies (`FATAL_ERROR`, a double free) with the testbench's line delay: [#9](https://github.com/chili-chips/openSERDES_BFM/issues/9) | about 4 s build, 4 s run, each |
| 🟢 JanusHDL 0.22.0 | PASS, 3 runs | PASS, 6 of 6 runs | 126 s for `make sim_janushdl` |
| 🟢 Yosys 0.70 + Icarus (`make formal`) | 8b/10b: 6 of 6 proved | | 19 s |

**Open upstream issues behind the results above:**

| Tool | Issue | What | State |
|---|---|---|---|
| Vivado XSIM | [AMD forum](https://adaptivesupport.amd.com/s/question/0D5Pd000026YeziKAC/xsim-20261-simulation-engine-not-responding-at-an-event-control-in-a-forked-process-of-a-behavioral-model), ours [#1](https://github.com/chili-chips/openSERDES_BFM/issues/1) | 2026.1: "Simulation engine not responding" at an event control in a forked process | open (worked around) |
| Vivado XSIM | [#9](https://github.com/chili-chips/openSERDES_BFM/issues/9) | 2026.1 and 2026.2: the kernel dies (`FATAL_ERROR`, a double free) in `tb_rules`, with its queue line delay | open |
| JanusHDL | [#8](https://github.com/chili-chips/openSERDES_BFM/issues/8) | 0.21.0 feature request: `--race-detect` to tell a harmless `always_comb` re-read from a glitch that reaches an edge | open |

### Waveforms

`make waves` runs `tb_modes` (64 bits, `ACCURATE`) and `tb_rules` (64 bits, `FAST`) once each, dumped whole, and writes `work/waves/verilator.tb_modes.fst`, `verilator.tb_rules.fst` and a [WaveCrux](https://wavecrux.app) session for each (`.wavecrux`, File > Open). `WAVES_SIM=icarus` does the same on Icarus. Rows: clocks, resets and PLL lock (yellow), TX data, K flags and line (orange), RX line, CDR lock, recovered clock, data and 8b/10b and alignment flags (blue).

<div align="center">
  <img alt="WaveCrux Pro on the Verilator tb_modes dump (64 bits, ACCURATE CDR), 59 us: reset releases, the PLL locks, the TX clock and data start, TX ready, the line toggles, the RX CDR locks, then comma alignment and RX data, with no 8b/10b, disparity, buffer or PRBS errors" width="100%" src="0.doc/images/wavecrux.tb_modes-bringup.png">
</div>

A whole bring-up in 59 µs: reset, PLL lock, TX ready, the line, CDR lock, comma alignment, then data with no 8b/10b, disparity or PRBS error.

<div align="center">
  <img alt="WaveCrux Pro, the same run at 40 us, 60 ns wide: 64-bit words of counting bytes go out on tx_d, serialised onto TX_SERIO_P_B bit by bit; the line comes back on RX_SERIO_P_B, and the recovered words come out on rx_d" width="100%" src="0.doc/images/wavecrux.tb_modes-traffic.png">
</div>

The same run at full traffic, 60 ns of it: 64-bit words of counting bytes (`tx_d`), every bit of them on the line (`TX_SERIO_P_B`, `RX_SERIO_P_B`), and the words recovered (`rx_d`).

<div align="center">
  <img alt="WaveCrux Pro on openCologne-PCIE's serial-link run (EP=rtl IFACE=serial), at 76 us during link training: the BFM's 64-bit words with K28.5 (COM, 0xbc) in byte 0 go out bit by bit on TX_SERIO_P_B, decoded as TS1 link=0 lane=0; the partner's TS2s come in on RX_SERIO_P_B and come out deserialised, with COM in byte 4" width="100%" src="0.doc/images/wavecrux.ocp-serializer.png">
</div>

The BFM in [openCologne-PCIE](https://github.com/chili-chips/openCologne-PCIE)'s serial-link run, during link training: 64-bit words with COM (K28.5, `bc`) in byte 0 go out bit by bit, decoded as TS1 ordered sets by the [PCIE decoders](https://github.com/Ferrite-Engineering/wavecrux-decoders). The partner's TS2s come back deserialised, with COM in byte 4.

A session binds by signal number, which differs between simulators, so each FST gets its own (`wavecrux-session.py`). `tb_modes.wavecrux` and `tb_rules.wavecrux` next to the Makefile are for the Verilator dumps. Needs `fst2vcd` (GTKWave).

### How to use it in your project

Add it as a submodule, e.g. at `2.rtl/1.phy/openSERDES_BFM`:

```sh
git submodule add https://github.com/chili-chips/openSERDES_BFM.git 2.rtl/1.phy/openSERDES_BFM
```

Then include the Target's file list in yours (paths in a list are relative to the list; `filelist.sh` renders one to absolute paths):

- simulation: `-F 1.gatemate/1.model/bfm.filelist` (the package, then the model)
- synthesis: `-F 1.gatemate/1.model/synth.filelist` (`ccfpga_serdes.SYNTH.sv`)
- Verilator: `1.gatemate/1.model/ccfpga_serdes.vlt` turns lint off for the model; `CDR_MODEL` is a define (`+define+CDR_MODEL=FAST`)
- timescale: none in the HDL; give `1ns/10ps` on the simulator command line. Verilator `--timescale 1ns/10ps`, XSIM `xelab --timescale 1ns/10ps`, Icarus a command file (`iverilog -c FILE`, the file holding `+timescale+1ns/10ps`); JanusHDL always uses 1ns/1ps

Used by [openCologne](https://github.com/chili-chips/openCologne) (`7.SerDes/1.openSERDES_BFM`) and [openCologne-PCIE](https://github.com/chili-chips/openCologne-PCIE) (`2.rtl/1.phy/2.openSERDES_BFM`), as a git submodule of both.

<div align="center">
  <a href="https://github.com/chili-chips/openCologne"><img width="13%" alt="openCologne project logo" src="0.doc/artwork/openCologne.hex.NGI.png"></a>
  <a href="https://github.com/chili-chips/openCologne-PCIE"><img width="16%" alt="openCologne-PCIE project logo" src="0.doc/artwork/openCologne-PCIE.hex.png"></a>
</div>

#### License

BSD-3-Clause (`REUSE.toml`, `LICENSES/`; `reuse lint` passes), but for [`ccfpga_serdes.SYNTH.sv`](1.gatemate/1.model/ccfpga_serdes.SYNTH.sv): 0BSD. It is synthesized into every bitstream that uses it, and 0BSD needs no notice with a bitstream. The logos in `0.doc/artwork/`, except our own, belong to their owners and are shown for acknowledgment only (`LicenseRef-Third-Party-Document`).

CologneChip's datasheets (DS1001 and others) and their simulation model are not open-licensed and are not in this repository. Get them from [CologneChip](https://colognechip.com/programmable-logic/gatemate/).

#### Credits and Acknowledgments

The `CC_SERDES` hard macro of the GateMate FPGA, its datasheet DS1001 and the `ccfpga_serdes` simulation model it follows are [CologneChip](https://colognechip.com)'s. The BFM is by Chili.CHIPS; it is not a CologneChip product.

The BFMs are by Chili.CHIPS; this repository is volunteer work. Target 1 was developed and proven in the test jigs of two of our projects, both sponsored by [NLnet](https://nlnet.nl):

- [openCologne](https://github.com/chili-chips/openCologne): developed in `7.SerDes`, its IC Link PHY tests and test jigs.
- [openCologne-PCIE](https://github.com/chili-chips/openCologne-PCIE): behind its PHY, under the PIPE, MAC and DLL, to the full PCIE Endpoint on the serial line.

#### References

- [CologneChip](https://colognechip.com): the [GateMate FPGA](https://colognechip.com/programmable-logic/gatemate/), its datasheet DS1001 (the SerDes, section 2.5) and user guide UG1001
- [openCologne](https://github.com/chili-chips/openCologne) and [openCologne-PCIE](https://github.com/chili-chips/openCologne-PCIE): the projects Target 1 came from
- [ngscopeclient](https://www.ngscopeclient.org): open-source signal analysis for oscilloscopes and logic analyzers, with protocol decoders


---
---
# Target 2: ihp-sg13g2

<div align="center">
  <a href="https://www.thebricd.org"><img width="100%" alt="BRICD's Open-SERDES project: an open high-speed serial transceiver in IHP's 130 nm SiGe BiCMOS SG13G2, with a channel-to-GDS flow on open tools; transmitter (serializer, FFE, driver), channel, receiver (CTLE, sampler, CDR, deserializer)" src="0.doc/artwork/BRICD.Open-SERDES.png"></a>
</div>

TODO

#### References

- [BRICD](https://www.thebricd.org)'s Open-SERDES
- [OpenSERDES](https://github.com/SparcLab/OpenSERDES), Purdue SPARC Lab: an all-digital, process-portable SerDes in SKY130; paper "OpenSerDes: An Open Source Process-Portable All-Digital Serial Link", DATE 2021 ([PDF](https://sparclab.github.io/Sparclab-website/static/pdfs/c/DATE_KGK_OpenSerdes.pdf), [IEEE](https://ieeexplore.ieee.org/document/9474250))
- 130nm SiGe BiCMOS [SG13G2](https://github.com/IHP-GmbH/IHP-Open-PDK)
- [IHP](https://www.ihp-microelectronics.com)

---
---
# Target 3: gf180mcu

TODO

#### References

- GlobalFoundries [GF180MCU PDK](https://github.com/google/gf180mcu-pdk)
- [wafer.space](https://wafer.space)


---
---
# Community Outreach

**Contributions upstream** from this project: issues, ideas, offers and test cases, open and closed. Thanks to the maintainers who attended to them. Details of the open ones: [Self-test](#self-test). The issues from the 7.SerDes work this BFM came from: [openCologne 7.SerDes](https://github.com/chili-chips/openCologne/blob/main/7.SerDes/README.md#community-outreach).

<table>
<tr><th><sub>Tool</sub></th><th><sub>Contribution</sub></th><th><sub>What</sub></th><th><sub>State</sub></th></tr>
<tr><td><sub>Vivado XSIM</sub></td><td><sub><a href="https://adaptivesupport.amd.com/s/question/0D5Pd000026YeziKAC/xsim-20261-simulation-engine-not-responding-at-an-event-control-in-a-forked-process-of-a-behavioral-model">AMD forum</a>, ours <a href="https://github.com/chili-chips/openSERDES_BFM/issues/1">#1</a></sub></td><td><sub>2026.1: "Simulation engine not responding" at an event control in a forked process of the TX reset sequence</sub></td><td><sub>open (worked around)</sub></td></tr>
<tr><td><sub>Vivado XSIM</sub></td><td><sub><a href="https://github.com/chili-chips/openSERDES_BFM/issues/9">#9</a></sub></td><td><sub>2026.1 and 2026.2: the kernel dies (<code>FATAL_ERROR</code>, a double free) in <code>tb_rules</code>, with its queue line delay</sub></td><td><sub>open</sub></td></tr>
<tr><td><sub>JanusHDL</sub></td><td><sub><a href="https://github.com/chili-chips/openCologne/issues/12">openCologne#12</a></sub></td><td><sub>0.17.0: an element of a queue of <code>realtime</code> is read as a bit-select (<code>tb_modes.sv:294</code>)</sub></td><td><sub>closed (fixed in 0.21.0)</sub></td></tr>
<tr><td><sub>JanusHDL</sub></td><td><sub><a href="https://github.com/chili-chips/openCologne/issues/13">openCologne#13</a></sub></td><td><sub>0.17.0: a run-time write to an element of a packed struct member (<code>ccfpga_serdes.BFM.sv:440</code>)</sub></td><td><sub>closed (fixed in 0.21.0)</sub></td></tr>
<tr><td><sub>JanusHDL</sub></td><td><sub><a href="https://github.com/chili-chips/openSERDES_BFM/issues/7">#7</a></sub></td><td><sub>0.21.0: a size cast of an instance parameter, <code>W'(inst.P)</code>, at run time (<code>tb_modes.sv:361</code>)</sub></td><td><sub>closed (fixed in 0.22.0)</sub></td></tr>
<tr><td><sub>JanusHDL</sub></td><td><sub><a href="https://github.com/chili-chips/openSERDES_BFM/issues/8">#8</a></sub></td><td><sub>0.21.0 feature request: <code>--race-detect</code> to tell a harmless <code>always_comb</code> re-read from a glitch that reaches an edge</sub></td><td><sub>open</sub></td></tr>
<tr><td><sub>Icarus Verilog</sub></td><td><sub><a href="https://github.com/steveicarus/iverilog/issues/1877">iverilog#1877</a></sub></td><td><sub>14.0 (devel) feature request: a queue of a packed struct; worked around with <code>bit [81:0]</code> (<a href="https://github.com/chili-chips/openSERDES_BFM/issues/10">#10</a>)</sub></td><td><sub>open</sub></td></tr>
<tr><td><sub>Icarus Verilog</sub></td><td><sub><a href="https://github.com/steveicarus/iverilog/issues/1882">iverilog#1882</a></sub></td><td><sub>feature request: race detection and a process-order portability check (<a href="https://github.com/chili-chips/openSERDES_BFM/issues/11">#11</a>)</sub></td><td><sub>open</sub></td></tr>
<tr><td><sub>Verilator</sub></td><td><sub><a href="https://github.com/verilator/verilator/issues/9326">verilator#9326</a></sub></td><td><sub>feature request: race detection and a process-order portability check (<a href="https://github.com/chili-chips/openSERDES_BFM/issues/11">#11</a>)</sub></td><td><sub>open</sub></td></tr>
<tr><td><sub>Verilator</sub></td><td><sub><a href="https://github.com/verilator/verilator/issues/9265">verilator#9265</a> (our <a href="https://github.com/verilator/verilator/issues/9265#issuecomment-7083237425">comment</a>)</sub></td><td><sub>5.055: <code>always @(x)</code> with <code>fork ... join_none</code> does not converge; our case: the fork only reads <code>x</code></sub></td><td><sub>open</sub></td></tr>
</table>

JanusHDL has no public tracker (closed source, so it can read encrypted IP): its issues are in our repos, under the [`JanusHDL` label](https://github.com/issues?q=org%3Achili-chips+label%3AJanusHDL).

A sampler of relevant posts:

- [End2End sim of PCIE link between Lattice and GateMate](https://lnkd.in/p/gpXvyHxD) (LinkedIn)

<div align="center">
  <img width="80%" alt="Lab view of a solid End2End sim" src="0.doc/images/lab-view-of-solid-end2end-sim.png">
</div>


---
---
# Opensource Tooling

All SerDes models are **`purposely designed to run on open-source and/or free simulators`**. The project is grateful to their developers, maintainers and wider community that keeps using and improving them. One of our objectives is also to provide first-hand feedback on these verification staples, as well as a robust test and regression jig for them. Towards that goal, we also validate with Vivado XSIM, which serves as baseline / reference point.

<div align="center">
  <a href="https://www.veripool.org/verilator"><img width="25%" alt="Verilator logo" src="0.doc/artwork/Verilator.logo.png"></a>
  <a href="https://github.com/steveicarus/iverilog"><img width="10%" alt="Icarus Verilog logo" src="0.doc/artwork/Icarus-Verilog.logo.png"></a>
  <a href="https://que.no/janushdl"><img width="25%" alt="JanusHDL logo" src="0.doc/artwork/JanusHDL.logo.png"></a>
</div>

<div align="center">
  <a href="https://wavecrux.app"><img width="25%" alt="WaveCrux logo" src="0.doc/artwork/WaveCrux.logo.png"></a>
  <a href="https://github.com/chipsalliance/verible"><img width="18%" alt="Verible logo" src="0.doc/artwork/Verible.logo.png"></a>
</div>

- **Simulators and Linters**: [Verilator](https://www.veripool.org/verilator), [Icarus Verilog](https://github.com/steveicarus/iverilog), [JanusHDL](https://que.no/janushdl/), Vivado XSIM
- **Formal**: [Yosys](https://github.com/YosysHQ/yosys)
  - SystemVerilog front-end: [yosys-slang](https://github.com/povik/yosys-slang)
- **Waveforms, Protocol Decoders, Checkers**: [WaveCrux](https://wavecrux.app)
- **Neat Formatting, Lint**: [Verible](https://github.com/chipsalliance/verible), `make lint` in `1.gatemate/3.sim-regression`

---
## GenAI

Our repo may contain elements of work facilitated by modern GenAI tools <img alt="Claude" height="16" src="https://cdn.simpleicons.org/claude/D97757">, used under the guidance and supervision of the blood-and-flesh developers.

In the end, it is us, the human devs, who are fully responsible for any shortfalls you may uncover while tapping into repo resources.

---
## Star and cite

If this project helps your work, give it a ⭐ and cite it 📚:

> Chili.CHIPS (2026). *openSERDES_BFM: an open-source protocol-agnostic simulation model of the GateMate FPGA SerDes*. https://github.com/chili-chips/openSERDES_BFM

```bibtex
@software{openserdes_bfm,
  author = {{Chili.CHIPS}},
  title  = {openSERDES_BFM: an open-source protocol-agnostic simulation model of the GateMate FPGA SerDes},
  year   = {2026},
  url    = {https://github.com/chili-chips/openSERDES_BFM}
}
```

--------------------
#### End of Document
