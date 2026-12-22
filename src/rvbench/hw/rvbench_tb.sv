// SPDX-License-Identifier: Apache-2.0
// rvbench testbench top. Clock and reset come from C++ (sim/rvbench_main.cpp).
//
// Compile-time configuration (set by rvbench from the DUT manifest):
//   RVBENCH_DUT        module name of the DUT wrapper
//   RVBENCH_BUS_OBI | RVBENCH_BUS_AXI4LITE | RVBENCH_BUS_AXI4
//   RVBENCH_INSTR_PORT the wrapper has an instruction interface (instr_*) besides data_*
//   RVBENCH_AW, RVBENCH_DW, RVBENCH_IDW, RVBENCH_BOOT_ADDR
//   RVBENCH_AXI_ATOMICS  (AXI4 only) the data interface also has data_awlock_o, data_awatop_o, data_arlock_o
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
  logic          instr_arvalid, instr_arready, instr_rvalid, instr_rready;
  logic [AW-1:0] instr_araddr;
  logic [2:0]    instr_arprot;
  logic [DW-1:0] instr_rdata;
  logic [1:0]    instr_rresp;

  logic          data_awvalid, data_awready, data_wvalid, data_wready, data_bvalid, data_bready;
  logic          data_arvalid, data_arready, data_rvalid, data_rready;
  logic [AW-1:0] data_awaddr, data_araddr;
  logic [2:0]    data_awprot, data_arprot;
  logic [DW-1:0] data_wdata, data_rdata;
  logic [SW-1:0] data_wstrb;
  logic [1:0]    data_bresp, data_rresp;

  `RVBENCH_DUT u_dut (
    .clk_i, .rst_ni,
    .boot_addr_i   (boot_addr),
    .irq_i         (irq),
`ifdef RVBENCH_INSTR_PORT
    .instr_arvalid_o(instr_arvalid), .instr_arready_i(instr_arready),
    .instr_araddr_o (instr_araddr),  .instr_arprot_o (instr_arprot),
    .instr_rvalid_i (instr_rvalid),  .instr_rready_o (instr_rready),
    .instr_rdata_i  (instr_rdata),   .instr_rresp_i  (instr_rresp),
