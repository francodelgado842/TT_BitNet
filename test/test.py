# SPDX-License-Identifier: Apache-2.0
"""Pruebas de caja negra para RTL y netlist SKY130."""

import csv
import os
from pathlib import Path

import cocotb
from cocotb.triggers import ClockCycles, FallingEdge

from host import Host, STB


@cocotb.test()
async def test_reset(dut):
    """Después del reset: BUSY = 0, uio_oe = 0xE0 y salidas sin X."""
    host = Host(dut)
    await host.start()
    assert host.oe == 0xE0, f"uio_oe = {host.oe:#04x}, se espera 0xE0"
    assert host.busy == 0, "BUSY = 1 después del reset"
    _ = host.uo            # falla si uo_out tiene X
    assert host._uio() & 0x1F == 0, "uio_out[4:0] debe ser 0"


@cocotb.test()
async def test_nop_handshake(dut):
    """Un NOP (CMD 0) completa el handshake; un STB sostenido no repite el comando."""
    host = Host(dut)
    await host.start()
    await host.send(0, 0)
    assert host.busy == 0

    # STB = 1 sostenido: BUSY sube y se queda en 1 hasta que STB vuelve a 0
    # ("vale 1 hasta que el comando terminó y STB volvió a 0").
    await FallingEdge(dut.clk)
    dut.uio_in.value = STB | 0
    await host._wait_busy(1, "STB sostenido")
    for n in range(200):
        await FallingEdge(dut.clk)
        assert host.busy == 1, f"BUSY bajó con STB = 1 sostenido (ciclo {n})"
    dut.uio_in.value = 0
    await host._wait_busy(0, "STB sostenido")
    await ClockCycles(dut.clk, 20)
    assert host.busy == 0, "BUSY volvió a subir sin un nuevo STB"


@cocotb.test()
async def test_inference(dut):
    """Compara clase, shift y diez scores con los vectores del curso."""
    host = Host(dut)
    await host.start()

    data = Path(__file__).resolve().parent / "data"
    with (data / "test_x.csv").open(newline="") as stream:
        images = [[int(pixel) for pixel in row] for row in csv.reader(stream)]
    with (data / "test_ref.csv").open(newline="") as stream:
        reference = list(csv.DictReader(stream))
    w1, w2 = (
        [[int(byte, 16) for byte in row.split()] for row in (data / name).read_text().splitlines()]
        for name in ("W1_packed.hex", "W2_packed.hex")
    )
    indices = range(len(images)) if os.environ.get("BITNET_FULL_SUITE") == "1" else (0, 1, 359)

    for index in indices:
        expected = reference[index]
        await host.send(1)  # START: se reutiliza el chip sin reiniciar el reloj.
        assert (host.valid, host.flag) == (0, 0), f"START imagen {index}"
        for activation, weights in zip(images[index], w1, strict=True):
            await host.send(3, activation)
            if activation:
                for byte in weights:
                    await host.send(4, byte)
        for weights in w2:
            for byte in weights:
                await host.send(4, byte)
        assert (host.valid, host.flag) == (1, 0), f"Fin de imagen {index}"

        await host.send(5, 0)
        assert host.uo == int(expected["class"]), f"Clase imagen {index}"
        await host.send(5, 1)
        assert host.uo == int(expected["s"]), f"Shift imagen {index}"
        for score in range(10):
            await host.send(5, 2)
            lo = host.uo
            await host.send(5, 2)
            actual = int.from_bytes(bytes((lo, host.uo)), "little", signed=True)
            assert actual == int(expected[f"y{score}"]), f"y{score} imagen {index}"

    # La última imagen de ambas suites se clasifica como 7.
    await host.send(2, 2)
    assert host.uo == 0x07, "Display de siete segmentos para 7"
    await host.send(2, 0)
    await host.send(5, 3)
    assert host.uo == 0xB1, "Identificador del proyecto"
