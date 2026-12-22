// SPDX-License-Identifier: Apache-2.0
// CV32E40P behind OBI->AXI bridges: demonstrates (and tests) rvbench's AXI4-Lite and
// AXI4 port contracts. One module per protocol, both reusing the OBI wrapper. The
// instruction bridge only ever reads, so only its AR and R channels are used.

// ----------------------------------------------------------------- AXI4-Lite
module cv32e40p_rvbench_axil (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic [31:0] boot_addr_i,
  input  logic [31:0] irq_i,

  // Instruction interface (AXI4-Lite, read-only)
  output logic        instr_arvalid_o,
  input  logic        instr_arready_i,
  output logic [31:0] instr_araddr_o,
  output logic [2:0]  instr_arprot_o,
  input  logic        instr_rvalid_i,
  output logic        instr_rready_o,
  input  logic [31:0] instr_rdata_i,
  input  logic [1:0]  instr_rresp_i,

  // Data interface (AXI4-Lite)
  output logic        data_awvalid_o,
  input  logic        data_awready_i,
  output logic [31:0] data_awaddr_o,
  output logic [2:0]  data_awprot_o,
  output logic        data_wvalid_o,
  input  logic        data_wready_i,
  output logic [31:0] data_wdata_o,
  output logic [3:0]  data_wstrb_o,
  input  logic        data_bvalid_i,
  output logic        data_bready_o,
  input  logic [1:0]  data_bresp_i,
  output logic        data_arvalid_o,
  input  logic        data_arready_i,
  output logic [31:0] data_araddr_o,
  output logic [2:0]  data_arprot_o,
  input  logic        data_rvalid_i,
  output logic        data_rready_o,
  input  logic [31:0] data_rdata_i,
  input  logic [1:0]  data_rresp_i
);
  logic        instr_req, instr_gnt, instr_rvalid;
  logic [31:0] instr_addr, instr_rdata;
  logic        data_req, data_gnt, data_we, data_rvalid;
  logic [31:0] data_addr, data_wdata, data_rdata;
  logic [3:0]  data_be;

  cv32e40p_rvbench u_core (
    .clk_i, .rst_ni, .boot_addr_i, .irq_i,
    .instr_req_o(instr_req), .instr_gnt_i(instr_gnt), .instr_addr_o(instr_addr),
    .instr_rvalid_i(instr_rvalid), .instr_rdata_i(instr_rdata), .instr_err_i(1'b0),
    .data_req_o(data_req), .data_gnt_i(data_gnt), .data_addr_o(data_addr), .data_we_o(data_we),
    .data_be_o(data_be), .data_wdata_o(data_wdata),
    .data_rvalid_i(data_rvalid), .data_rdata_i(data_rdata), .data_err_i(1'b0)
  );

  obi2axi #(.AW(32), .DW(32)) u_instr_bridge (
    .clk_i, .rst_ni,
    .req_i(instr_req), .gnt_o(instr_gnt), .addr_i(instr_addr), .we_i(1'b0), .be_i(4'hF), .wdata_i('0),
    .rvalid_o(instr_rvalid), .rdata_o(instr_rdata),
    .awvalid_o(), .awready_i(1'b0), .awaddr_o(), .awid_o(), .awlen_o(), .awsize_o(), .awburst_o(),
    .wvalid_o(), .wready_i(1'b0), .wdata_o(), .wstrb_o(), .wlast_o(),
    .bvalid_i(1'b0), .bready_o(),
    .arvalid_o(instr_arvalid_o), .arready_i(instr_arready_i), .araddr_o(instr_araddr_o),
    .arid_o(), .arlen_o(), .arsize_o(), .arburst_o(),
    .rvalid_i(instr_rvalid_i), .rready_o(instr_rready_o), .rdata_i(instr_rdata_i)
  );
  assign instr_arprot_o = 3'b100;  // instruction access

  obi2axi #(.AW(32), .DW(32)) u_data_bridge (
    .clk_i, .rst_ni,
    .req_i(data_req), .gnt_o(data_gnt), .addr_i(data_addr), .we_i(data_we), .be_i(data_be),
    .wdata_i(data_wdata), .rvalid_o(data_rvalid), .rdata_o(data_rdata),
    .awvalid_o(data_awvalid_o), .awready_i(data_awready_i), .awaddr_o(data_awaddr_o),
    .awid_o(), .awlen_o(), .awsize_o(), .awburst_o(),
    .wvalid_o(data_wvalid_o), .wready_i(data_wready_i), .wdata_o(data_wdata_o),
    .wstrb_o(data_wstrb_o), .wlast_o(),
    .bvalid_i(data_bvalid_i), .bready_o(data_bready_o),
    .arvalid_o(data_arvalid_o), .arready_i(data_arready_i), .araddr_o(data_araddr_o),
    .arid_o(), .arlen_o(), .arsize_o(), .arburst_o(),
    .rvalid_i(data_rvalid_i), .rready_o(data_rready_o), .rdata_i(data_rdata_i)
  );
  assign data_awprot_o = 3'b000;
  assign data_arprot_o = 3'b000;

  logic unused;
  assign unused = ^{instr_rresp_i, data_bresp_i, data_rresp_i};
endmodule

// ---------------------------------------------------------------------- AXI4
module cv32e40p_rvbench_axi4 (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic [31:0] boot_addr_i,
  input  logic [31:0] irq_i,

  // Instruction interface (AXI4, read-only)
  output logic        instr_arvalid_o,
  input  logic        instr_arready_i,
  output logic [3:0]  instr_arid_o,
  output logic [31:0] instr_araddr_o,
  output logic [7:0]  instr_arlen_o,
  output logic [2:0]  instr_arsize_o,
  output logic [1:0]  instr_arburst_o,
  input  logic        instr_rvalid_i,
  output logic        instr_rready_o,
  input  logic [3:0]  instr_rid_i,
  input  logic [31:0] instr_rdata_i,
  input  logic [1:0]  instr_rresp_i,
  input  logic        instr_rlast_i,

  // Data interface (AXI4)
  output logic        data_awvalid_o,
  input  logic        data_awready_i,
  output logic [3:0]  data_awid_o,
  output logic [31:0] data_awaddr_o,
  output logic [7:0]  data_awlen_o,
  output logic [2:0]  data_awsize_o,
  output logic [1:0]  data_awburst_o,
  output logic        data_wvalid_o,
  input  logic        data_wready_i,
  output logic [31:0] data_wdata_o,
  output logic [3:0]  data_wstrb_o,
  output logic        data_wlast_o,
  input  logic        data_bvalid_i,
  output logic        data_bready_o,
  input  logic [3:0]  data_bid_i,
  input  logic [1:0]  data_bresp_i,
  output logic        data_arvalid_o,
  input  logic        data_arready_i,
  output logic [3:0]  data_arid_o,
  output logic [31:0] data_araddr_o,
  output logic [7:0]  data_arlen_o,
  output logic [2:0]  data_arsize_o,
  output logic [1:0]  data_arburst_o,
  input  logic        data_rvalid_i,
  output logic        data_rready_o,
  input  logic [3:0]  data_rid_i,
  input  logic [31:0] data_rdata_i,
  input  logic [1:0]  data_rresp_i,
  input  logic        data_rlast_i
);
  logic        instr_req, instr_gnt, instr_rvalid;
  logic [31:0] instr_addr, instr_rdata;
  logic        data_req, data_gnt, data_we, data_rvalid;
  logic [31:0] data_addr, data_wdata, data_rdata;
  logic [3:0]  data_be;

  cv32e40p_rvbench u_core (
    .clk_i, .rst_ni, .boot_addr_i, .irq_i,
    .instr_req_o(instr_req), .instr_gnt_i(instr_gnt), .instr_addr_o(instr_addr),
    .instr_rvalid_i(instr_rvalid), .instr_rdata_i(instr_rdata), .instr_err_i(1'b0),
    .data_req_o(data_req), .data_gnt_i(data_gnt), .data_addr_o(data_addr), .data_we_o(data_we),
    .data_be_o(data_be), .data_wdata_o(data_wdata),
    .data_rvalid_i(data_rvalid), .data_rdata_i(data_rdata), .data_err_i(1'b0)
  );

  obi2axi #(.AW(32), .DW(32), .IDW(4), .ID_VALUE(4'd1)) u_instr_bridge (
    .clk_i, .rst_ni,
    .req_i(instr_req), .gnt_o(instr_gnt), .addr_i(instr_addr), .we_i(1'b0), .be_i(4'hF), .wdata_i('0),
    .rvalid_o(instr_rvalid), .rdata_o(instr_rdata),
    .awvalid_o(), .awready_i(1'b0), .awaddr_o(), .awid_o(), .awlen_o(), .awsize_o(), .awburst_o(),
    .wvalid_o(), .wready_i(1'b0), .wdata_o(), .wstrb_o(), .wlast_o(),
    .bvalid_i(1'b0), .bready_o(),
    .arvalid_o(instr_arvalid_o), .arready_i(instr_arready_i), .araddr_o(instr_araddr_o),
    .arid_o(instr_arid_o), .arlen_o(instr_arlen_o), .arsize_o(instr_arsize_o), .arburst_o(instr_arburst_o),
    .rvalid_i(instr_rvalid_i), .rready_o(instr_rready_o), .rdata_i(instr_rdata_i)
  );

  obi2axi #(.AW(32), .DW(32), .IDW(4), .ID_VALUE(4'd2)) u_data_bridge (
    .clk_i, .rst_ni,
    .req_i(data_req), .gnt_o(data_gnt), .addr_i(data_addr), .we_i(data_we), .be_i(data_be),
    .wdata_i(data_wdata), .rvalid_o(data_rvalid), .rdata_o(data_rdata),
    .awvalid_o(data_awvalid_o), .awready_i(data_awready_i), .awaddr_o(data_awaddr_o),
    .awid_o(data_awid_o), .awlen_o(data_awlen_o), .awsize_o(data_awsize_o), .awburst_o(data_awburst_o),
    .wvalid_o(data_wvalid_o), .wready_i(data_wready_i), .wdata_o(data_wdata_o),
    .wstrb_o(data_wstrb_o), .wlast_o(data_wlast_o),
    .bvalid_i(data_bvalid_i), .bready_o(data_bready_o),
    .arvalid_o(data_arvalid_o), .arready_i(data_arready_i), .araddr_o(data_araddr_o),
    .arid_o(data_arid_o), .arlen_o(data_arlen_o), .arsize_o(data_arsize_o), .arburst_o(data_arburst_o),
    .rvalid_i(data_rvalid_i), .rready_o(data_rready_o), .rdata_i(data_rdata_i)
  );

  logic unused;
  assign unused = ^{instr_rid_i, instr_rresp_i, instr_rlast_i, data_bid_i, data_bresp_i, data_rid_i,
                    data_rresp_i, data_rlast_i};
endmodule
