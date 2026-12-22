// SPDX-License-Identifier: Apache-2.0
// rvbench testbench top. Clock and reset come from C++ (sim/rvbench_main.cpp).
//
// Compile-time configuration (set by rvbench from the DUT manifest):
//   RVBENCH_DUT        module name of the DUT wrapper
//   RVBENCH_BUS_OBI | RVBENCH_BUS_AXI4LITE | RVBENCH_BUS_AXI4
//   RVBENCH_NPORTS     number of bus master ports on the wrapper
//   RVBENCH_AW, RVBENCH_DW, RVBENCH_IDW, RVBENCH_BOOT_ADDR
//   RVBENCH_AXI_ATOMICS  (AXI4 only) the wrapper also has axi_awlock_o, axi_awatop_o, axi_arlock_o
//
// The port contract of the wrapper is documented in docs/dut-interface.md.
`ifndef RVBENCH_DUT
  `error "RVBENCH_DUT must name the DUT wrapper module"
`endif
`ifndef RVBENCH_NPORTS
  `define RVBENCH_NPORTS 2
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
  localparam int N   = `RVBENCH_NPORTS;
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
  logic [N-1:0]         req, gnt, we, rvalid, err;
  logic [N-1:0][AW-1:0] addr;
  logic [N-1:0][SW-1:0] be;
  logic [N-1:0][DW-1:0] wdata, rdata;

  `RVBENCH_DUT u_dut (
    .clk_i, .rst_ni,
    .boot_addr_i (boot_addr),
    .irq_i       (irq),
    .obi_req_o   (req),
    .obi_gnt_i   (gnt),
    .obi_addr_o  (addr),
    .obi_we_o    (we),
    .obi_be_o    (be),
    .obi_wdata_o (wdata),
    .obi_rvalid_i(rvalid),
    .obi_rdata_i (rdata),
    .obi_err_i   (err)
  );

  for (genvar i = 0; i < N; i++) begin : g_port
    rvbench_obi_slave #(.AW(AW), .DW(DW)) u_slave (
      .clk_i, .rst_ni,
      .req_i(req[i]), .gnt_o(gnt[i]), .addr_i(addr[i]), .we_i(we[i]), .be_i(be[i]),
      .wdata_i(wdata[i]), .rvalid_o(rvalid[i]), .rdata_o(rdata[i]), .err_o(err[i])
    );
  end

`elsif RVBENCH_BUS_AXI4LITE
  logic [N-1:0]         awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
  logic [N-1:0][AW-1:0] awaddr, araddr;
  logic [N-1:0][2:0]    awprot, arprot;
  logic [N-1:0][DW-1:0] wdata, rdata;
  logic [N-1:0][SW-1:0] wstrb;
  logic [N-1:0][1:0]    bresp, rresp;

  `RVBENCH_DUT u_dut (
    .clk_i, .rst_ni,
    .boot_addr_i   (boot_addr),
    .irq_i         (irq),
    .axil_awvalid_o(awvalid), .axil_awready_i(awready), .axil_awaddr_o(awaddr), .axil_awprot_o(awprot),
    .axil_wvalid_o (wvalid),  .axil_wready_i (wready),  .axil_wdata_o (wdata),  .axil_wstrb_o (wstrb),
    .axil_bvalid_i (bvalid),  .axil_bready_o (bready),  .axil_bresp_i (bresp),
    .axil_arvalid_o(arvalid), .axil_arready_i(arready), .axil_araddr_o(araddr), .axil_arprot_o(arprot),
    .axil_rvalid_i (rvalid),  .axil_rready_o (rready),  .axil_rdata_i (rdata),  .axil_rresp_i (rresp)
  );

  for (genvar i = 0; i < N; i++) begin : g_port
    rvbench_axi4lite_slave #(.AW(AW), .DW(DW)) u_slave (
      .clk_i, .rst_ni,
      .awvalid_i(awvalid[i]), .awready_o(awready[i]), .awaddr_i(awaddr[i]), .awprot_i(awprot[i]),
      .wvalid_i (wvalid[i]),  .wready_o (wready[i]),  .wdata_i (wdata[i]),  .wstrb_i (wstrb[i]),
      .bvalid_o (bvalid[i]),  .bready_i (bready[i]),  .bresp_o (bresp[i]),
      .arvalid_i(arvalid[i]), .arready_o(arready[i]), .araddr_i(araddr[i]), .arprot_i(arprot[i]),
      .rvalid_o (rvalid[i]),  .rready_i (rready[i]),  .rdata_o (rdata[i]),  .rresp_o (rresp[i])
    );
  end

`elsif RVBENCH_BUS_AXI4
  logic [N-1:0]          awvalid, awready, wvalid, wready, wlast, bvalid, bready;
  logic [N-1:0]          arvalid, arready, rvalid, rready, rlast;
  logic [N-1:0][IDW-1:0] awid, bid, arid, rid;
  logic [N-1:0][AW-1:0]  awaddr, araddr;
  logic [N-1:0][7:0]     awlen, arlen;
  logic [N-1:0][2:0]     awsize, arsize;
  logic [N-1:0][1:0]     awburst, arburst, bresp, rresp;
  logic [N-1:0][DW-1:0]  wdata, rdata;
  logic [N-1:0][SW-1:0]  wstrb;
  logic [N-1:0]          awlock, arlock;
  logic [N-1:0][5:0]     awatop;
