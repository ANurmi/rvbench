// SPDX-License-Identifier: Apache-2.0
// AXI4-Lite slave. One read and one write in flight; AW and W may arrive in any order.
module rvbench_axi4lite_slave import rvbench_dpi_pkg::*; #(
  parameter int AW = 32,
  parameter int DW = 32
) (
  input  logic            clk_i,
  input  logic            rst_ni,
  input  logic            awvalid_i,
  output logic            awready_o,
  input  logic [AW-1:0]   awaddr_i,
  input  logic [2:0]      awprot_i,
  input  logic            wvalid_i,
  output logic            wready_o,
  input  logic [DW-1:0]   wdata_i,
  input  logic [DW/8-1:0] wstrb_i,
  output logic            bvalid_o,
  input  logic            bready_i,
  output logic [1:0]      bresp_o,
  input  logic            arvalid_i,
  output logic            arready_o,
  input  logic [AW-1:0]   araddr_i,
  input  logic [2:0]      arprot_i,
  output logic            rvalid_o,
  input  logic            rready_i,
  output logic [DW-1:0]   rdata_o,
  output logic [1:0]      rresp_o
);
  localparam int NB = DW / 8;

  logic stall_q;
  logic aw_have_q, w_have_q;
  logic [AW-1:0]   awaddr_q;
  logic [DW-1:0]   wdata_q;
  logic [DW/8-1:0] wstrb_q;

  assign arready_o = !rvalid_o && !stall_q;
  assign awready_o = !aw_have_q && !bvalid_o && !stall_q;
  assign wready_o  = !w_have_q && !bvalid_o && !stall_q;

  logic            aw_ok, w_ok;
  logic [AW-1:0]   waddr;
  logic [DW-1:0]   wdata;
  logic [DW/8-1:0] wstrb;
  assign aw_ok = aw_have_q || (awvalid_i && awready_o);
  assign w_ok  = w_have_q || (wvalid_i && wready_o);
  assign waddr = aw_have_q ? awaddr_q : awaddr_i;
  assign wdata = w_have_q ? wdata_q : wdata_i;
  assign wstrb = w_have_q ? wstrb_q : wstrb_i;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      stall_q   <= 1'b0;
      rvalid_o  <= 1'b0;
      rdata_o   <= '0;
      rresp_o   <= 2'b00;
      bresp_o   <= 2'b00;
      bvalid_o  <= 1'b0;
      aw_have_q <= 1'b0;
      w_have_q  <= 1'b0;
      awaddr_q  <= '0;
      wdata_q   <= '0;
      wstrb_q   <= '0;
    end else begin
      stall_q <= ($urandom_range(99) < rvbench_stall());

      if (rvalid_o && rready_i) rvalid_o <= 1'b0;
      if (arvalid_i && arready_o) begin
        rdata_o  <= DW'(rvbench_read(64'(araddr_i) & ~64'(NB - 1), NB));
        rresp_o  <= rvbench_error(64'(araddr_i)) ? 2'b10 : 2'b00;  // SLVERR
        rvalid_o <= 1'b1;
      end

      if (bvalid_o && bready_i) bvalid_o <= 1'b0;
      if (aw_ok && w_ok && !bvalid_o) begin
        rvbench_write(64'(waddr) & ~64'(NB - 1), 64'(wdata), 32'(wstrb), NB);
        bresp_o   <= rvbench_error(64'(waddr)) ? 2'b10 : 2'b00;
        bvalid_o  <= 1'b1;
        aw_have_q <= 1'b0;
        w_have_q  <= 1'b0;
      end else begin
        if (awvalid_i && awready_o) begin
          aw_have_q <= 1'b1;
          awaddr_q  <= awaddr_i;
        end
        if (wvalid_i && wready_o) begin
          w_have_q <= 1'b1;
          wdata_q  <= wdata_i;
          wstrb_q  <= wstrb_i;
        end
      end
    end
  end

  logic unused;
  assign unused = ^{awprot_i, arprot_i};
endmodule
