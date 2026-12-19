// SPDX-License-Identifier: Apache-2.0
// AXI4 slave with FIXED/INCR/WRAP bursts and narrow transfers. One read burst and
// one write burst in flight; IDs are echoed. WREADY waits for the AW handshake,
// which AXI permits. Addresses outside RAM and IO answer with SLVERR.
//
// Optional AXI5 atomics (tie the inputs to 0 when unused):
//   awatop_i  AtomicStore / AtomicLoad / AtomicSwap, single beat. AtomicLoad and
//             AtomicSwap return the old value as one R beat with the AW ID.
//   arlock_i  exclusive read: sets the reservation, answers EXOKAY.
//   awlock_i  exclusive write: written and answered EXOKAY only if the reservation
//             matches; otherwise not written, answered OKAY.
module rvbench_axi4_slave import rvbench_dpi_pkg::*; #(
  parameter int AW  = 32,
  parameter int DW  = 32,
  parameter int IDW = 4
) (
  input  logic            clk_i,
  input  logic            rst_ni,
  input  logic            awvalid_i,
  output logic            awready_o,
  input  logic [IDW-1:0]  awid_i,
  input  logic [AW-1:0]   awaddr_i,
  input  logic [7:0]      awlen_i,
  input  logic [2:0]      awsize_i,
  input  logic [1:0]      awburst_i,
  input  logic            awlock_i,
  input  logic [5:0]      awatop_i,
  input  logic            wvalid_i,
  output logic            wready_o,
  input  logic [DW-1:0]   wdata_i,
  input  logic [DW/8-1:0] wstrb_i,
  input  logic            wlast_i,
  output logic            bvalid_o,
  input  logic            bready_i,
  output logic [IDW-1:0]  bid_o,
  output logic [1:0]      bresp_o,
  input  logic            arvalid_i,
  output logic            arready_o,
  input  logic [IDW-1:0]  arid_i,
  input  logic [AW-1:0]   araddr_i,
  input  logic [7:0]      arlen_i,
  input  logic [2:0]      arsize_i,
  input  logic [1:0]      arburst_i,
  input  logic            arlock_i,
  output logic            rvalid_o,
  input  logic            rready_i,
  output logic [IDW-1:0]  rid_o,
  output logic [DW-1:0]   rdata_o,
  output logic [1:0]      rresp_o,
  output logic            rlast_o
);
  localparam int NB = DW / 8;
  localparam logic [1:0] OKAY = 2'b00, EXOKAY = 2'b01, SLVERR = 2'b10;

  function automatic logic [AW-1:0] next_addr(logic [AW-1:0] a, logic [2:0] size, logic [1:0] burst,
                                              logic [7:0] len);
    logic [AW-1:0] step, wrap;
    step = AW'(1) << size;
    wrap = step * (AW'(len) + 1);
    unique case (burst)
      2'b00:   return a;                                              // FIXED
      2'b10:   return (a & ~(wrap - 1)) | ((a + step) & (wrap - 1));  // WRAP
      default: return (a & ~(step - 1)) + step;                       // INCR (aligns unaligned starts)
    endcase
  endfunction

  function automatic logic [63:0] lane(logic [AW-1:0] a);
    return 64'(a) & ~64'(NB - 1);
  endfunction

  logic stall_q;

  // Old value of an AtomicLoad/AtomicSwap, waiting for the R channel.
  logic            atop_r_pending_q;
  logic [DW-1:0]   atop_rdata_q;
  logic [IDW-1:0]  atop_rid_q;
  logic [1:0]      atop_rresp_q;

  // ---------------- read channel
  logic            r_active_q;
  logic [AW-1:0]   r_addr_q;
  logic [7:0]      r_len_q, r_cnt_q;
  logic [2:0]      r_size_q;
  logic [1:0]      r_burst_q;

  assign arready_o = !r_active_q && !atop_r_pending_q && !stall_q;
  assign rlast_o   = r_cnt_q == r_len_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      stall_q    <= 1'b0;
      r_active_q <= 1'b0;
      rvalid_o   <= 1'b0;
      rdata_o    <= '0;
      rresp_o    <= OKAY;
      rid_o      <= '0;
      r_addr_q   <= '0;
      r_len_q    <= '0;
      r_cnt_q    <= '0;
      r_size_q   <= '0;
      r_burst_q  <= '0;
    end else begin
      stall_q <= ($urandom_range(99) < rvbench_stall());
      if (!r_active_q && atop_r_pending_q) begin
        r_active_q <= 1'b1;
        r_len_q    <= '0;
        r_cnt_q    <= '0;
        rid_o      <= atop_rid_q;
        rdata_o    <= atop_rdata_q;
        rresp_o    <= atop_rresp_q;
        rvalid_o   <= 1'b1;
      end else if (arvalid_i && arready_o) begin
        r_active_q <= 1'b1;
        r_addr_q   <= araddr_i;
        r_len_q    <= arlen_i;
        r_cnt_q    <= '0;
        r_size_q   <= arsize_i;
        r_burst_q  <= arburst_i;
        rid_o      <= arid_i;
        rdata_o    <= DW'(rvbench_read(lane(araddr_i), NB));
        if (rvbench_error(lane(araddr_i))) begin
          rresp_o <= SLVERR;
        end else if (arlock_i) begin
          rvbench_reserve(64'(araddr_i));
          rresp_o <= EXOKAY;
        end else begin
          rresp_o <= OKAY;
        end
        rvalid_o   <= 1'b1;
      end else if (rvalid_o && rready_i) begin
        if (rlast_o) begin
          rvalid_o   <= 1'b0;
          r_active_q <= 1'b0;
        end else begin
          logic [AW-1:0] na;
          na = next_addr(r_addr_q, r_size_q, r_burst_q, r_len_q);
          r_addr_q <= na;
          r_cnt_q  <= r_cnt_q + 1;
          rdata_o  <= DW'(rvbench_read(lane(na), NB));
          rresp_o  <= rvbench_error(lane(na)) ? SLVERR : (rresp_o == EXOKAY ? EXOKAY : OKAY);
        end
      end
    end
  end

  // ---------------- write channel
  logic            w_active_q;
  logic [AW-1:0]   w_addr_q;
  logic [7:0]      w_len_q;
  logic [2:0]      w_size_q;
  logic [1:0]      w_burst_q;
  logic            w_lock_q;
  logic [5:0]      w_atop_q;
  logic [IDW-1:0]  w_id_q;

  // A new write waits until the R channel has taken the previous atomic's old value.
  assign awready_o = !w_active_q && !bvalid_o && !atop_r_pending_q && !stall_q;
  assign wready_o  = w_active_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      w_active_q       <= 1'b0;
      bvalid_o         <= 1'b0;
      bresp_o          <= OKAY;
      bid_o            <= '0;
      w_addr_q         <= '0;
      w_len_q          <= '0;
      w_size_q         <= '0;
      w_burst_q        <= '0;
      w_lock_q         <= 1'b0;
      w_atop_q         <= '0;
      w_id_q           <= '0;
      atop_r_pending_q <= 1'b0;
      atop_rdata_q     <= '0;
      atop_rid_q       <= '0;
      atop_rresp_q     <= OKAY;
    end else begin
      if (bvalid_o && bready_i) bvalid_o <= 1'b0;
      if (!r_active_q && atop_r_pending_q) atop_r_pending_q <= 1'b0;  // taken by the read channel
      if (awvalid_i && awready_o) begin
        w_active_q <= 1'b1;
        w_addr_q   <= awaddr_i;
        w_len_q    <= awlen_i;
        w_size_q   <= awsize_i;
        w_burst_q  <= awburst_i;
        w_lock_q   <= awlock_i;
        w_atop_q   <= awatop_i;
        w_id_q     <= awid_i;
        bid_o      <= awid_i;
        bresp_o    <= OKAY;
        if (awatop_i != 6'b0 && awlen_i != 8'd0)
          $error("rvbench_axi4_slave: multi-beat AXI atomics are not supported");
      end else if (wvalid_i && wready_o) begin
        logic [63:0] a;
        a = lane(w_addr_q);
        if (rvbench_error(a)) begin
          bresp_o <= SLVERR;  // any failing beat fails the burst
        end else if (w_atop_q != 6'b0) begin
          logic [63:0] old;
          old = rvbench_atomic(a, 64'(wdata_i), 32'(wstrb_i), NB, 32'(w_atop_q));
          if (w_atop_q[5]) begin  // AtomicLoad (10xxxx) or AtomicSwap/Compare (11xxxx) return data
            atop_r_pending_q <= 1'b1;
            atop_rdata_q     <= DW'(old);
            atop_rid_q       <= w_id_q;
            atop_rresp_q     <= OKAY;
          end
        end else if (w_lock_q) begin
          if (rvbench_check_reservation(64'(w_addr_q))) begin
            rvbench_write(a, 64'(wdata_i), 32'(wstrb_i), NB);
            bresp_o <= EXOKAY;
          end else begin
            bresp_o <= OKAY;  // exclusive store failed: nothing written
          end
        end else begin
          rvbench_write(a, 64'(wdata_i), 32'(wstrb_i), NB);
        end
        w_addr_q <= next_addr(w_addr_q, w_size_q, w_burst_q, w_len_q);
        if (wlast_i) begin
          w_active_q <= 1'b0;
          bvalid_o   <= 1'b1;
        end
      end
    end
  end
endmodule
