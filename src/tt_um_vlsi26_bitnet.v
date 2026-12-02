/*
 * tt_um_vlsi26_bitnet -- BitNet ternary inference engine, network 64-32-10
 * (course project A, reference implementation). Tiny Tapeout, tile 2x2.
 * Copyright (c) 2026 VLSI-HV
 * SPDX-License-Identifier: Apache-2.0
 *
 * Network (fixed): x_i in [0,127], W1 in {-1,0,1}^(32x64), W2 in {-1,0,1}^(10x32)
 *   a_j   = sum_i W1[j][i] x_i
 *   s     = max(0, bitlen(OR_j max(a_j,0)) - 7),  h_j = max(a_j,0) >> s
 *   y_k   = sum_j W2[k][j] h_j,  CLASS = lowest k with y_k = max y
 *
 * Pins
 *   ui_in[7:0]    D (data byte)
 *   uio_in[3:0]   CMD, uio_in[4] STB                      (inputs)
 *   uio_out[7:5]  {BUSY, VALID, ERR}, uio_oe = 8'hE0      (outputs)
 *   uo_out[7:0]   SEG = 0: byte of the last RD (0 after reset)
 *                 SEG = 1: {ERR, 7-seg code of CLASS (VALID) or dash 0x40}
 *
 * Front end (common to the course projects): 2-FF synchronizer s1, s2 and
 * edge detector s3; ev = s2 & ~s3 (one event per rising edge of STB).
 * On ev (if no command is pending, or the pending one executes in
 * this cycle) CMD/D are captured into cmd_q/dat_q and pend is set; the
 * command executes at the edge after a cycle with exec = pend & ~core_busy.
 * BUSY is a flop: BUSY+ = s2 | s3 | pend | core_busy, so it rises at the
 * capture edge (STB rises between edges 0 and 1: capture and BUSY at edge 3,
 * execution at 4): a host may change CMD/D as soon as it sees BUSY = 1.
 *
 *   CMD  name   D            action                                      core_busy
 *   0,6+ NOP    -            -                                           0
 *   1    START  -            A, B, s, CLASS, VALID, ERR, rptr, col <- 0;  0
 *                            phase <- L1_X
 *   2    CFG    {-,SEG,-}    SEG <- D[1]; the other bits are ignored      0
 *   3    X      {-,x[6:0]}   L1_X: x <- D[6:0]; x != 0: phase L1_W;       0 (64 if x = 0
 *                            x = 0: close the column. Else ERR <- 1.        in column 63)
 *   4    W      5 trits      L1_W / L2: one trit per cycle (base 3, trit  5 (+64 / +10)
 *                            0 least significant, w = digit - 1); closes
 *                            the column after its last byte. Else ERR <- 1
 *                            (ignored, core_busy 0).
 *   5    RD     sel = D[1:0] uo <- 0 {0000,CLASS}, 1 {00000,s},          0
 *                            2 next score byte (y0 lo, y0 hi sign-extended,
 *                            ..., y9 hi; a high byte rotates B), 3 0xB1.
 *                            RD 2 only in DONE; elsewhere it does nothing
 *                            (no rotation, rptr and uo unchanged), ERR <- 1.
 *
 * Datapath: ring A (32 x 14 b, a_j then h_j) and ring B (10 x 14 b, y_k);
 * the head (A0 or B0) goes through the single 14-bit adder/subtractor and
 * re-enters at the tail. Layer 1: trit t of byte wb is row 5 wb + t
 * (rows 32..34 are padding: no add, no rotation). Requant (64 cycles after
 * column 63): 32 rotations OR-ing max(A0,0), s, 32 rotations with
 * A0 <- max(A0,0) >> s. Layer 2: each trit B0 <- B0 + w A0 and rotates B;
 * A rotates once after the 2 bytes of a column. Argmax (10 cycles after
 * column 31): rotates B from y0, keeps the strict maximum and its index.
 *
 * RING_RST = 1 (default, spec decision): rst_n also clears the rings.
 * RING_RST = 0: the rings hold their value through reset and only START
 * clears them (RD 2 cannot see them before that: it is valid only in DONE).
 * All other registers have a synchronous active-low reset. ena is ignored.
 */

