// SPDX-License-Identifier: Apache-2.0
// rvbench wrapper for lowRISC Ibex (ibex_top). Port 0 = instruction, port 1 = data.
//
// Configuration through defines (set in the manifest's rtl.defines):
//   IBEX_RV32E   0/1                       RV32E base (16 registers)
//   IBEX_RV32B   ibex_pkg::rv32b_e value   bit-manipulation subset
//   IBEX_PMP     number of PMP regions (0 disables PMP)
//
// Ibex starts fetching at boot_addr + 0x80 and needs boot_addr 256-byte aligned,
// so the manifest's reset_vector is ram_base + 0x80 and boot_addr_i is reduced here.
`ifndef IBEX_RV32E
  `define IBEX_RV32E 1'b0
`endif
`ifndef IBEX_RV32B
  `define IBEX_RV32B ibex_pkg::RV32BOTEarlGrey
`endif
`ifndef IBEX_PMP
  `define IBEX_PMP 16
`endif

module ibex_rvbench (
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

  ibex_top #(
    .BaseIsa         (ibex_pkg::BaseIsaRV32I),
    .RV32E           (`IBEX_RV32E),
    .RV32M           (ibex_pkg::RV32MSingleCycle),
    .RV32B           (`IBEX_RV32B),
    .RV32ZC          (ibex_pkg::RV32ZcaZcbZcmp),
    .RegFile         (ibex_pkg::RegFileFF),
    .BranchTargetALU (1'b1),
    .WritebackStage  (1'b1),
    .PMPEnable       (`IBEX_PMP != 0),
    .PMPGranularity  (0),
    .PMPNumRegions   (`IBEX_PMP == 0 ? 4 : `IBEX_PMP),
    .MHPMCounterNum  (10),
    .MHPMCounterWidth(32),
    .DbgTriggerEn    (1'b0),
    .DmBaseAddr      (32'h1A110000),
    .DmAddrMask      (32'h00000FFF),
    .DmHaltAddr      (32'h1A110800),
    .DmExceptionAddr (32'h1A110808)
  ) u_top (
    .clk_i,
    .rst_ni,
    .test_en_i             (1'b0),
    .scan_rst_ni           (1'b1),
    .ram_cfg_icache_tag_i  ('{default: prim_ram_1p_pkg::RAM_1P_CFG_REQ_DEFAULT}),
    .ram_cfg_icache_tag_o  (),
    .ram_cfg_icache_data_i ('{default: prim_ram_1p_pkg::RAM_1P_CFG_REQ_DEFAULT}),
    .ram_cfg_icache_data_o (),
    .cheriot_enable_i      (ibex_pkg::IbexMuBiOff),
    .hart_id_i             (32'h0),
    .boot_addr_i           (boot_addr_i - 32'h80),
    .trvk_heap_base_addr_i (32'h0),

    .instr_req_o       (obi_req_o[0]),
    .instr_gnt_i       (obi_gnt_i[0]),
    .instr_rvalid_i    (obi_rvalid_i[0]),
    .instr_addr_o      (obi_addr_o[0]),
    .instr_rdata_i     (obi_rdata_i[0]),
    .instr_rdata_intg_i(7'h0),
    .instr_err_i       (obi_err_i[0]),

    .data_req_o       (obi_req_o[1]),
    .data_gnt_i       (obi_gnt_i[1]),
    .data_rvalid_i    (obi_rvalid_i[1]),
    .data_we_o        (obi_we_o[1]),
    .data_be_o        (obi_be_o[1]),
    .data_addr_o      (obi_addr_o[1]),
    .data_wdata_o     (obi_wdata_o[1]),
    .data_wdata_intg_o(),
    .data_tag_o       (),
    .data_rdata_i     (obi_rdata_i[1]),
    .data_rdata_intg_i(7'h0),
    .data_tag_i       (1'b0),
    .data_err_i       (obi_err_i[1]),

    .trvk_revbm_req_o       (),
    .trvk_revbm_gnt_i       (1'b0),
    .trvk_revbm_rvalid_i    (1'b0),
    .trvk_revbm_addr_o      (),
    .trvk_revbm_rdata_i     ('0),
    .trvk_revbm_rdata_intg_i('0),
    .trvk_revbm_err_i       (1'b0),

    .irq_software_i(irq_i[3]),
    .irq_timer_i   (irq_i[7]),
    .irq_external_i(irq_i[11]),
    .irq_fast_i    (15'b0),
    .irq_nm_i      (1'b0),

    .scramble_key_valid_i('0),
    .scramble_key_i      ('0),
    .scramble_nonce_i    ('0),
    .scramble_req_o      (),

    .debug_req_i        (1'b0),
    .crash_dump_o       (),
    .double_fault_seen_o(),

    .fetch_enable_i        (ibex_pkg::IbexMuBiOn),
    .mcounteren_writable_i (ibex_pkg::IbexMuBiOn),
    .alert_minor_o         (),
    .alert_major_internal_o(),
    .alert_major_bus_o     (),
    .core_sleep_o          (),
    .lockstep_cmp_en_o     (),

    .data_req_shadow_o       (),
    .data_we_shadow_o        (),
    .data_be_shadow_o        (),
    .data_addr_shadow_o      (),
    .data_wdata_shadow_o     (),
    .data_wdata_intg_shadow_o(),
    .instr_req_shadow_o      (),
    .instr_addr_shadow_o     ()
  );
endmodule
