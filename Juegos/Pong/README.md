# Pong — Game Boy & FPGBC

Implementación portátil del videojuego **Pong** en C, diseñada con una capa de abstracción de hardware (`hal.h`) que permite compilar el mismo núcleo para **Game Boy / GBC** (`hal_gbdk.c`), para el procesador **RISC-V FemtoRV32** de FPGBC (`hal_fpgbc.c`) y para simulación en **PC con raylib** (`hal_pc.c`).

---

## Características Principales

- **Modos de juego:**
  - **Contra IA:** 3 niveles de dificultad (`FACIL`, `NORMAL`, `DIFICIL`) con adaptación de velocidad.
  - **1 vs 1 Local:** dos jugadores en la misma consola (`Flechas` para J1, `A` / `B` para J2).
  - **1 vs 1 por Cable (GB Link):** protocolo por paquetes con suma de verificación (`link.c`) y rol automático Maestro/Esclavo.
- **Audio:** secuenciador de efectos en `sound.c` (saque, rebote en raqueta/pared, aceleración, pausa, punto ganado/perdido, victoria/derrota).
- **Físicas en enteros:** sin `float` ni división en el lazo crítico, totalmente compatible con RV32I y SM83.

---

## Controles

| Acción | Botón Game Boy |
| :--- | :--- |
| Mover cursor / Raqueta J1 | Cruceta Arriba / Abajo |
| Raqueta J2 (en 1 vs 1 Local) | `A` (subir) / `B` (bajar) |
| Entrar / Confirmar / Sacar / Pausar | `START` |
| Volver / Cancelar | `SELECT` (o `B` en menú principal) |

---

## Estructura de Carpetas

```text
Pong/
├── include/               # Cabeceras públicas (game.h, hal.h, link.h, link_pc.h, sound.h, tiles.h)
├── src/                   # Lógica portátil (game.c, main.c, link.c, sound.c) y HALs (hal_gbdk.c, hal_fpgbc.c, hal_pc.c, link_pc.c)
├── assets/                # Gráficos 2bpp (tiles.c) y ROM compilada (pong.gb)
├── tools/                 # Scripts y Makefiles (compile.bat, Makefile.gbdk, Makefile, Makefile.fpgbc)
├── tests/                 # Guía de pruebas del juego
└── README.md              # Este archivo
```

---

## Compilación y Ejecución

- **Ejecutar en emulador (BGB / mGBA):** abrir [`assets/pong.gb`](assets/pong.gb).
- **Recompilar ROM Game Boy (GBDK-2020):** ejecutar [`tools/compile.bat`](tools/compile.bat) o desde `tools/`:
  ```cmd
  make -f Makefile.gbdk GBDK_HOME=C:/gbdk/
  ```
- **Compilar para consola FPGA FPGBC (SoC LiteX + FemtoRV):** usar [`tools/Makefile.fpgbc`](tools/Makefile.fpgbc).
- **Documentación relacionada:**
  - [Guía de pruebas de Pong](tests/README.md)
  - [Propuesta de periférico de video FPGBC](../../Investigacion/01_Arquitectura/VIDEO_propuesta_periferico.md)
  - [Diseño del modo 1 vs 1](../../Investigacion/03_Desarrollo/README_IMPLEMENTACION_1VS1_pong.md)