`default_nettype none

module tt_um_vlsi26_bitnet #(
    parameter RING_RST = 1          // 1: rst_n clears the rings too; 0: only START does
) (
    input  wire [7:0] ui_in,    // Dedicated inputs: D
    output wire [7:0] uo_out,   // Dedicated outputs: RD byte or 7-segment display
    input  wire [7:0] uio_in,   // IOs: input path, [3:0] CMD, [4] STB
    output wire [7:0] uio_out,  // IOs: output path, [7:5] {BUSY, VALID, ERR}
    output wire [7:0] uio_oe,   // IOs: enable path (1 = output)
    input  wire       ena,      // ignored
    input  wire       clk,      // clock, 25 MHz
    input  wire       rst_n     // synchronous reset, active low
);

  localparam [3:0] C_START = 4'd1;
  localparam [3:0] C_CFG   = 4'd2;
  localparam [3:0] C_X     = 4'd3;
  localparam [3:0] C_W     = 4'd4;
  localparam [3:0] C_RD    = 4'd5;

  localparam [2:0] P_IDLE = 3'd0;
  localparam [2:0] P_L1X  = 3'd1;
  localparam [2:0] P_L1W  = 3'd2;
  localparam [2:0] P_REQ  = 3'd3;
  localparam [2:0] P_L2   = 3'd4;
  localparam [2:0] P_ARG  = 3'd5;
  localparam [2:0] P_DONE = 3'd6;

  localparam integer AW = 32 * 14;   // ring A bits
  localparam integer BW = 10 * 14;   // ring B bits

  // ------------------------------------------------------------------
  // Front end: synchronizer, edge detector, command register, BUSY
  // ------------------------------------------------------------------
  reg        s1, s2, s3;
  reg        seg;
  reg  [3:0] cmd_q;
  reg  [7:0] dat_q;
  reg        pend;
  reg        busy_q;
  wire       core_busy;
  wire       ev   = s2 & ~s3;              // one event per rising edge of STB
  // NOTE (2026-11-27): an earlier version had a burst mode, CFG.BURST = D[0]:
  // every STB edge (rise and fall) was an event, so a PIO host could send one
  // byte per edge without reading BUSY (>= 6 cycles between edges). The spec
  // only defines SEG = D[1] and says the other CFG bits are ignored, so it was
  // removed. The removed code was:
  //   reg  burst;                                  // reset: burst <= 1'b0;
  //   wire ev = burst ? (s2 ^ s3) : (s2 & ~s3);
  //   if (do_cfg) begin burst <= dat_q[0]; seg <= dat_q[1]; end
  wire       exec = pend & ~core_busy;

  always @(posedge clk) begin
    if (!rst_n) begin
      s1    <= 1'b0;
      s2    <= 1'b0;
      s3    <= 1'b0;
      cmd_q <= 4'd0;
      dat_q <= 8'd0;
      pend  <= 1'b0;
      busy_q <= 1'b0;
    end else begin
      s1 <= uio_in[4];
      s2 <= s1;
      s3 <= s2;
      if (ev && (!pend || exec)) begin
        cmd_q <= uio_in[3:0];
        dat_q <= ui_in;
        pend  <= 1'b1;
      end else if (exec) begin
        pend  <= 1'b0;
      end
      busy_q <= s2 | s3 | pend | core_busy;    // rises with the capture
    end
  end

  wire do_start = exec && (cmd_q == C_START);
  wire do_cfg   = exec && (cmd_q == C_CFG);
  wire do_x     = exec && (cmd_q == C_X);
  wire do_w     = exec && (cmd_q == C_W);
  wire do_rd    = exec && (cmd_q == C_RD);

  // ------------------------------------------------------------------
  // Control and datapath registers
  // ------------------------------------------------------------------
  reg  [2:0]  phase;
  reg  [5:0]  cnt;      // trit 0..4, requant 0..63, argmax 0..9
  reg         wrun;     // trits of a W byte in progress
  reg  [7:0]  r;        // base-3 remainder of the current W byte
  reg  [6:0]  x;        // layer-1 activation of the current column
  reg  [5:0]  col;      // layer-1 column i (0..63) / layer-2 column j (0..31)
  reg  [2:0]  wb;       // W byte within the column
  reg  [2:0]  s;        // requant shift
  reg  [5:0]  orb;      // OR of max(A0,0)[12:7] during requant
  reg  [13:0] mx;       // argmax: running maximum
  reg  [3:0]  cls;      // CLASS (running index during argmax)
  reg         valid, err;
  reg         rptr;     // score readout: 0 = next byte is low, 1 = high
  reg  [7:0]  uo_q;

  reg  [AW-1:0] ra;     // ring A, ra[13:0] = head A0
  reg  [BW-1:0] rb;     // ring B, rb[13:0] = head B0

  wire in_l1w = (phase == P_L1W);
  wire in_l2  = (phase == P_L2);
  wire in_req = (phase == P_REQ);
  wire in_arg = (phase == P_ARG);
  wire in_done = (phase == P_DONE);
  assign core_busy = wrun | in_req | in_arg;

  wire [13:0] a0 = ra[13:0];
  wire [13:0] b0 = rb[13:0];

  // Serial base-3 decoder: r = 3 q + d (restoring division by 3, MSB first)
  function [9:0] div3;          // {q[7:0], d[1:0]}
    input [7:0] v;
    integer k;
    reg [1:0] rem;
    reg [2:0] t;
    reg [7:0] q;
    begin
      rem = 2'd0;
      q   = 8'd0;
      for (k = 7; k >= 0; k = k - 1) begin
        t = {rem, v[k]};
        if (t >= 3'd3) begin
          q[k] = 1'b1;
          rem  = t[1:0] - 2'd3;   // t - 3 fits in 2 bits (t = 3..5)
        end else begin
          q[k] = 1'b0;
          rem  = t[1:0];
        end
      end
      div3 = {q, rem};
    end
  endfunction

  wire [9:0] dq    = div3(r);
  wire [7:0] r_nxt = dq[9:2];
  wire       w_neg = (dq[1:0] == 2'd0);        // digit 0 -> w = -1
  wire       w_nz  = (dq[1:0] != 2'd1);        // digit 1 -> w =  0
  wire       last_trit = (cnt[2:0] == 3'd4);
  wire       pad   = (wb == 3'd6) && (cnt[2:0] >= 3'd2);   // rows 32..34

  // The adder/subtractor: head (A0 in layer 1, B0 in layer 2) +- operand
  // (x in layer 1, h_j = A0 in layer 2), or the head unchanged when w = 0.
  wire [13:0] head  = in_l2 ? b0 : a0;
  wire [6:0]  opnd  = in_l2 ? a0[6:0] : x;
  wire [13:0] a_eff = w_nz ? {7'd0, opnd} : 14'd0;
  wire [13:0] sum   = head + (a_eff ^ {14{w_neg}}) + {13'd0, w_neg};

  // Requant: relu, OR of bits 12..7, s = position of the highest set bit, shift
  wire [12:0] relu  = a0[13] ? 13'd0 : a0[12:0];
  wire [5:0]  orn   = ((cnt == 6'd0) ? 6'd0 : orb) | relu[12:7];
  wire [2:0]  s_new = orn[5] ? 3'd6 : orn[4] ? 3'd5 : orn[3] ? 3'd4 :
                      orn[2] ? 3'd3 : orn[1] ? 3'd2 : orn[0] ? 3'd1 : 3'd0;
  wire [12:0] shr   = relu >> s;
  wire [13:0] rq    = {7'd0, shr[6:0]};
  wire        _unused_shr = &{shr[12:7], 1'b0};   // shr < 128 by construction of s

  // Score readout byte (head of B)
  wire [7:0] b0_byte = rptr ? {b0[13], b0[13], b0[13:8]} : b0[7:0];
  wire [1:0] sel     = dat_q[1:0];
  wire       rd_sc   = do_rd && (sel == 2'd2) && in_done;    // RD 2: DONE only
  wire       rd_hi   = rd_sc && rptr;

  // ------------------------------------------------------------------
  // Rings
  // ------------------------------------------------------------------
  wire a_add   = wrun & in_l1w & ~pad;                       // A0 <- A0 + w x
  wire a_plain = (in_req & ~cnt[5]) | (wrun & in_l2 & last_trit & (wb == 3'd1));
  wire a_rq    = in_req & cnt[5];                            // A0 <- max(A0,0) >> s
  wire a_en    = a_add | a_plain | a_rq;
  wire [13:0] a_tail = a_rq ? rq : (a_add ? sum : a0);

  wire b_add   = wrun & in_l2;                               // B0 <- B0 + w h
  wire b_en    = b_add | in_arg | rd_hi;
  wire [13:0] b_tail = b_add ? sum : b0;

  // rst_n gates the enables so that with RING_RST = 0 the rings simply hold
  // through a reset (no stray rotation from the state before the reset).
  always @(posedge clk) begin
    if ((RING_RST != 0) && !rst_n)
      ra <= {AW{1'b0}};
    else if (rst_n && do_start)
      ra <= {AW{1'b0}};
    else if (rst_n && a_en)
      ra <= {a_tail, ra[AW-1:14]};
  end

  always @(posedge clk) begin
    if ((RING_RST != 0) && !rst_n)
      rb <= {BW{1'b0}};
    else if (rst_n && do_start)
      rb <= {BW{1'b0}};
    else if (rst_n && b_en)
      rb <= {b_tail, rb[BW-1:14]};
  end

  // ------------------------------------------------------------------
  // Control
  // ------------------------------------------------------------------
  always @(posedge clk) begin
    if (!rst_n) begin
      phase <= P_IDLE;
      cnt   <= 6'd0;
      wrun  <= 1'b0;
      r     <= 8'd0;
      x     <= 7'd0;
      col   <= 6'd0;
      wb    <= 3'd0;
      s     <= 3'd0;
      orb   <= 6'd0;
      mx    <= 14'd0;
      cls   <= 4'd0;
      valid <= 1'b0;
      err   <= 1'b0;
      rptr  <= 1'b0;
      uo_q  <= 8'd0;
      seg   <= 1'b0;
    end else if (exec) begin
      if (do_start) begin
        s     <= 3'd0;
        cls   <= 4'd0;
        valid <= 1'b0;
        err   <= 1'b0;
        rptr  <= 1'b0;
        col   <= 6'd0;
        phase <= P_L1X;
      end
      if (do_cfg) begin
        // D[0] and D[7:2] are ignored (D[0] was BURST)
        seg   <= dat_q[1];
      end
      if (do_x) begin
        if (phase == P_L1X) begin
          x <= dat_q[6:0];
          if (dat_q[6:0] != 7'd0) begin
            wb    <= 3'd0;
            phase <= P_L1W;
          end else if (col == 6'd63) begin
            cnt   <= 6'd0;
            phase <= P_REQ;
          end else begin
            col <= col + 6'd1;
          end
        end else begin
          err <= 1'b1;
        end
      end
      if (do_w) begin
        if (in_l1w || in_l2) begin
          wrun <= 1'b1;
          cnt  <= 6'd0;
          r    <= dat_q;
        end else begin
          err <= 1'b1;
        end
      end
      if (do_rd) begin
        case (sel)
          2'd0:    uo_q <= {4'd0, cls};
          2'd1:    uo_q <= {5'd0, s};
          2'd2:    if (in_done) uo_q <= b0_byte;
          default: uo_q <= 8'hB1;
        endcase
        if (sel == 2'd2) begin
          if (in_done) rptr <= ~rptr;
          else         err  <= 1'b1;             // RD 2 outside DONE: ignored
        end
      end
    end else if (wrun) begin
      r   <= r_nxt;
      cnt <= cnt + 6'd1;
      if (last_trit) begin
        wrun <= 1'b0;
        cnt  <= 6'd0;
        if (in_l1w) begin
          if (wb == 3'd6) begin
            col   <= col + 6'd1;
            phase <= (col == 6'd63) ? P_REQ : P_L1X;
          end else begin
            wb <= wb + 3'd1;
          end
        end else begin
          if (wb == 3'd1) begin
            wb  <= 3'd0;
            col <= col + 6'd1;
            if (col == 6'd31) phase <= P_ARG;
          end else begin
            wb <= 3'd1;
          end
        end
      end
    end else if (in_req) begin
      if (!cnt[5]) orb <= orn;
      if (cnt == 6'd31) s <= s_new;
      if (cnt == 6'd63) begin
        cnt   <= 6'd0;
        col   <= 6'd0;
        wb    <= 3'd0;
        phase <= P_L2;
      end else begin
        cnt <= cnt + 6'd1;
      end
    end else if (in_arg) begin
      if ((cnt == 6'd0) || ($signed(b0) > $signed(mx))) begin
        mx  <= b0;
        cls <= cnt[3:0];
      end
      if (cnt == 6'd9) begin
        cnt   <= 6'd0;
        valid <= 1'b1;
        rptr  <= 1'b0;
        phase <= P_DONE;
      end else begin
        cnt <= cnt + 6'd1;
      end
    end
  end

  // ------------------------------------------------------------------
  // Outputs (flops, or logic that only reads flops)
  // ------------------------------------------------------------------
  reg [6:0] seg7;
  always @(*) begin
    case (cls)
      4'd0:    seg7 = 7'h3F;
      4'd1:    seg7 = 7'h06;
      4'd2:    seg7 = 7'h5B;
      4'd3:    seg7 = 7'h4F;
      4'd4:    seg7 = 7'h66;
      4'd5:    seg7 = 7'h6D;
      4'd6:    seg7 = 7'h7D;
      4'd7:    seg7 = 7'h07;
      4'd8:    seg7 = 7'h7F;
      4'd9:    seg7 = 7'h6F;
      default: seg7 = 7'h40;
    endcase
  end

  assign uo_out  = seg ? {err, (valid ? seg7 : 7'h40)} : uo_q;
  assign uio_out = {busy_q, valid, err, 5'b00000};
  assign uio_oe  = 8'hE0;

  // Unused inputs
  wire _unused = &{ena, uio_in[7:5], 1'b0};

endmodule
