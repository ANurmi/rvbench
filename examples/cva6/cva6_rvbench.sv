// SPDX-License-Identifier: Apache-2.0
// rvbench wrapper for the OpenHW CVA6 (cva6_example_axi). CVA6 has a single AXI4 master
// shared by fetch and data, so the wrapper has only the data interface (rtl.instr_port: false),
// with AXI5 atomics (rtl.axi_atomics: true). See docs/dut-interface.md.
// The CVA6 target (XLEN, extensions, caches) comes from config/target/${TARGET_CFG}.
`include "axi_types.svh"
`include "cvxif_types.svh"

module cva6_rvbench (
  input  logic         clk_i,
  input  logic         rst_ni,
  input  logic [63:0]  boot_addr_i,
  input  logic [31:0]  irq_i,

  // Data interface (AXI4 + AXI5 atomics), also used for instruction fetch
  output logic         data_aw_valid_o,
  input  logic         data_aw_ready_i,
  output logic [4:0]   data_aw_id_o,
  output logic [63:0]  data_aw_addr_o,
  output logic [7:0]   data_aw_len_o,
  output logic [2:0]   data_aw_size_o,
  output logic [1:0]   data_aw_burst_o,
  output logic         data_aw_lock_o,
  output logic [5:0]   data_aw_atop_o,
  output logic         data_w_valid_o,
  input  logic         data_w_ready_i,
  output logic [63:0]  data_w_data_o,
  output logic [7:0]   data_w_strb_o,
  output logic         data_w_last_o,
  input  logic         data_b_valid_i,
  output logic         data_b_ready_o,
  input  logic [4:0]   data_b_id_i,
  input  logic [1:0]   data_b_resp_i,
  output logic         data_ar_valid_o,
  input  logic         data_ar_ready_i,
  output logic [4:0]   data_ar_id_o,
  output logic [63:0]  data_ar_addr_o,
  output logic [7:0]   data_ar_len_o,
  output logic [2:0]   data_ar_size_o,
  output logic [1:0]   data_ar_burst_o,
  output logic         data_ar_lock_o,
  input  logic         data_r_valid_i,
  output logic         data_r_ready_o,
  input  logic [4:0]   data_r_id_i,
  input  logic [63:0]  data_r_data_i,
  input  logic [1:0]   data_r_resp_i,
  input  logic         data_r_last_i
);
  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(cva6_config_pkg::cva6_cfg);
  localparam type axi_ar_chan_t = `AXI_AR_CHAN_T(CVA6Cfg);
  localparam type axi_aw_chan_t = `AXI_AW_CHAN_T(CVA6Cfg);
  localparam type axi_w_chan_t  = `AXI_W_CHAN_T(CVA6Cfg);
  localparam type axi_b_chan_t  = `AXI_B_CHAN_T(CVA6Cfg);
  localparam type axi_r_chan_t  = `AXI_R_CHAN_T(CVA6Cfg);
  localparam type noc_req_t     = `AXI_REQ_T(CVA6Cfg);
  localparam type noc_resp_t    = `AXI_RSP_T(CVA6Cfg);

  localparam type readregflags_t      = `READREGFLAGS_T(CVA6Cfg);
  localparam type writeregflags_t     = `WRITEREGFLAGS_T(CVA6Cfg);
  localparam type id_t                = `ID_T(CVA6Cfg);
  localparam type hartid_t            = `HARTID_T(CVA6Cfg);
  localparam type x_compressed_resp_t = `X_COMPRESSED_RESP_T(CVA6Cfg);
  localparam type x_issue_resp_t      = `X_ISSUE_RESP_T(CVA6Cfg, writeregflags_t, readregflags_t);
  localparam type x_result_t          = `X_RESULT_T(CVA6Cfg, hartid_t, id_t, writeregflags_t);
  localparam type cvxif_resp_t        = `CVXIF_RESP_T(CVA6Cfg, x_compressed_resp_t, x_issue_resp_t, x_result_t);

  noc_req_t    req;
  noc_resp_t   resp;
  cvxif_resp_t cvxif_resp;

  // No coprocessor: accept every CVXIF request and reject every instruction (CVA6's
  // COPRO_NONE tie-off). All-zero would leave offloaded (illegal) instructions waiting.
  always_comb begin
    cvxif_resp                  = '0;
    cvxif_resp.compressed_ready = 1'b1;
    cvxif_resp.issue_ready      = 1'b1;
    cvxif_resp.register_ready   = 1'b1;
  end

  cva6_example_axi #(.CVA6Cfg(CVA6Cfg)) i_cva6 (
    .clk_i,
    .rst_ni,
    .boot_addr_i  (boot_addr_i[CVA6Cfg.VLEN-1:0]),
    .hart_id_i    ('0),
    .irq_i        ({irq_i[9], irq_i[11]}),  // {SEIP, MEIP}
    .ipi_i        (irq_i[3]),               // MSIP
    .time_irq_i   (irq_i[7]),               // MTIP
    .debug_req_i  (1'b0),
    .rvfi_probes_o(),
    .cvxif_req_o  (),
    .cvxif_resp_i (cvxif_resp),
    .noc_req_o    (req),
    .noc_resp_i   (resp),
    .dcls_alarm_o ()
  );

  assign data_aw_valid_o = req.aw_valid;
  assign data_aw_id_o    = req.aw.id;
  assign data_aw_addr_o  = 64'(req.aw.addr);
  assign data_aw_len_o   = req.aw.len;
  assign data_aw_size_o  = req.aw.size;
  assign data_aw_burst_o = req.aw.burst;
  assign data_aw_lock_o  = req.aw.lock;
  assign data_aw_atop_o  = req.aw.atop;
  assign data_w_valid_o  = req.w_valid;
  assign data_w_data_o   = req.w.data;
  assign data_w_strb_o   = req.w.strb;
  assign data_w_last_o   = req.w.last;
  assign data_b_ready_o  = req.b_ready;
  assign data_ar_valid_o = req.ar_valid;
  assign data_ar_id_o    = req.ar.id;
  assign data_ar_addr_o  = 64'(req.ar.addr);
  assign data_ar_len_o   = req.ar.len;
  assign data_ar_size_o  = req.ar.size;
  assign data_ar_burst_o = req.ar.burst;
  assign data_ar_lock_o  = req.ar.lock;
  assign data_r_ready_o  = req.r_ready;

  always_comb begin
    resp          = '0;
    resp.aw_ready = data_aw_ready_i;
    resp.w_ready  = data_w_ready_i;
    resp.ar_ready = data_ar_ready_i;
    resp.b_valid  = data_b_valid_i;
    resp.b.id     = data_b_id_i;
    resp.b.resp   = data_b_resp_i;
    resp.r_valid  = data_r_valid_i;
    resp.r.id     = data_r_id_i;
    resp.r.data   = data_r_data_i;
    resp.r.resp   = data_r_resp_i;
    resp.r.last   = data_r_last_i;
  end
endmodule
