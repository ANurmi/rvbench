// SPDX-License-Identifier: Apache-2.0
// Minimal OBI -> AXI4 / AXI4-Lite bridge, one transaction at a time. Used by the
// cv32e40p example to exercise rvbench's AXI slaves with a real core.
// Drives single-beat AXI4 (INCR, len 0, ID = ID_VALUE); for AXI4-Lite leave the
// ID/len/size/burst/last outputs unconnected.
module obi2axi #(
  parameter int AW = 32,
  parameter int DW = 32,
  parameter int IDW = 4,
  parameter logic [IDW-1:0] ID_VALUE = '0
) (
  input  logic            clk_i,
  input  logic            rst_ni,
  // OBI slave side
  input  logic            req_i,
  output logic            gnt_o,
  input  logic [AW-1:0]   addr_i,
  input  logic            we_i,
  input  logic [DW/8-1:0] be_i,
  input  logic [DW-1:0]   wdata_i,
  output logic            rvalid_o,
  output logic [DW-1:0]   rdata_o,
  // AXI master side
  output logic            awvalid_o,
  input  logic            awready_i,
  output logic [AW-1:0]   awaddr_o,
  output logic [IDW-1:0]  awid_o,
  output logic [7:0]      awlen_o,
  output logic [2:0]      awsize_o,
  output logic [1:0]      awburst_o,
  output logic            wvalid_o,
  input  logic            wready_i,
  output logic [DW-1:0]   wdata_o,
  output logic [DW/8-1:0] wstrb_o,
  output logic            wlast_o,
  input  logic            bvalid_i,
  output logic            bready_o,
  output logic            arvalid_o,
  input  logic            arready_i,
  output logic [AW-1:0]   araddr_o,
  output logic [IDW-1:0]  arid_o,
  output logic [7:0]      arlen_o,
  output logic [2:0]      arsize_o,
  output logic [1:0]      arburst_o,
  input  logic            rvalid_i,
  output logic            rready_o,
  input  logic [DW-1:0]   rdata_i
);
  typedef enum logic [1:0] {IDLE, WRITE, READ} state_e;
  state_e state_q;
  logic   aw_pend_q, w_pend_q;

  assign gnt_o     = req_i && state_q == IDLE;
  assign awid_o    = ID_VALUE;
  assign arid_o    = ID_VALUE;
  assign awlen_o   = 8'd0;
  assign arlen_o   = 8'd0;
  assign awsize_o  = 3'($clog2(DW / 8));
  assign arsize_o  = 3'($clog2(DW / 8));
  assign awburst_o = 2'b01;
  assign arburst_o = 2'b01;
  assign wlast_o   = 1'b1;
  assign awvalid_o = state_q == WRITE && aw_pend_q;
  assign wvalid_o  = state_q == WRITE && w_pend_q;
  assign bready_o  = state_q == WRITE;
  assign rready_o  = state_q == READ;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q   <= IDLE;
      aw_pend_q <= 1'b0;
      w_pend_q  <= 1'b0;
      arvalid_o <= 1'b0;
      awaddr_o  <= '0;
      araddr_o  <= '0;
      wdata_o   <= '0;
      wstrb_o   <= '0;
      rvalid_o  <= 1'b0;
      rdata_o   <= '0;
    end else begin
      rvalid_o <= 1'b0;
      unique case (state_q)
        IDLE: if (req_i) begin
          if (we_i) begin
            state_q   <= WRITE;
            aw_pend_q <= 1'b1;
            w_pend_q  <= 1'b1;
            awaddr_o  <= addr_i;
            wdata_o   <= wdata_i;
            wstrb_o   <= be_i;
          end else begin
            state_q   <= READ;
            arvalid_o <= 1'b1;
            araddr_o  <= addr_i;
          end
        end
        WRITE: begin
          if (awvalid_o && awready_i) aw_pend_q <= 1'b0;
          if (wvalid_o && wready_i) w_pend_q <= 1'b0;
          if (bvalid_i) begin
            state_q  <= IDLE;
            rvalid_o <= 1'b1;
          end
        end
        READ: begin
          if (arvalid_o && arready_i) arvalid_o <= 1'b0;
          if (rvalid_i) begin
            state_q  <= IDLE;
            rvalid_o <= 1'b1;
            rdata_o  <= rdata_i;
          end
        end
        default: state_q <= IDLE;
      endcase
    end
  end
endmodule
