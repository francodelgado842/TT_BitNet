# SPDX-License-Identifier: Apache-2.0
"""Host de caja negra para los tests cocotb del proyecto (VLSI 2026-2).

Maneja y lee SOLO los pines del top, como el microcontrolador del demo board:
  ui_in = D, uio_in[3:0] = CMD, uio_in[4] = STB,
  uio_out[7] = BUSY, uio_out[6] = VALID, uio_out[5] = ERR/OVERFLOW, uo_out.

Uso en test.py:

    host = Host(dut)
    await host.start()                  # reloj de 25 MHz + reset
    await host.send(cmd, d)             # un comando, handshake de 4 fases
    byte = host.uo                      # uo_out después del comando

El handshake es el Algoritmo 1 del enunciado. Las entradas cambian en el canto
de bajada de clk, lejos del canto de subida: así la simulación con SDF (timing
checks activados) no ve violaciones de setup/hold que en el chip resolvería el
sincronizador. Pueden agregar funciones aquí (lecturas de varios bytes, etc.),
pero no lean ni fuercen señales internas (dut.user_project.<algo>).
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge

CLK_NS = 40           # 25 MHz (info.yaml: clock_hz)
STB = 1 << 4
BUSY = 1 << 7
VALID = 1 << 6
FLAG = 1 << 5


class Host:
    def __init__(self, dut, timeout_cycles=5000):
        self.dut = dut
        self.timeout = timeout_cycles
        self.commands = 0

    async def start(self, reset_cycles=10):
        d = self.dut
        cocotb.start_soon(Clock(d.clk, CLK_NS, unit="ns").start())
        d.ena.value = 1
        d.ui_in.value = 0
        d.uio_in.value = 0
        d.rst_n.value = 0
        await ClockCycles(d.clk, reset_cycles)
        await FallingEdge(d.clk)
        d.rst_n.value = 1
        await ClockCycles(d.clk, 2)
        await FallingEdge(d.clk)

    async def reset(self, cycles=10):
        """Reset sincrónico (rst_n = 0) sin reiniciar el reloj."""
        d = self.dut
        await FallingEdge(d.clk)
        d.rst_n.value = 0
        await ClockCycles(d.clk, cycles)
        await FallingEdge(d.clk)
        d.rst_n.value = 1
        await ClockCycles(d.clk, 2)
        await FallingEdge(d.clk)

    # ---- pines
    def _uio(self):
        v = self.dut.uio_out.value
        if not v.is_resolvable:
            raise AssertionError(f"uio_out tiene X/Z: {v}")
        return int(v)

    @property
    def busy(self):
        return (self._uio() >> 7) & 1

    @property
    def valid(self):
        return (self._uio() >> 6) & 1

    @property
    def flag(self):
        """uio[5]: ERR (Proyecto A) u OVERFLOW (B, C)."""
        return (self._uio() >> 5) & 1

    @property
    def uo(self):
        v = self.dut.uo_out.value
        if not v.is_resolvable:
            raise AssertionError(f"uo_out tiene X/Z: {v}")
        return int(v)

    @property
    def oe(self):
        return int(self.dut.uio_oe.value)

    async def _wait_busy(self, level, what):
        for _ in range(self.timeout):
            await FallingEdge(self.dut.clk)
            if self.busy == level:
                return
        raise AssertionError(f"{what}: BUSY no llegó a {level} en {self.timeout} ciclos")

    # ---- un comando (Algoritmo 1)
    async def send(self, cmd, d=0):
        assert 0 <= cmd <= 15 and 0 <= d <= 255
        dut = self.dut
        await FallingEdge(dut.clk)
        dut.ui_in.value = d
        dut.uio_in.value = STB | cmd                          # fase 1
        await self._wait_busy(1, f"CMD {cmd} D {d:#04x}")     # fase 2
        dut.uio_in.value = cmd                                # fase 3: STB = 0
        await self._wait_busy(0, f"CMD {cmd} D {d:#04x}")     # fase 4
        self.commands += 1
