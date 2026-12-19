// SPDX-License-Identifier: Apache-2.0
// CV32E40P behind OBI->AXI bridges: demonstrates (and tests) rvbench's AXI4-Lite and
// AXI4 port contracts. One module per protocol, both reusing the OBI wrapper.

// ----------------------------------------------------------------- AXI4-Lite
module cv32e40p_rvbench_axil (
  input  logic             clk_i,
  input  logic             rst_ni,
  input  logic [31:0]      boot_addr_i,
  input  logic [31:0]      irq_i,
  output logic [1:0]       axil_awvalid_o,
  input  logic [1:0]       axil_awready_i,
  output logic [1:0][31:0] axil_awaddr_o,
  output logic [1:0][2:0]  axil_awprot_o,
  output logic [1:0]       axil_wvalid_o,
  input  logic [1:0]       axil_wready_i,
  output logic [1:0][31:0] axil_wdata_o,
  output logic [1:0][3:0]  axil_wstrb_o,
  input  logic [1:0]       axil_bvalid_i,
  output logic [1:0]       axil_bready_o,
  input  logic [1:0][1:0]  axil_bresp_i,
  output logic [1:0]       axil_arvalid_o,
  input  logic [1:0]       axil_arready_i,
  output logic [1:0][31:0] axil_araddr_o,
  output logic [1:0][2:0]  axil_arprot_o,
  input  logic [1:0]       axil_rvalid_i,
  output logic [1:0]       axil_rready_o,
  input  logic [1:0][31:0] axil_rdata_i,
  input  logic [1:0][1:0]  axil_rresp_i
);
  logic [1:0]       req, gnt, we, rvalid;
  logic [1:0][31:0] addr, wdata, rdata;
  logic [1:0][3:0]  be;

  cv32e40p_rvbench u_core (
    .clk_i, .rst_ni, .boot_addr_i, .irq_i,
    .obi_req_o(req), .obi_gnt_i(gnt), .obi_addr_o(addr), .obi_we_o(we), .obi_be_o(be),
    .obi_wdata_o(wdata), .obi_rvalid_i(rvalid), .obi_rdata_i(rdata), .obi_err_i(2'b00)
  );

  for (genvar i = 0; i < 2; i++) begin : g_port
    obi2axi #(.AW(32), .DW(32)) u_bridge (
      .clk_i, .rst_ni,
      .req_i(req[i]), .gnt_o(gnt[i]), .addr_i(addr[i]), .we_i(we[i]), .be_i(be[i]), .wdata_i(wdata[i]),
      .rvalid_o(rvalid[i]), .rdata_o(rdata[i]),
      .awvalid_o(axil_awvalid_o[i]), .awready_i(axil_awready_i[i]), .awaddr_o(axil_awaddr_o[i]),
      .awid_o(), .awlen_o(), .awsize_o(), .awburst_o(),
      .wvalid_o(axil_wvalid_o[i]), .wready_i(axil_wready_i[i]), .wdata_o(axil_wdata_o[i]),
      .wstrb_o(axil_wstrb_o[i]), .wlast_o(),
      .bvalid_i(axil_bvalid_i[i]), .bready_o(axil_bready_o[i]),
      .arvalid_o(axil_arvalid_o[i]), .arready_i(axil_arready_i[i]), .araddr_o(axil_araddr_o[i]),
      .arid_o(), .arlen_o(), .arsize_o(), .arburst_o(),
      .rvalid_i(axil_rvalid_i[i]), .rready_o(axil_rready_o[i]), .rdata_i(axil_rdata_i[i])
    );
    assign axil_awprot_o[i] = 3'b000;
    assign axil_arprot_o[i] = i == 0 ? 3'b100 : 3'b000;  // instruction port marks fetches
  end

  logic unused;
  assign unused = ^{axil_bresp_i, axil_rresp_i};
endmodule

