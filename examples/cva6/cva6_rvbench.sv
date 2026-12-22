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
  output logic         data_awvalid_o,
  input  logic         data_awready_i,
  output logic [4:0]   data_awid_o,
  output logic [63:0]  data_awaddr_o,
  output logic [7:0]   data_awlen_o,
  output logic [2:0]   data_awsize_o,
  output logic [1:0]   data_awburst_o,
  output logic         data_awlock_o,
  output logic [5:0]   data_awatop_o,
  output logic         data_wvalid_o,
  input  logic         data_wready_i,
  output logic [63:0]  data_wdata_o,
  output logic [7:0]   data_wstrb_o,
  output logic         data_wlast_o,
  input  logic         data_bvalid_i,
  output logic         data_bready_o,
  input  logic [4:0]   data_bid_i,
  input  logic [1:0]   data_bresp_i,
  output logic         data_arvalid_o,
  input  logic         data_arready_i,
  output logic [4:0]   data_arid_o,
  output logic [63:0]  data_araddr_o,
  output logic [7:0]   data_arlen_o,
  output logic [2:0]   data_arsize_o,
  output logic [1:0]   data_arburst_o,
  output logic         data_arlock_o,
  input  logic         data_rvalid_i,
  output logic         data_rready_o,
  input  logic [4:0]   data_rid_i,
  input  logic [63:0]  data_rdata_i,
  input  logic [1:0]   data_rresp_i,
  input  logic         data_rlast_i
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

  assign data_awvalid_o = req.aw_valid;
  assign data_awid_o    = req.aw.id;
  assign data_awaddr_o  = 64'(req.aw.addr);
  assign data_awlen_o   = req.aw.len;
  assign data_awsize_o  = req.aw.size;
  assign data_awburst_o = req.aw.burst;
  assign data_awlock_o  = req.aw.lock;
  assign data_awatop_o  = req.aw.atop;
  assign data_wvalid_o  = req.w_valid;
  assign data_wdata_o   = req.w.data;
  assign data_wstrb_o   = req.w.strb;
  assign data_wlast_o   = req.w.last;
  assign data_bready_o  = req.b_ready;
  assign data_arvalid_o = req.ar_valid;
  assign data_arid_o    = req.ar.id;
  assign data_araddr_o  = 64'(req.ar.addr);
  assign data_arlen_o   = req.ar.len;
  assign data_arsize_o  = req.ar.size;
  assign data_arburst_o = req.ar.burst;
  assign data_arlock_o  = req.ar.lock;
  assign data_rready_o  = req.r_ready;

  always_comb begin
    resp          = '0;
    resp.aw_ready = data_awready_i;
    resp.w_ready  = data_wready_i;
    resp.ar_ready = data_arready_i;
    resp.b_valid  = data_bvalid_i;
    resp.b.id     = data_bid_i;
    resp.b.resp   = data_bresp_i;
    resp.r_valid  = data_rvalid_i;
    resp.r.id     = data_rid_i;
    resp.r.data   = data_rdata_i;
    resp.r.resp   = data_rresp_i;
    resp.r.last   = data_rlast_i;
  end
endmodule
