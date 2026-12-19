// SPDX-License-Identifier: Apache-2.0
// rvbench wrapper for the OpenHW CVA6 (cva6_example_axi), one AXI4 port with AXI5 atomics.
// The CVA6 target (XLEN, extensions, caches) comes from config/target/${TARGET_CFG}.
// rvbench port contract: docs/dut-interface.md (axi4, ports: 1, rtl.axi_atomics: true).
`include "axi_types.svh"
`include "cvxif_types.svh"

module cva6_rvbench (
  input  logic            clk_i,
  input  logic            rst_ni,
  input  logic [63:0]     boot_addr_i,
  input  logic [31:0]     irq_i,

  output logic [0:0]      axi_awvalid_o,
  input  logic [0:0]      axi_awready_i,
  output logic [0:0][4:0] axi_awid_o,
  output logic [0:0][63:0] axi_awaddr_o,
  output logic [0:0][7:0] axi_awlen_o,
  output logic [0:0][2:0] axi_awsize_o,
  output logic [0:0][1:0] axi_awburst_o,
  output logic [0:0]      axi_awlock_o,
  output logic [0:0][5:0] axi_awatop_o,
  output logic [0:0]      axi_wvalid_o,
  input  logic [0:0]      axi_wready_i,
  output logic [0:0][63:0] axi_wdata_o,
  output logic [0:0][7:0] axi_wstrb_o,
  output logic [0:0]      axi_wlast_o,
  input  logic [0:0]      axi_bvalid_i,
  output logic [0:0]      axi_bready_o,
  input  logic [0:0][4:0] axi_bid_i,
  input  logic [0:0][1:0] axi_bresp_i,
  output logic [0:0]      axi_arvalid_o,
  input  logic [0:0]      axi_arready_i,
  output logic [0:0][4:0] axi_arid_o,
  output logic [0:0][63:0] axi_araddr_o,
  output logic [0:0][7:0] axi_arlen_o,
  output logic [0:0][2:0] axi_arsize_o,
  output logic [0:0][1:0] axi_arburst_o,
  output logic [0:0]      axi_arlock_o,
  input  logic [0:0]      axi_rvalid_i,
  output logic [0:0]      axi_rready_o,
  input  logic [0:0][4:0] axi_rid_i,
  input  logic [0:0][63:0] axi_rdata_i,
  input  logic [0:0][1:0] axi_rresp_i,
  input  logic [0:0]      axi_rlast_i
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

  assign axi_awvalid_o[0] = req.aw_valid;
  assign axi_awid_o[0]    = req.aw.id;
  assign axi_awaddr_o[0]  = 64'(req.aw.addr);
  assign axi_awlen_o[0]   = req.aw.len;
  assign axi_awsize_o[0]  = req.aw.size;
  assign axi_awburst_o[0] = req.aw.burst;
  assign axi_awlock_o[0]  = req.aw.lock;
  assign axi_awatop_o[0]  = req.aw.atop;
  assign axi_wvalid_o[0]  = req.w_valid;
  assign axi_wdata_o[0]   = req.w.data;
  assign axi_wstrb_o[0]   = req.w.strb;
  assign axi_wlast_o[0]   = req.w.last;
  assign axi_bready_o[0]  = req.b_ready;
  assign axi_arvalid_o[0] = req.ar_valid;
  assign axi_arid_o[0]    = req.ar.id;
  assign axi_araddr_o[0]  = 64'(req.ar.addr);
  assign axi_arlen_o[0]   = req.ar.len;
  assign axi_arsize_o[0]  = req.ar.size;
  assign axi_arburst_o[0] = req.ar.burst;
  assign axi_arlock_o[0]  = req.ar.lock;
  assign axi_rready_o[0]  = req.r_ready;

  always_comb begin
    resp          = '0;
    resp.aw_ready = axi_awready_i[0];
    resp.w_ready  = axi_wready_i[0];
    resp.ar_ready = axi_arready_i[0];
    resp.b_valid  = axi_bvalid_i[0];
    resp.b.id     = axi_bid_i[0];
    resp.b.resp   = axi_bresp_i[0];
    resp.r_valid  = axi_rvalid_i[0];
    resp.r.id     = axi_rid_i[0];
    resp.r.data   = axi_rdata_i[0];
    resp.r.resp   = axi_rresp_i[0];
    resp.r.last   = axi_rlast_i[0];
  end
endmodule
