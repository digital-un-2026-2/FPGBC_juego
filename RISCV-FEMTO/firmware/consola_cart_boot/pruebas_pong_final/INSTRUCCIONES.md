# Cómo subir las pruebas y la corrección (FPGBC_juego)

Contenido de esta carpeta:

| Archivo | Qué es |
|---|---|
| `GUIA_ISSUES.md` | Paso a paso y textos listos para los 8 issues y el PR de cierre de `consola_femtoRV`. Hazla primero, así el PR de abajo ya puede decir `Closes #…`. |
| `pruebas/` | Carpeta nueva que va en `RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas/`. |
| `game.c` | `game.c` de main del 13-dic con la corrección de los textos que se cortaban. |
| `correccion_hud.patch` | Los mismos 2 cambios, por si prefieres editar a mano. |
| `pruebas_pong_final.zip` | Todo lo anterior comprimido. |

## 1. Revisar antes de subir

Abre https://github.com/digital-un-2026-2/FPGBC_juego/commits/main/RISCV-FEMTO/firmware/consola_cart_boot/pong/game.c

El último commit debe ser el de Oscar del 13-dic ("Integra Pong multi-fila sobre video_scene 15x15…").
Si hay uno más nuevo, **no reemplaces `game.c`**: haz los dos cambios a mano (paso 3b).

## 2. Subir la carpeta de pruebas en una rama nueva

1. En GitHub ve a `RISCV-FEMTO/firmware/consola_cart_boot/pong/` en la rama `main`.
2. **Add file → Upload files**.
3. Descomprime el zip en tu computador y arrastra **la carpeta `pruebas` completa**
   (no los archivos sueltos: si los arrastras uno por uno, GitHub los deja todos en
   `pong/` sin la subcarpeta).
4. Revisa que la lista muestre rutas como `pruebas/test_pong.c` y `pruebas/stub/generated/mem.h`.
   El `.gitignore` de la carpeta puede no subirse si tu sistema oculta archivos que
   empiezan por punto; si falta, créalo después con **Add file → Create new file**,
   nombre `pruebas/.gitignore`, contenido:
   ```
   obj/
   test_pong
   test_pong.exe
   ```
5. Mensaje del commit: `Agregar pruebas automáticas del Pong final (#ISSUE7)`.
6. Marca **Create a new branch for this commit and start a pull request**, nombre de la rama: `pruebas-pong-final`.
7. **Propose changes**. Todavía no crees el PR; primero el paso 3.

## 3. Corregir `game.c` en la misma rama

a. Si el paso 1 salió bien: en la rama `pruebas-pong-final`, entra a
   `RISCV-FEMTO/firmware/consola_cart_boot/pong/`, **Add file → Upload files**, arrastra el
   `game.c` de esta carpeta (reemplaza al actual). Mensaje:
   `Corregir textos del HUD que se cortaban: INVITADO y WINS con 3 dígitos (#ISSUE8)`.
   Commit directo a `pruebas-pong-final`.

b. Si `game.c` cambió: abre el archivo en la rama, pulsa el lápiz y haz los dos cambios
   de `correccion_hud.patch` (las líneas con `-` se quitan, las de `+` se ponen). Son en
   `draw_user_wins_row()` y en `draw_hud()`.

## 4. Abrir el PR

Base `main` ← compare `pruebas-pong-final`. Título:
`Pruebas automáticas del Pong final y corrección de textos del HUD`

Descripción:

```markdown
Closes #ISSUE7
Closes #ISSUE8

## Qué agrega
- `RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas/`: 23 pruebas en el PC del `game.c` que corre en la consola, con el `link.c`, el `sound.c` y los drivers EEPROM de `lib_unal` reales. Solo se reemplaza el hardware (pantalla, UART, audio, I2C) por una consola simulada. Corren en ~1 s.
- Cada caso declara estímulo, resultado esperado y criterio de aprobación (tabla en `pruebas/README.md`): 10 normales, 6 de límite, 6 de error (cable desconectado, ruido en la línea, eco, EEPROM corrupta, I2C sin respuesta) y 1 de estrés de 50 000 cuadros.
- `pruebas/PRUEBAS_HARDWARE.md`: lista de pruebas en la consola para registrar con video (arranque desde cartucho, CRC malo, EEPROM, 1 VS 1, volumen).

## Qué corrige
Las pruebas encontraron dos textos del HUD que se cortaban (N9, L6 y F1 fallaban con el `game.c` de main):
- `INVITADO` se veía como `INVITAD` en el marcador 1 VS 1 LOCAL.
- Un perfil de 7 letras con 100 victorias se veía como `WINS:10`.

## Cómo probar
    cd firmware/FPGBC_juego/RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas
    make

Antes de la corrección: 20 de 23 pasan. Después: 23 de 23.
```

Asigna el PR a ti, agrégalo al Project y pide revisión a Oscar (es el autor de la
integración de `game.c`) o a Daniel.

## 5. Probar en tu computador (opcional, recomendado antes de sustentar)

Necesitas Linux, WSL o macOS con `gcc` y `make`. Dentro de un clon de
FPGBC_digital_UN con submódulos:

```bash
cd firmware/FPGBC_juego && git fetch && git checkout pruebas-pong-final
cd RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas
make            # debe decir: Resultado: 23 de 23 pruebas pasan
make detalle    # dibuja la pantalla 15x15 en algunas pruebas
```

## Para la sustentación

Te pueden preguntar cómo se prueba algo que es de hardware en el PC. La respuesta
corta: el juego solo habla con el hardware a través de `hal.h` (que es tuyo, issue 3).
La prueba implementa `hal.h` con memoria en vez de registros, así que el `game.c` que
se prueba es el mismo archivo que se compila para la consola. Lo que esto no cubre
(el panel MIPI, la UART en Verilog, el I2C real y el arranque desde el cartucho) va en
`PRUEBAS_HARDWARE.md`.