`ifndef RVBENCH_AXI_ATOMICS
  assign awlock = '0;
  assign arlock = '0;
  assign awatop = '0;
`endif

  `RVBENCH_DUT u_dut (
    .clk_i, .rst_ni,
    .boot_addr_i  (boot_addr),
    .irq_i        (irq),
    .axi_awvalid_o(awvalid), .axi_awready_i(awready), .axi_awid_o(awid), .axi_awaddr_o(awaddr),
    .axi_awlen_o  (awlen),   .axi_awsize_o (awsize),  .axi_awburst_o(awburst),
    .axi_wvalid_o (wvalid),  .axi_wready_i (wready),  .axi_wdata_o(wdata), .axi_wstrb_o(wstrb),
    .axi_wlast_o  (wlast),
    .axi_bvalid_i (bvalid),  .axi_bready_o (bready),  .axi_bid_i(bid), .axi_bresp_i(bresp),
    .axi_arvalid_o(arvalid), .axi_arready_i(arready), .axi_arid_o(arid), .axi_araddr_o(araddr),
    .axi_arlen_o  (arlen),   .axi_arsize_o (arsize),  .axi_arburst_o(arburst),
    .axi_rvalid_i (rvalid),  .axi_rready_o (rready),  .axi_rid_i(rid), .axi_rdata_i(rdata),
`ifdef RVBENCH_AXI_ATOMICS
    .axi_awlock_o (awlock),  .axi_awatop_o (awatop),  .axi_arlock_o (arlock),
`endif
    .axi_rresp_i  (rresp),   .axi_rlast_i  (rlast)
  );

  for (genvar i = 0; i < N; i++) begin : g_port
    rvbench_axi4_slave #(.AW(AW), .DW(DW), .IDW(IDW)) u_slave (
      .clk_i, .rst_ni,
      .awvalid_i(awvalid[i]), .awready_o(awready[i]), .awid_i(awid[i]), .awaddr_i(awaddr[i]),
      .awlen_i  (awlen[i]),   .awsize_i (awsize[i]),  .awburst_i(awburst[i]),
      .awlock_i (awlock[i]),  .awatop_i (awatop[i]),
      .wvalid_i (wvalid[i]),  .wready_o (wready[i]),  .wdata_i(wdata[i]), .wstrb_i(wstrb[i]), .wlast_i(wlast[i]),
      .bvalid_o (bvalid[i]),  .bready_i (bready[i]),  .bid_o(bid[i]), .bresp_o(bresp[i]),
      .arvalid_i(arvalid[i]), .arready_o(arready[i]), .arid_i(arid[i]), .araddr_i(araddr[i]),
      .arlen_i  (arlen[i]),   .arsize_i (arsize[i]),  .arburst_i(arburst[i]),
      .arlock_i (arlock[i]),
      .rvalid_o (rvalid[i]),  .rready_i (rready[i]),  .rid_o(rid[i]), .rdata_o(rdata[i]),
      .rresp_o  (rresp[i]),   .rlast_o  (rlast[i])
    );
  end

`else
  `error "Define one of RVBENCH_BUS_OBI, RVBENCH_BUS_AXI4LITE, RVBENCH_BUS_AXI4"
`endif
endmodule