`endif
    .data_awvalid_o(data_awvalid), .data_awready_i(data_awready),
    .data_awaddr_o (data_awaddr),  .data_awprot_o (data_awprot),
    .data_wvalid_o (data_wvalid),  .data_wready_i (data_wready),
    .data_wdata_o  (data_wdata),   .data_wstrb_o  (data_wstrb),
    .data_bvalid_i (data_bvalid),  .data_bready_o (data_bready),  .data_bresp_i(data_bresp),
    .data_arvalid_o(data_arvalid), .data_arready_i(data_arready),
    .data_araddr_o (data_araddr),  .data_arprot_o (data_arprot),
    .data_rvalid_i (data_rvalid),  .data_rready_o (data_rready),
    .data_rdata_i  (data_rdata),   .data_rresp_i  (data_rresp)
  );

`ifdef RVBENCH_INSTR_PORT
  rvbench_axi4lite_slave #(.AW(AW), .DW(DW)) u_instr_slave (
    .clk_i, .rst_ni,
    .awvalid_i(1'b0), .awready_o(), .awaddr_i('0), .awprot_i('0),
    .wvalid_i (1'b0), .wready_o (), .wdata_i ('0), .wstrb_i ('0),
    .bvalid_o (),     .bready_i (1'b1), .bresp_o(),
    .arvalid_i(instr_arvalid), .arready_o(instr_arready), .araddr_i(instr_araddr), .arprot_i(instr_arprot),
    .rvalid_o (instr_rvalid),  .rready_i (instr_rready),  .rdata_o (instr_rdata),  .rresp_o (instr_rresp)
  );
`endif

  rvbench_axi4lite_slave #(.AW(AW), .DW(DW)) u_data_slave (
    .clk_i, .rst_ni,
    .awvalid_i(data_awvalid), .awready_o(data_awready), .awaddr_i(data_awaddr), .awprot_i(data_awprot),
    .wvalid_i (data_wvalid),  .wready_o (data_wready),  .wdata_i (data_wdata),  .wstrb_i (data_wstrb),
    .bvalid_o (data_bvalid),  .bready_i (data_bready),  .bresp_o (data_bresp),
    .arvalid_i(data_arvalid), .arready_o(data_arready), .araddr_i(data_araddr), .arprot_i(data_arprot),
    .rvalid_o (data_rvalid),  .rready_i (data_rready),  .rdata_o (data_rdata),  .rresp_o (data_rresp)
  );

`elsif RVBENCH_BUS_AXI4
  // ----------------------------------------------------------------------- AXI4
  logic           instr_arvalid, instr_arready, instr_rvalid, instr_rready, instr_rlast;
  logic [IDW-1:0] instr_arid, instr_rid;
  logic [AW-1:0]  instr_araddr;
  logic [7:0]     instr_arlen;
  logic [2:0]     instr_arsize;
  logic [1:0]     instr_arburst, instr_rresp;
  logic [DW-1:0]  instr_rdata;

  logic           data_awvalid, data_awready, data_wvalid, data_wready, data_wlast, data_bvalid, data_bready;
  logic           data_arvalid, data_arready, data_rvalid, data_rready, data_rlast;
  logic [IDW-1:0] data_awid, data_bid, data_arid, data_rid;
  logic [AW-1:0]  data_awaddr, data_araddr;
  logic [7:0]     data_awlen, data_arlen;
  logic [2:0]     data_awsize, data_arsize;
  logic [1:0]     data_awburst, data_arburst, data_bresp, data_rresp;
  logic [DW-1:0]  data_wdata, data_rdata;
  logic [SW-1:0]  data_wstrb;
  logic           data_awlock, data_arlock;
  logic [5:0]     data_awatop;
`ifndef RVBENCH_AXI_ATOMICS
  assign data_awlock = 1'b0;
  assign data_arlock = 1'b0;
  assign data_awatop = '0;
`endif

  `RVBENCH_DUT u_dut (
    .clk_i, .rst_ni,
    .boot_addr_i   (boot_addr),
    .irq_i         (irq),
`ifdef RVBENCH_INSTR_PORT
    .instr_arvalid_o(instr_arvalid), .instr_arready_i(instr_arready), .instr_arid_o(instr_arid),
    .instr_araddr_o (instr_araddr),  .instr_arlen_o  (instr_arlen),   .instr_arsize_o(instr_arsize),
    .instr_arburst_o(instr_arburst),
    .instr_rvalid_i (instr_rvalid),  .instr_rready_o (instr_rready),  .instr_rid_i(instr_rid),
    .instr_rdata_i  (instr_rdata),   .instr_rresp_i  (instr_rresp),   .instr_rlast_i(instr_rlast),
`endif
    .data_awvalid_o(data_awvalid), .data_awready_i(data_awready), .data_awid_o(data_awid),
    .data_awaddr_o (data_awaddr),  .data_awlen_o  (data_awlen),   .data_awsize_o(data_awsize),
    .data_awburst_o(data_awburst),
    .data_wvalid_o (data_wvalid),  .data_wready_i (data_wready),  .data_wdata_o(data_wdata),
    .data_wstrb_o  (data_wstrb),   .data_wlast_o  (data_wlast),
    .data_bvalid_i (data_bvalid),  .data_bready_o (data_bready),  .data_bid_i(data_bid), .data_bresp_i(data_bresp),
    .data_arvalid_o(data_arvalid), .data_arready_i(data_arready), .data_arid_o(data_arid),
    .data_araddr_o (data_araddr),  .data_arlen_o  (data_arlen),   .data_arsize_o(data_arsize),
    .data_arburst_o(data_arburst),
`ifdef RVBENCH_AXI_ATOMICS
    .data_awlock_o (data_awlock),  .data_awatop_o (data_awatop),  .data_arlock_o(data_arlock),
`endif
    .data_rvalid_i (data_rvalid),  .data_rready_o (data_rready),  .data_rid_i(data_rid),
    .data_rdata_i  (data_rdata),   .data_rresp_i  (data_rresp),   .data_rlast_i(data_rlast)
  );

`ifdef RVBENCH_INSTR_PORT
  rvbench_axi4_slave #(.AW(AW), .DW(DW), .IDW(IDW)) u_instr_slave (
    .clk_i, .rst_ni,
    .awvalid_i(1'b0), .awready_o(), .awid_i('0), .awaddr_i('0), .awlen_i('0), .awsize_i('0), .awburst_i('0),
    .awlock_i (1'b0), .awatop_i('0),
    .wvalid_i (1'b0), .wready_o (), .wdata_i('0), .wstrb_i('0), .wlast_i(1'b0),
    .bvalid_o (),     .bready_i (1'b1), .bid_o(), .bresp_o(),
    .arvalid_i(instr_arvalid), .arready_o(instr_arready), .arid_i(instr_arid), .araddr_i(instr_araddr),
    .arlen_i  (instr_arlen),   .arsize_i (instr_arsize),  .arburst_i(instr_arburst),
    .arlock_i (1'b0),
    .rvalid_o (instr_rvalid),  .rready_i (instr_rready),  .rid_o(instr_rid), .rdata_o(instr_rdata),
    .rresp_o  (instr_rresp),   .rlast_o  (instr_rlast)
  );
`endif

  rvbench_axi4_slave #(.AW(AW), .DW(DW), .IDW(IDW)) u_data_slave (
    .clk_i, .rst_ni,
    .awvalid_i(data_awvalid), .awready_o(data_awready), .awid_i(data_awid), .awaddr_i(data_awaddr),
    .awlen_i  (data_awlen),   .awsize_i (data_awsize),  .awburst_i(data_awburst),
    .awlock_i (data_awlock),  .awatop_i (data_awatop),
    .wvalid_i (data_wvalid),  .wready_o (data_wready),  .wdata_i(data_wdata), .wstrb_i(data_wstrb),
    .wlast_i  (data_wlast),
    .bvalid_o (data_bvalid),  .bready_i (data_bready),  .bid_o(data_bid), .bresp_o(data_bresp),
    .arvalid_i(data_arvalid), .arready_o(data_arready), .arid_i(data_arid), .araddr_i(data_araddr),
    .arlen_i  (data_arlen),   .arsize_i (data_arsize),  .arburst_i(data_arburst),
    .arlock_i (data_arlock),
    .rvalid_o (data_rvalid),  .rready_i (data_rready),  .rid_o(data_rid), .rdata_o(data_rdata),
    .rresp_o  (data_rresp),   .rlast_o  (data_rlast)
  );

`else
  `error "Define one of RVBENCH_BUS_OBI, RVBENCH_BUS_AXI4LITE, RVBENCH_BUS_AXI4"
`endif
endmodule
