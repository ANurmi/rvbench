// SPDX-License-Identifier: Apache-2.0
// OBI (Open Bus Interface) slave: req/gnt address phase, rvalid response phase.
// Every granted request gets its response in the next cycle, in order, so any
// number of outstanding transactions is supported. Grants are withheld randomly
// when +rvbench_stall=N is given. Addresses outside RAM and IO answer with err.
module rvbench_obi_slave import rvbench_dpi_pkg::*; #(
  parameter int AW = 32,
  parameter int DW = 32
) (
  input  logic            clk_i,
  input  logic            rst_ni,
  input  logic            req_i,
  output logic            gnt_o,
  input  logic [AW-1:0]   addr_i,
  input  logic            we_i,
  input  logic [DW/8-1:0] be_i,
  input  logic [DW-1:0]   wdata_i,
  output logic            rvalid_o,
  output logic [DW-1:0]   rdata_o,
  output logic            err_o
);
  localparam int NB = DW / 8;

  logic stall_q;
  logic [63:0] word_addr;
  assign word_addr = 64'(addr_i) & ~64'(NB - 1);
  assign gnt_o = req_i && !stall_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      stall_q  <= 1'b0;
      rvalid_o <= 1'b0;
      rdata_o  <= '0;
      err_o    <= 1'b0;
    end else begin
      stall_q  <= ($urandom_range(99) < rvbench_stall());
      rvalid_o <= req_i && gnt_o;
      err_o    <= req_i && gnt_o && rvbench_error(word_addr);
      if (req_i && gnt_o) begin
        if (we_i) rvbench_write(word_addr, 64'(wdata_i), 32'(be_i), NB);
        else      rdata_o <= DW'(rvbench_read(word_addr, NB));
      end
    end
  end
endmodule
