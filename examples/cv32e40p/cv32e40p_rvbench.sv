// SPDX-License-Identifier: Apache-2.0
// rvbench wrapper for the OpenHW CV32E40P (RV32IMC, no FPU, no PULP extensions).
// Port 0 = instruction OBI port, port 1 = data OBI port. See docs/dut-interface.md.
module cv32e40p_rvbench (
  input  logic             clk_i,
  input  logic             rst_ni,
  input  logic [31:0]      boot_addr_i,
  input  logic [31:0]      irq_i,

  output logic [1:0]       obi_req_o,
  input  logic [1:0]       obi_gnt_i,
  output logic [1:0][31:0] obi_addr_o,
  output logic [1:0]       obi_we_o,
  output logic [1:0][3:0]  obi_be_o,
  output logic [1:0][31:0] obi_wdata_o,
  input  logic [1:0]       obi_rvalid_i,
  input  logic [1:0][31:0] obi_rdata_i,
  input  logic [1:0]       obi_err_i
);
  assign obi_we_o[0]    = 1'b0;
  assign obi_be_o[0]    = 4'hF;
  assign obi_wdata_o[0] = '0;

  cv32e40p_top #(
    .COREV_PULP      (0),
    .COREV_CLUSTER   (0),
    .FPU             (0),
    .ZFINX           (0),
    .NUM_MHPMCOUNTERS(1)
  ) u_core (
    .clk_i,
    .rst_ni,
    .pulp_clock_en_i    (1'b1),
    .scan_cg_en_i       (1'b0),
    .boot_addr_i        (boot_addr_i),
    .mtvec_addr_i       (boot_addr_i),
    .dm_halt_addr_i     (32'h0),
    .hart_id_i          (32'h0),
    .dm_exception_addr_i(32'h0),

    .instr_req_o   (obi_req_o[0]),
    .instr_gnt_i   (obi_gnt_i[0]),
    .instr_rvalid_i(obi_rvalid_i[0]),
    .instr_addr_o  (obi_addr_o[0]),
    .instr_rdata_i (obi_rdata_i[0]),

    .data_req_o   (obi_req_o[1]),
    .data_gnt_i   (obi_gnt_i[1]),
    .data_rvalid_i(obi_rvalid_i[1]),
    .data_we_o    (obi_we_o[1]),
    .data_be_o    (obi_be_o[1]),
    .data_addr_o  (obi_addr_o[1]),
    .data_wdata_o (obi_wdata_o[1]),
    .data_rdata_i (obi_rdata_i[1]),

    .irq_i    (irq_i),
    .irq_ack_o(),
    .irq_id_o (),

    .debug_req_i      (1'b0),
    .debug_havereset_o(),
    .debug_running_o  (),
    .debug_halted_o   (),

    .fetch_enable_i(1'b1),
    .core_sleep_o  ()
  );

  logic unused;
  assign unused = ^obi_err_i;
endmodule
