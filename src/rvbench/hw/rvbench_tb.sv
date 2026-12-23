// SPDX-License-Identifier: Apache-2.0
// rvbench testbench top. Clock and reset come from C++ (sim/rvbench_main.cpp).
//
// Compile-time configuration (set by rvbench from the DUT manifest):
//   RVBENCH_DUT        module name of the DUT wrapper
//   RVBENCH_BUS_OBI | RVBENCH_BUS_AXI4LITE | RVBENCH_BUS_AXI4
//   RVBENCH_INSTR_PORT the wrapper has an instruction interface (instr_*) besides data_*
//   RVBENCH_AW, RVBENCH_DW, RVBENCH_IDW, RVBENCH_BOOT_ADDR
//   RVBENCH_AXI_ATOMICS  (AXI4 only) the data interface also has data_aw_lock_o, data_aw_atop_o, data_ar_lock_o
//
// The port contract of the wrapper is documented in docs/dut-interface.md: a read-only
// instruction interface instr_* and a read/write data interface data_*, each with its own slave.
`ifndef RVBENCH_DUT
  `error "RVBENCH_DUT must name the DUT wrapper module"
`endif
`ifndef RVBENCH_AW
  `define RVBENCH_AW 32
`endif
`ifndef RVBENCH_DW
  `define RVBENCH_DW 32
`endif
`ifndef RVBENCH_IDW
  `define RVBENCH_IDW 4
`endif
`ifndef RVBENCH_BOOT_ADDR
  `define RVBENCH_BOOT_ADDR 32'h8000_0000
`endif

module rvbench_tb import rvbench_dpi_pkg::*; (
  input logic clk_i,
  input logic rst_ni
);
  localparam int AW  = `RVBENCH_AW;
  localparam int DW  = `RVBENCH_DW;
  localparam int IDW = `RVBENCH_IDW;
  localparam int SW  = DW / 8;

  logic [AW-1:0] boot_addr;
  logic [31:0]   irq;
  assign boot_addr = AW'(`RVBENCH_BOOT_ADDR);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) irq <= '0;
    else         irq <= rvbench_irq();
  end

`ifdef RVBENCH_BUS_OBI
  // ------------------------------------------------------------------------ OBI
  logic          instr_req, instr_gnt, instr_rvalid, instr_err;
  logic [AW-1:0] instr_addr;
  logic [DW-1:0] instr_rdata;

  logic          data_req, data_gnt, data_we, data_rvalid, data_err;
  logic [AW-1:0] data_addr;
  logic [SW-1:0] data_be;
  logic [DW-1:0] data_wdata, data_rdata;

  `RVBENCH_DUT u_dut (
    .clk_i, .rst_ni,
    .boot_addr_i   (boot_addr),
    .irq_i         (irq),
`ifdef RVBENCH_INSTR_PORT
    .instr_req_o   (instr_req),
    .instr_gnt_i   (instr_gnt),
    .instr_addr_o  (instr_addr),
    .instr_rvalid_i(instr_rvalid),
    .instr_rdata_i (instr_rdata),
    .instr_err_i   (instr_err),
`endif
    .data_req_o    (data_req),
    .data_gnt_i    (data_gnt),
    .data_addr_o   (data_addr),
    .data_we_o     (data_we),
    .data_be_o     (data_be),
    .data_wdata_o  (data_wdata),
    .data_rvalid_i (data_rvalid),
    .data_rdata_i  (data_rdata),
    .data_err_i    (data_err)
  );

`ifdef RVBENCH_INSTR_PORT
  rvbench_obi_slave #(.AW(AW), .DW(DW)) u_instr_slave (
    .clk_i, .rst_ni,
    .req_i(instr_req), .gnt_o(instr_gnt), .addr_i(instr_addr), .we_i(1'b0), .be_i('1), .wdata_i('0),
    .rvalid_o(instr_rvalid), .rdata_o(instr_rdata), .err_o(instr_err)
  );
`endif

  rvbench_obi_slave #(.AW(AW), .DW(DW)) u_data_slave (
    .clk_i, .rst_ni,
    .req_i(data_req), .gnt_o(data_gnt), .addr_i(data_addr), .we_i(data_we), .be_i(data_be),
    .wdata_i(data_wdata), .rvalid_o(data_rvalid), .rdata_o(data_rdata), .err_o(data_err)
  );