// ---------------------------------------------------------------------- AXI4
module cv32e40p_rvbench_axi4 (
  input  logic             clk_i,
  input  logic             rst_ni,
  input  logic [31:0]      boot_addr_i,
  input  logic [31:0]      irq_i,
  output logic [1:0]       axi_awvalid_o,
  input  logic [1:0]       axi_awready_i,
  output logic [1:0][3:0]  axi_awid_o,
  output logic [1:0][31:0] axi_awaddr_o,
  output logic [1:0][7:0]  axi_awlen_o,
  output logic [1:0][2:0]  axi_awsize_o,
  output logic [1:0][1:0]  axi_awburst_o,
  output logic [1:0]       axi_wvalid_o,
  input  logic [1:0]       axi_wready_i,
  output logic [1:0][31:0] axi_wdata_o,
  output logic [1:0][3:0]  axi_wstrb_o,
  output logic [1:0]       axi_wlast_o,
  input  logic [1:0]       axi_bvalid_i,
  output logic [1:0]       axi_bready_o,
  input  logic [1:0][3:0]  axi_bid_i,
  input  logic [1:0][1:0]  axi_bresp_i,
  output logic [1:0]       axi_arvalid_o,
  input  logic [1:0]       axi_arready_i,
  output logic [1:0][3:0]  axi_arid_o,
  output logic [1:0][31:0] axi_araddr_o,
  output logic [1:0][7:0]  axi_arlen_o,
  output logic [1:0][2:0]  axi_arsize_o,
  output logic [1:0][1:0]  axi_arburst_o,
  input  logic [1:0]       axi_rvalid_i,
  output logic [1:0]       axi_rready_o,
  input  logic [1:0][3:0]  axi_rid_i,
  input  logic [1:0][31:0] axi_rdata_i,
  input  logic [1:0][1:0]  axi_rresp_i,
  input  logic [1:0]       axi_rlast_i
);
  logic [1:0]       req, gnt, we, rvalid;
  logic [1:0][31:0] addr, wdata, rdata;
  logic [1:0][3:0]  be;

  cv32e40p_rvbench u_core (
    .clk_i, .rst_ni, .boot_addr_i, .irq_i,
    .obi_req_o(req), .obi_gnt_i(gnt), .obi_addr_o(addr), .obi_we_o(we), .obi_be_o(be),
    .obi_wdata_o(wdata), .obi_rvalid_i(rvalid), .obi_rdata_i(rdata), .obi_err_i(2'b00)
  );

  for (genvar i = 0; i < 2; i++) begin : g_port
    obi2axi #(.AW(32), .DW(32), .IDW(4), .ID_VALUE(4'(i + 1))) u_bridge (
      .clk_i, .rst_ni,
      .req_i(req[i]), .gnt_o(gnt[i]), .addr_i(addr[i]), .we_i(we[i]), .be_i(be[i]), .wdata_i(wdata[i]),
      .rvalid_o(rvalid[i]), .rdata_o(rdata[i]),
      .awvalid_o(axi_awvalid_o[i]), .awready_i(axi_awready_i[i]), .awaddr_o(axi_awaddr_o[i]),
      .awid_o(axi_awid_o[i]), .awlen_o(axi_awlen_o[i]), .awsize_o(axi_awsize_o[i]), .awburst_o(axi_awburst_o[i]),
      .wvalid_o(axi_wvalid_o[i]), .wready_i(axi_wready_i[i]), .wdata_o(axi_wdata_o[i]),
      .wstrb_o(axi_wstrb_o[i]), .wlast_o(axi_wlast_o[i]),
      .bvalid_i(axi_bvalid_i[i]), .bready_o(axi_bready_o[i]),
      .arvalid_o(axi_arvalid_o[i]), .arready_i(axi_arready_i[i]), .araddr_o(axi_araddr_o[i]),
      .arid_o(axi_arid_o[i]), .arlen_o(axi_arlen_o[i]), .arsize_o(axi_arsize_o[i]), .arburst_o(axi_arburst_o[i]),
      .rvalid_i(axi_rvalid_i[i]), .rready_o(axi_rready_o[i]), .rdata_i(axi_rdata_i[i])
    );
  end

  logic unused;
  assign unused = ^{axi_bid_i, axi_bresp_i, axi_rid_i, axi_rresp_i, axi_rlast_i};
endmodule
