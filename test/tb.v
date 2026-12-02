`default_nettype none
`timescale 1ns / 1ps

/* Envoltorio del testbench cocotb (formato de Tiny Tapeout): instancia el top
   y expone los pines del tile como reg/wire. No lo modifiquen: los tests
   (test.py) manejan y leen sólo estos pines.
   - RTL:              proyecto sim
   - gate-level:       proyecto gl            (define GL_TEST: puertos VPWR/VGND)
   - gate-level + SDF: proyecto signoff / proyecto gl --sdf ss|ff
*/
module tb ();

`ifdef DUMP_WAVES
  initial begin
`ifdef WAVES_VCD
    $dumpfile("tb.vcd");   // VCS: VCD (gtkwave o Verdi)
`else
    $dumpfile("tb.fst");   // Icarus: FST (gtkwave)
`endif
    $dumpvars(0, tb);
    #1;
  end
`endif

  reg clk;
  reg rst_n;
  reg ena;
  reg [7:0] ui_in;
  reg [7:0] uio_in;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;
`ifdef GL_TEST
  wire VPWR = 1'b1;
  wire VGND = 1'b0;
`endif

  tt_um_vlsi26_bitnet user_project (
`ifdef GL_TEST
      .VPWR(VPWR),
      .VGND(VGND),
`endif
      .ui_in  (ui_in),
      .uo_out (uo_out),
      .uio_in (uio_in),
      .uio_out(uio_out),
      .uio_oe (uio_oe),
      .ena    (ena),
      .clk    (clk),
      .rst_n  (rst_n)
  );

endmodule