`elsif RVBENCH_BUS_AXI4LITE
  // ------------------------------------------------------------------ AXI4-Lite
  logic          instr_ar_valid, instr_ar_ready, instr_r_valid, instr_r_ready;
  logic [AW-1:0] instr_ar_addr;
  logic [2:0]    instr_ar_prot;
  logic [DW-1:0] instr_r_data;
  logic [1:0]    instr_r_resp;

  logic          data_aw_valid, data_aw_ready, data_w_valid, data_w_ready, data_b_valid, data_b_ready;
  logic          data_ar_valid, data_ar_ready, data_r_valid, data_r_ready;
  logic [AW-1:0] data_aw_addr, data_ar_addr;
  logic [2:0]    data_aw_prot, data_ar_prot;
  logic [DW-1:0] data_w_data, data_r_data;
  logic [SW-1:0] data_w_strb;
  logic [1:0]    data_b_resp, data_r_resp;

  `RVBENCH_DUT u_dut (
    .clk_i, .rst_ni,
    .boot_addr_i   (boot_addr),
    .irq_i         (irq),
`ifdef RVBENCH_INSTR_PORT
    .instr_ar_valid_o(instr_ar_valid), .instr_ar_ready_i(instr_ar_ready),
    .instr_ar_addr_o (instr_ar_addr),  .instr_ar_prot_o (instr_ar_prot),
    .instr_r_valid_i (instr_r_valid),  .instr_r_ready_o (instr_r_ready),
    .instr_r_data_i  (instr_r_data),   .instr_r_resp_i  (instr_r_resp),
`endif
    .data_aw_valid_o(data_aw_valid), .data_aw_ready_i(data_aw_ready),
    .data_aw_addr_o (data_aw_addr),  .data_aw_prot_o (data_aw_prot),
    .data_w_valid_o (data_w_valid),  .data_w_ready_i (data_w_ready),
    .data_w_data_o  (data_w_data),   .data_w_strb_o  (data_w_strb),
    .data_b_valid_i (data_b_valid),  .data_b_ready_o (data_b_ready),  .data_b_resp_i(data_b_resp),
    .data_ar_valid_o(data_ar_valid), .data_ar_ready_i(data_ar_ready),
    .data_ar_addr_o (data_ar_addr),  .data_ar_prot_o (data_ar_prot),
    .data_r_valid_i (data_r_valid),  .data_r_ready_o (data_r_ready),
    .data_r_data_i  (data_r_data),   .data_r_resp_i  (data_r_resp)
  );

`ifdef RVBENCH_INSTR_PORT
  rvbench_axi4lite_slave #(.AW(AW), .DW(DW)) u_instr_slave (
    .clk_i, .rst_ni,
    .awvalid_i(1'b0), .awready_o(), .awaddr_i('0), .awprot_i('0),
    .wvalid_i (1'b0), .wready_o (), .wdata_i ('0), .wstrb_i ('0),
    .bvalid_o (),     .bready_i (1'b1), .bresp_o(),
    .arvalid_i(instr_ar_valid), .arready_o(instr_ar_ready), .araddr_i(instr_ar_addr), .arprot_i(instr_ar_prot),
    .rvalid_o (instr_r_valid),  .rready_i (instr_r_ready),  .rdata_o (instr_r_data),  .rresp_o (instr_r_resp)
  );
`endif

  rvbench_axi4lite_slave #(.AW(AW), .DW(DW)) u_data_slave (
    .clk_i, .rst_ni,
    .awvalid_i(data_aw_valid), .awready_o(data_aw_ready), .awaddr_i(data_aw_addr), .awprot_i(data_aw_prot),
    .wvalid_i (data_w_valid),  .wready_o (data_w_ready),  .wdata_i (data_w_data),  .wstrb_i (data_w_strb),
    .bvalid_o (data_b_valid),  .bready_i (data_b_ready),  .bresp_o (data_b_resp),
    .arvalid_i(data_ar_valid), .arready_o(data_ar_ready), .araddr_i(data_ar_addr), .arprot_i(data_ar_prot),
    .rvalid_o (data_r_valid),  .rready_i (data_r_ready),  .rdata_o (data_r_data),  .rresp_o (data_r_resp)
  );

`elsif RVBENCH_BUS_AXI4
  // ----------------------------------------------------------------------- AXI4
  logic           instr_ar_valid, instr_ar_ready, instr_r_valid, instr_r_ready, instr_r_last;
  logic [IDW-1:0] instr_ar_id, instr_r_id;
  logic [AW-1:0]  instr_ar_addr;
  logic [7:0]     instr_ar_len;
  logic [2:0]     instr_ar_size;
  logic [1:0]     instr_ar_burst, instr_r_resp;
  logic [DW-1:0]  instr_r_data;

  logic           data_aw_valid, data_aw_ready, data_w_valid, data_w_ready, data_w_last, data_b_valid, data_b_ready;
  logic           data_ar_valid, data_ar_ready, data_r_valid, data_r_ready, data_r_last;
  logic [IDW-1:0] data_aw_id, data_b_id, data_ar_id, data_r_id;
  logic [AW-1:0]  data_aw_addr, data_ar_addr;
  logic [7:0]     data_aw_len, data_ar_len;
  logic [2:0]     data_aw_size, data_ar_size;
  logic [1:0]     data_aw_burst, data_ar_burst, data_b_resp, data_r_resp;
  logic [DW-1:0]  data_w_data, data_r_data;
  logic [SW-1:0]  data_w_strb;
  logic           data_aw_lock, data_ar_lock;
  logic [5:0]     data_aw_atop;
`ifndef RVBENCH_AXI_ATOMICS
  assign data_aw_lock = 1'b0;
  assign data_ar_lock = 1'b0;
  assign data_aw_atop = '0;
