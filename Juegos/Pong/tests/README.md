# Pruebas de Pong

Las pruebas de validación del Pong se cubren en tres entornos dentro del proyecto:

1. **Emulación Game Boy (`pong.gb`):**
   - Abrir [`../assets/pong.gb`](../assets/pong.gb) en **BGB** o **mGBA** tras compilar con [`../tools/compile.bat`](../tools/compile.bat).
   - Verificar modos `CONTRA IA` (`FACIL`, `NORMAL`, `DIFICIL`), `1 VS 1` (`LOCAL` y `CABLE`), pausa (`START`) y efectos de sonido APU.

2. **Simulador en PC y pruebas automáticas sin ventana:**
   - La suite original para PC / `hal_test.c` y su documentación de apoyo están archivadas en [`../../../Investigacion/04_Pruebas/simulador_pc_mario_pong/README_mario_pong.md`](../../../Investigacion/04_Pruebas/simulador_pc_mario_pong/README_mario_pong.md).

3. **Simulación RTL RISC-V (FemtoRV32 + telemetría UART):**
   - Los testbenches se encuentran en `RISCV-FEMTO/simulacion/pong_soc_dual/` y las capturas verificadas de menú, pausa, `1 VS 1` local y enlace cable en [`../../../Investigacion/05_Resultados/pong_riscv_uart/screen_01_menu_principal.png`](../../../Investigacion/05_Resultados/pong_riscv_uart/screen_01_menu_principal.png).
