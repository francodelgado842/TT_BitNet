# BitNet ternario para Tiny Tapeout

Acelerador de inferencia 64–32–10 del Proyecto A de VLSI (UdeC). RTL original del kit del curso, con el mismo módulo `tt_um_vlsi26_bitnet` y protocolo por pines. El repositorio usa la plantilla **TinyTapeout/ttsky-verilog-template**, la acción **ttsky26d**, el PDK **sky130A** y LibreLane.

| Parámetro | Valor |
| --- | --- |
| Tile Tiny Tapeout | 2 × 2 |
| Reloj de la ficha (`info.yaml`) | 25 000 000 Hz |
| Reloj del flujo físico (`src/config.json`) | `clk`, período de 40 ns |
| Dimensiones nominales de la macro SKY130 | 334.88 × 225.76 µm |
| Área nominal del rectángulo | 75 602.5088 µm² (0.0756025088 mm²) |

## Subir el proyecto a GitHub

1. Abre [TinyTapeout/ttsky-verilog-template](https://github.com/TinyTapeout/ttsky-verilog-template). Usa **Use this template → Create a new repository** o **Fork**. Elige la plantilla **SKY130**.
2. Clona tu repositorio con GitHub Desktop o Git. Descomprime el ZIP en una carpeta aparte. Copia **el contenido** del ZIP en la raíz del clon, junto a la carpeta `.git`, y acepta reemplazar los archivos coincidentes. Conserva la carpeta oculta `.github`. Comprueba que GitHub Desktop muestre los cambios antes del commit.
3. Si quedaron archivos de ejemplo como `src/project.v`, puedes retirarlos. El flujo selecciona los archivos de `info.yaml` y el testbench de `test/Makefile`.
4. Haz **Commit** y **Push**. En **Actions**, habilita las acciones si GitHub lo pide (habitual en forks). Abre **gds** y, si el push inicial no disparó la corrida, usa **Run workflow** sobre tu rama principal. El workflow `test` corre la simulación RTL.

Con Git instalado, después de copiar los archivos puedes hacer el commit desde la raíz del clon:

```text
git add -A
git commit -m "Configure BitNet SKY130 2x2 at 25 MHz"
git push
```

## Descargar el GDS y ver el layout 2D

En **Actions → gds → corrida → Summary → Artifacts**:

| Artefacto | Contenido |
| --- | --- |
| `bitnet-layout-2x2-25mhz` | GDS, OASIS, LEF, vista 2D `gds_render.png`, `physical-report.md`, métricas, configuración resuelta y estadística de síntesis |
| `tt_submission` | Paquete original de Tiny Tapeout, incluido el netlist y los archivos de la macro |
| `gds_render` | PNG de la vista superior del layout |
| `GDS_logs` | Archivos de la corrida y reportes para diagnosticar síntesis, ruteo y temporización |

Puedes abrir el `.gds` o `.oas` en **KLayout** para navegar el layout por capas. Si falla el render automático, el GDS también se puede inspeccionar en KLayout. La descarga del PNG funciona sin GitHub Pages.

Para activar el visor web opcional, ve a **Settings → Pages → Build and deployment → Source → GitHub Actions** y crea una variable de repositorio `ENABLE_TT_PAGES` con valor `true` en **Settings → Secrets and variables → Actions → Variables**. Vuelve a ejecutar `gds`.

## Cómo leer el área y verificar los 25 MHz

- **Área de la macro**. El reporte toma ancho y alto del `SIZE` del LEF generado y los multiplica. Es la superficie reservada para el bloque completo.
- **Área del core**. Es la región interior del floorplan que usa la herramienta de implementación.
- **Área de celdas estándar**. `design__instance__area__stdcell` en `metrics.csv` cuantifica las celdas del diseño implementado. El reporte también indica qué porcentaje del core representan.
- **Área de síntesis**. Consulta `synthesis-stats.txt` si necesitas reportar la estimación de Yosys antes del ruteo.
- **Cierre a 25 MHz**. Confirma `CLOCK_PERIOD = 40` en `resolved.json` y revisa que los peores slacks de setup y hold de la corrida física sean mayores o iguales a cero. Comprueba también el estado de los jobs `precheck` y `gl_test`.

El cálculo nominal del tile está disponible desde ahora. Los datos de ocupación y temporización se obtienen de cada ejecución de LibreLane.

## Pruebas

En Linux o WSL, con Icarus Verilog, Make y Python instalados:

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r test/requirements.txt
make -C test
python -m cocotb_tools.check_results test/results.xml
```

Con `BITNET_FULL_SUITE=1 make -C test` se comprueban las 360 imágenes del curso, sus shifts y los diez scores de cada imagen. En CI se comprueban tres imágenes tanto en RTL como en el job `gl_test` con el netlist de Tiny Tapeout. Las pruebas también verifican el reset y el handshake.