`endif

  `RVBENCH_DUT u_dut (
    .clk_i, .rst_ni,
    .boot_addr_i   (boot_addr),
    .irq_i         (irq),
`ifdef RVBENCH_INSTR_PORT
    .instr_ar_valid_o(instr_ar_valid), .instr_ar_ready_i(instr_ar_ready), .instr_ar_id_o(instr_ar_id),
    .instr_ar_addr_o (instr_ar_addr),  .instr_ar_len_o  (instr_ar_len),   .instr_ar_size_o(instr_ar_size),
    .instr_ar_burst_o(instr_ar_burst),
    .instr_r_valid_i (instr_r_valid),  .instr_r_ready_o (instr_r_ready),  .instr_r_id_i(instr_r_id),
    .instr_r_data_i  (instr_r_data),   .instr_r_resp_i  (instr_r_resp),   .instr_r_last_i(instr_r_last),
`endif
    .data_aw_valid_o(data_aw_valid), .data_aw_ready_i(data_aw_ready), .data_aw_id_o(data_aw_id),
    .data_aw_addr_o (data_aw_addr),  .data_aw_len_o  (data_aw_len),   .data_aw_size_o(data_aw_size),
    .data_aw_burst_o(data_aw_burst),
    .data_w_valid_o (data_w_valid),  .data_w_ready_i (data_w_ready),  .data_w_data_o(data_w_data),
    .data_w_strb_o  (data_w_strb),   .data_w_last_o  (data_w_last),
    .data_b_valid_i (data_b_valid),  .data_b_ready_o (data_b_ready),  .data_b_id_i(data_b_id), .data_b_resp_i(data_b_resp),
    .data_ar_valid_o(data_ar_valid), .data_ar_ready_i(data_ar_ready), .data_ar_id_o(data_ar_id),
    .data_ar_addr_o (data_ar_addr),  .data_ar_len_o  (data_ar_len),   .data_ar_size_o(data_ar_size),
    .data_ar_burst_o(data_ar_burst),
`ifdef RVBENCH_AXI_ATOMICS
    .data_aw_lock_o (data_aw_lock),  .data_aw_atop_o (data_aw_atop),  .data_ar_lock_o(data_ar_lock),
`endif
    .data_r_valid_i (data_r_valid),  .data_r_ready_o (data_r_ready),  .data_r_id_i(data_r_id),
    .data_r_data_i  (data_r_data),   .data_r_resp_i  (data_r_resp),   .data_r_last_i(data_r_last)
  );

`ifdef RVBENCH_INSTR_PORT
  rvbench_axi4_slave #(.AW(AW), .DW(DW), .IDW(IDW)) u_instr_slave (
    .clk_i, .rst_ni,
    .awvalid_i(1'b0), .awready_o(), .awid_i('0), .awaddr_i('0), .awlen_i('0), .awsize_i('0), .awburst_i('0),
    .awlock_i (1'b0), .awatop_i('0),
    .wvalid_i (1'b0), .wready_o (), .wdata_i('0), .wstrb_i('0), .wlast_i(1'b0),
    .bvalid_o (),     .bready_i (1'b1), .bid_o(), .bresp_o(),
    .arvalid_i(instr_ar_valid), .arready_o(instr_ar_ready), .arid_i(instr_ar_id), .araddr_i(instr_ar_addr),
    .arlen_i  (instr_ar_len),   .arsize_i (instr_ar_size),  .arburst_i(instr_ar_burst),
    .arlock_i (1'b0),
    .rvalid_o (instr_r_valid),  .rready_i (instr_r_ready),  .rid_o(instr_r_id), .rdata_o(instr_r_data),
    .rresp_o  (instr_r_resp),   .rlast_o  (instr_r_last)
  );
`endif

  rvbench_axi4_slave #(.AW(AW), .DW(DW), .IDW(IDW)) u_data_slave (
    .clk_i, .rst_ni,
    .awvalid_i(data_aw_valid), .awready_o(data_aw_ready), .awid_i(data_aw_id), .awaddr_i(data_aw_addr),
    .awlen_i  (data_aw_len),   .awsize_i (data_aw_size),  .awburst_i(data_aw_burst),
    .awlock_i (data_aw_lock),  .awatop_i (data_aw_atop),
    .wvalid_i (data_w_valid),  .wready_o (data_w_ready),  .wdata_i(data_w_data), .wstrb_i(data_w_strb),
    .wlast_i  (data_w_last),
    .bvalid_o (data_b_valid),  .bready_i (data_b_ready),  .bid_o(data_b_id), .bresp_o(data_b_resp),
    .arvalid_i(data_ar_valid), .arready_o(data_ar_ready), .arid_i(data_ar_id), .araddr_i(data_ar_addr),
    .arlen_i  (data_ar_len),   .arsize_i (data_ar_size),  .arburst_i(data_ar_burst),
    .arlock_i (data_ar_lock),
    .rvalid_o (data_r_valid),  .rready_i (data_r_ready),  .rid_o(data_r_id), .rdata_o(data_r_data),
    .rresp_o  (data_r_resp),   .rlast_o  (data_r_last)
  );

`else
  `error "Define one of RVBENCH_BUS_OBI, RVBENCH_BUS_AXI4LITE, RVBENCH_BUS_AXI4"
`endif
endmodule
