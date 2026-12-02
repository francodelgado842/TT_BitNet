## How it works

BitNet is a ternary neural-network accelerator for handwritten digits. The 64 input activations are sent by a host, in row-major order for an 8 × 8 image. The accelerator processes 32 hidden activations and returns 10 signed scores. The host sends weights as groups of five trits packed into one byte. A shared adder/subtractor updates the layer accumulators according to weights of −1, 0 or +1. Between layers, a ReLU and a common right shift reduce each hidden activation to seven bits. The highest score determines the class, with ties resolved in favor of the lowest index.

The design targets a 25 MHz clock and uses a 2 × 2 Tiny Tapeout SKY130A macro. Reset is synchronous and active low.

## How to test

Set `ena=1` and clock the design at 25 MHz. Hold `rst_n` low for several rising edges, then release it. Send each command with the data byte on `ui_in`, the four-bit command on `uio_in[3:0]` and `STB=uio_in[4]` high. Hold command and data until `BUSY=uio_out[7]` goes high, lower STB, then wait for BUSY to go low before sending the next command.

| CMD | Function | Data |
| --- | --- | --- |
| 0 | NOP | Ignored |
| 1 | START | Clears inference state |
| 2 | CFG | D[1] enables seven-segment mode |
| 3 | X | D[6:0] is the next pixel. A zero pixel needs zero weight bytes. |
| 4 | W | Packed ternary weights |
| 5 | RD | D[1:0] selects class (0), shift (1), next score byte (2) or ID 0xB1 (3) |

Send START, then the 64 pixels with seven W bytes after each nonzero pixel. Follow with two W bytes per hidden activation, for 64 bytes in layer 2. When VALID is high and ERR is low, read the class, the shift, or the scores in low-byte/high-byte order. Each score is sign-extended to 16 bits. The test data and pin-level cocotb drivers are in `test/`.

## External hardware

A host such as the Tiny Tapeout demo board can drive the command/data bus and handle BUSY. Seven-segment mode optionally drives segments A–G (active high) on `uo_out[6:0]`, with ERR on `uo_out[7]`.
