# Comunicación Paso a Paso entre Pong RISC-V y la EEPROM ST24C04 (FPGBC)

Este documento describe de forma detallada y paso a paso cómo se comunica el videojuego **Pong** (`RISCV-FEMTO/firmware/consola_cart_boot/pong/game.c`) con la memoria no volátil externa **EEPROM ST24C04** sobre el **SoC oficial LiteX** del repositorio madre [`FPGBC_digital_UN`](https://github.com/digital-un-2026-2/FPGBC_digital_UN), reutilizando los drivers oficiales de `firmware/lib_unal/` y el periférico oficial [`soc/FPGBC_eeprom`](https://github.com/digital-un-2026-2/FPGBC_eeprom) sin duplicar hardware.

---

## 1. Arquitectura General de la Comunicación

La comunicación atraviesa **cinco capas bien separadas**, de modo que la lógica del juego (`game.c`) nunca manipula pines I2C directamente y puede seguir funcionando en RAM si el SoC se compila sin EEPROM (`#ifdef EEPROM_I2C_BASE`):

```mermaid
flowchart LR
    A["Juego Pong<br/>consola_cart_boot/pong/game.c"] -->|"Eventos: inicio, teclado,<br/>victoria, consulta TOP 3"| B["Capa de Persistencia<br/>lib_unal/eeprom_perfil.c<br/>lib_unal/eeprom_scores.c"]
    B -->|"Lectura / escritura<br/>byte a byte (0x00..0xFF)"| C["Driver I2C Bajo Nivel<br/>lib_unal/eeprom_i2c.c"]
    C -->|"Bus Wishbone 32b<br/>EEPROM_I2C_BASE = 0x8045_0000"| D["Periférico RTL LiteX<br/>I2CEEPROMController<br/>soc/FPGBC_eeprom"]
    D -->|"I2C Open-Drain<br/>Pin 23 SDA / Pin 24 SCL"| E[("EEPROM Física<br/>ST24C04<br/>512 Bytes")]
```

| Capa | Archivo / Módulo | Responsabilidad |
|---|---|---|
| **Aplicación (Juego)** | `RISCV-FEMTO/firmware/consola_cart_boot/pong/game.c` | Decide **cuándo** leer o guardar (arranque, nuevo usuario en teclado `6 × 6`, victoria en `ST_OVER` y vista `TOP 3`). Nunca escribe dentro del bucle de 60 Hz. |
| **Persistencia de Perfiles** | `FPGBC_digital_UN/firmware/lib_unal/eeprom_perfil.{h,c}` | Administra **3 ranuras** independientes (`0x40..0x91`, Magic `0xB8`), cada una con nombre (`char[13]`) y contador de victorias (`uint32_t`). |
| **Persistencia Top 3** | `FPGBC_digital_UN/firmware/lib_unal/eeprom_scores.{h,c}` | Administra la tabla **`TOP 3`** (`0x10..0x34`, Magic `0xA7`), ordenada de mayor a menor sin duplicar nombres. |
| **Driver I2C MMIO** | `FPGBC_digital_UN/firmware/lib_unal/eeprom_i2c.{h,c}` | Traduce `eeprom_i2c_write_byte()` y `eeprom_i2c_read_byte()` a escrituras/lecturas de registros en `0x8045_0000` con timeout acotado. |
| **Hardware RTL / FPGA** | `soc/FPGBC_eeprom` (`I2CEEPROMController`) + `FPGBC_unal_platform.py` | Genera las señales I2C físicas (`START`, dirección, dato, `ACK`/`NACK`, `STOP` y espera de escritura interna `t_WR`) sobre los pines **23 (`SDA`)** y **24 (`SCL`)** de la FPGA `GW2AR-LV18EQ144PC8/I7`. |

---

## 2. Capa Física y Registros MMIO (`EEPROM_I2C_BASE = 0x8045_0000`)

### 2.1 Pines Físicos en la Placa Funnyplaying FPGBC (`GW2AR-LV18EQ144PC8/I7`)

Definidos en `FPGBC_digital_UN/soc/FPGBC_unal_platform.py`:

| Señal | Pin FPGA | Estándar eléctrico | Función |
|---|---:|---|---|
| **`eeprom_i2c.sda`** | **`23`** | `LVCMOS33` (bidireccional open-drain) | Línea de datos seriales I2C hacia la `ST24C04`. |
| **`eeprom_i2c.scl`** | **`24`** | `LVCMOS33` (open-drain) | Línea de reloj serial I2C generada por el controlador maestro. |

### 2.2 Mapa de Registros Wishbone del Controlador (`eeprom_i2c.c`)

El controlador `I2CEEPROMController` está mapeado en el bus Wishbone de `FPGBC_unal_target.py` en la región sin caché **`0x8045_0000`** (`4 KiB`):

| Offset | Registro | Acceso | Bits / Constantes | Uso exacto |
|---|---|---|---|---|
| `+0x00` | **`I2C_ADDR`** | W | `[7:0]` | Dirección interna del byte en el Bloque 0 de la ST24C04 (`0x00 .. 0xFF`). |
| `+0x04` | **`I2C_DATA`** | R / W | `[7:0]` | Byte a escribir (antes de `WRITE`) o byte leído (después de `READ`). |
| `+0x08` | **`I2C_CTRL`** | W | `0x01` = `I2C_CTRL_WRITE`<br>`0x02` = `I2C_CTRL_READ` | Dispara una transacción I2C completa de escritura o lectura de 1 byte. |
| `+0x0C` | **`I2C_STATUS`** | R | `bit 0` (`0x01`) = `BUSY`<br>`bit 1` (`0x02`) = `ACKERR` | Indica si el controlador está ocupado (`BUSY`) o si el esclavo devolvió `NACK` (`ACKERR`). |

### 2.3 Secuencia Interna de una Operación de 1 Byte (`eeprom_i2c.c`)

1. **Espera previa (`i2c_wait_ready()`):** Sondea `I2C_STATUS & I2C_STATUS_BUSY` con un límite máximo de **`2,000,000` iteraciones** (`I2C_TIMEOUT_LOOPS`). Si el bus queda atascado, retorna `false` sin colgar el juego.
2. **Para escribir un byte (`eeprom_i2c_write_byte(addr, data)`):**
   - Escribe `I2C_ADDR = addr`.
   - Escribe `I2C_DATA = data`.
   - Escribe `I2C_CTRL = 0x01` (`I2C_CTRL_WRITE`).
   - Espera a que `BUSY == 0` (el hardware completa `START -> 0xA0 -> addr -> data -> STOP` y respeta el ciclo interno de grabación `t_WR` de la ST24C04).
   - Devuelve `true` solo si `(I2C_STATUS & I2C_STATUS_ACKERR) == 0`.
3. **Para leer un byte (`eeprom_i2c_read_byte(addr, &out_data)`):**
   - Escribe `I2C_ADDR = addr`.
   - Escribe `I2C_CTRL = 0x02` (`I2C_CTRL_READ`).
   - Espera a que `BUSY == 0` (`START -> 0xA0 -> addr -> rSTART -> 0xA1 -> rx_byte + NACK -> STOP`).
   - Si `ACKERR == 0`, guarda `(uint8_t)(I2C_DATA & 0xFF)` en `*out_data` y retorna `true`.

---

## 3. Mapa de Memoria Oficial en la EEPROM ST24C04 (Sin Colisiones)

La organización de memoria en el Bloque 0 (`0x00 .. 0xFF`) separa físicamente la tabla **Top 3** de las **3 ranuras de perfiles**, evitando cualquier solapamiento:

```text
Dirección ST24C04 (Bloque 0: 0x00 .. 0xFF)
+-------------------------------------------------------------------------+
| 0x00 .. 0x0F | (16 B) Reservado / libre                                 |
+-------------------------------------------------------------------------+
| 0x10         | [0xA7] Magic Byte de la tabla TOP 3                      |
| 0x11 .. 0x1C | (12 B) HighScore[0]: nombre[8] (7 chars + NUL) + score   |
| 0x1D .. 0x28 | (12 B) HighScore[1]: nombre[8] (7 chars + NUL) + score   |
| 0x29 .. 0x34 | (12 B) HighScore[2]: nombre[8] (7 chars + NUL) + score   |
+-------------------------------------------------------------------------+
| 0x35 .. 0x3F | (11 B) Espacio libre de separación                       |
+-------------------------------------------------------------------------+
| 0x40         | [0xB8] Magic Byte Ranura 0                               |
| 0x41 .. 0x51 | (17 B) PerfilJugador[0]: nombre[13] + victorias (u32 LE) |
| 0x52 .. 0x5F | (14 B) Relleno de stride (0x20 bytes por ranura)         |
+-------------------------------------------------------------------------+
| 0x60         | [0xB8] Magic Byte Ranura 1                               |
| 0x61 .. 0x71 | (17 B) PerfilJugador[1]: nombre[13] + victorias (u32 LE) |
| 0x72 .. 0x7F | (14 B) Relleno de stride                                 |
+-------------------------------------------------------------------------+
| 0x80         | [0xB8] Magic Byte Ranura 2                               |
| 0x81 .. 0x91 | (17 B) PerfilJugador[2]: nombre[13] + victorias (u32 LE) |
+-------------------------------------------------------------------------+
| 0x92 .. 0xFF | (110 B) Disponible para expansión futura                 |
+-------------------------------------------------------------------------+
```

### 3.1 Estructuras Binarias Empaquetadas (`__attribute__((packed))`)

- **`PerfilJugador` (`17 bytes`, `eeprom_perfil.h`):**
  - `nombre[13]` (`+0 .. +12`): hasta 12 caracteres ASCII + terminador `'\0'` (en el teclado del HUD de Pong se usan hasta 7 caracteres).
  - `victorias` (`+13 .. +16`): `uint32_t` en formato *little-endian*.
- **`HighScore` (`12 bytes` × 3 = `36 bytes`, `eeprom_scores.h`):**
  - `nombre[8]` (`+0 .. +7`): hasta 7 caracteres ASCII + terminador `'\0'`.
  - `score` (`+8 .. +11`): `uint32_t` en formato *little-endian* (almacena las victorias acumuladas del jugador).

> **Compromiso seguro al escribir (*write-then-magic*):** Tanto `guardar_perfil_raw()` como `guardar_tabla()` escriben **primero todos los bytes de datos** y **al final** escriben el Magic Byte (`0xB8` o `0xA7`). Si una EEPROM viene de fábrica (`0xFF`) o quedó a medio formatear, `init_slot()` / `scores_init()` detectan que el Magic Byte no coincide y reinicializan limpiamente la estructura con `"---"` y `0`.

---

## 4. Flujo Paso a Paso de la Comunicación en Pong (`game.c`)

El juego ejecuta operaciones I2C **exclusivamente ante 4 eventos discretos**, nunca durante el refresco de cuadros (~63 Hz):

### Paso 1 — Arranque de la Consola (`game_init()`)
1. `game_init()` llama a `eeprom_cargar_inicio()`.
2. Bajo `#ifdef EEPROM_I2C_BASE`:
   - Llama a **`perfil_init()`**: revisa los bytes mágicos en `0x40`, `0x60` y `0x80`. Si alguna ranura es virgen (no tiene `0xB8`), la formatea con `("---", 0)` y graba `0xB8`.
   - Recorre las 3 ranuras (`s = 0, 1, 2`) llamando a **`perfil_cargar(s, &p)`**: copia en la tabla en RAM `g_users[]` todos los perfiles cuyo nombre no sea vacío ni `"---"`.
   - Llama a **`scores_init()`**: verifica el Magic Byte `0xA7` en `0x10` y formatea la tabla `TOP 3` si es nueva.
   - Si no había ningún usuario guardado (EEPROM recién estrenada), crea automáticamente el usuario inicial **`"DANIEL"`** en la ranura 0 llamando a `perfil_guardar_nombre(0, "DANIEL", true)`.
3. A partir de este instante, el menú principal (`USUARIO / SCORE`, `> DANIEL`, `WINS: N`) se dibuja leyendo únicamente la copia en RAM `g_users[]`, sin generar tráfico I2C.

### Paso 2 — Creación de un Nuevo Usuario en el Teclado Virtual `6 × 6`
1. El jugador selecciona `AGREGAR` con `LEFT`/`RIGHT` y escribe un nombre (hasta 7 letras/dígitos) en la rejilla `6 × 6` del HUD `15 × 15`.
2. Al confirmar en **`OK`**, `game.c` verifica que haya ranura libre (máximo `3` ranuras en EEPROM) y asigna la primera ranura disponible (`slot = 0, 1 o 2`).
3. Llama a **`perfil_guardar_nombre(slot, nombre, true)`**:
   - Empaqueta `PerfilJugador` con `nombre` y `victorias = 0`.
   - Escribe los 17 bytes en `0x41 + slot*0x20` y confirma con `0xB8` en `0x40 + slot*0x20`.
4. El nuevo usuario queda inmediatamente activo en RAM y persistente tras reiniciar la consola.

### Paso 3 — Fin de Partida y Registro de Victoria (`ST_OVER`)

Cuando uno de los jugadores alcanza `WIN_SCORE = 7`, `game.c` dispara la secuencia de guardado **una sola vez por partida** (protegida por la bandera `match_recorded`):

```mermaid
sequenceDiagram
    participant J as Jugador / game.c
    participant P as eeprom_perfil.c
    participant S as eeprom_scores.c
    participant I as eeprom_i2c.c
    participant HW as I2CEEPROMController<br/>(0x8045_0000)
    participant EE as ST24C04<br/>(Pins 23/24)

    J->>J: score == 7 (ST_OVER) y match_recorded == 0
    J->>J: Determina ganador local (IA, Local o Maestro/Esclavo)
    J->>P: perfil_sumar_victoria(slot)
    P->>I: eeprom_i2c_read_byte() x 17 B (ranura actual)
    I->>HW: I2C_ADDR + I2C_CTRL=READ -> espera BUSY=0
    HW->>EE: START + 0xA0 + addr + rSTART + 0xA1 + RX + STOP
    EE-->>P: PerfilJugador (nombre, victorias)
    P->>P: victorias = victorias + 1
    P->>I: eeprom_i2c_write_byte() x 17 B + Magic 0xB8
    I->>HW: I2C_ADDR + I2C_DATA + I2C_CTRL=WRITE -> espera t_WR
    HW->>EE: START + 0xA0 + addr + byte + STOP (x18)
    P-->>J: true (perfil persistido)

    J->>S: scores_registrar(nombre, victorias)
    S->>I: Leer TOP 3 (0x11..0x34, 36 B)
    S->>S: Actualizar puntaje sin duplicar nombre y ordenar
    S->>I: Escribir TOP 3 actualizado (36 B) + Magic 0xA7 (0x10)
    I->>HW: Transacciones I2C WRITE hacia 0x11..0x34 y 0x10
    HW->>EE: Persistencia física en Bloque 0
    S-->>J: true (TOP 3 actualizado)
```

#### Regla de Localidad en Modo `1 VS 1 CABLE` (`FPGBC_red`)
- **Ningún dato de EEPROM se transmite por el cable GB Link.**
- Al terminar una partida enlazada entre dos consolas:
  - Si ganó el **Jugador 1 (`ROL_MAESTRO`)**, únicamente la consola maestra ejecuta `perfil_sumar_victoria()` y `scores_registrar()` en su propia EEPROM.
  - Si ganó el **Jugador 2 (`ROL_ESCLAVO`)**, únicamente la consola esclava registra la victoria en su propia EEPROM.
- En modo **`1 VS 1 LOCAL`** (dos jugadores en una sola consola), si el ganador es un usuario registrado (J1 o J2), se suma la victoria únicamente a la ranura del ganador; si gana `INVITADO`, no se modifica ninguna ranura.

### Paso 4 — Consulta de la Pantalla `TOP 3`
1. Al seleccionar `TOP 3` en el menú principal, `game.c` llama a **`scores_cargar_top(top)`**.
2. `eeprom_scores.c` verifica `0xA7` en `0x10` y lee los `36` bytes (`0x11 .. 0x34`) en 3 entradas `HighScore`.
3. `game.c` renderiza las 3 posiciones sobre la rejilla `15 × 15` de `video_scene`.

---

## 5. Tolerancia a Fallos y Protección del Rendimiento

1. **Sin bloqueo del bucle de 60 Hz:** Como escribir 1 byte en una ST24C04 requiere `t_WR ≈ 5–10 ms`, todas las escrituras se ejecutan exclusivamente fuera del peloteo activo (al arrancar, al confirmar el teclado o al finalizar la partida en `ST_OVER`).
2. **Degradación elegante ante fallo hardware:**
   - Si el SoC no incluye EEPROM (`EEPROM_I2C_BASE` no definido), el código compila y ejecuta en RAM sin errores.
   - Si la EEPROM física está desconectada o responde `NACK` (`ACKERR = 1`) o agota `I2C_TIMEOUT_LOOPS`, las funciones retornan `false`, el perfil en RAM mantiene la sesión activa y el juego nunca se bloquea.
3. **Protección contra doble conteo:** La bandera `match_recorded` impide que `ST_OVER` vuelva a sumar victorias en cuadros posteriores mientras se muestra la pantalla de fin de partida.

---

## 6. Verificación y Pruebas

La comunicación y lógica de persistencia sobre los drivers oficiales (`lib_unal/eeprom_perfil.c` y `eeprom_scores.c`) están cubiertas por la suite automática en [`RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas/`](https://github.com/digital-un-2026-2/FPGBC_juego/tree/main/RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas) (**23/23 pruebas aprobadas**):

| Prueba | Categoría | Qué verifica sobre la comunicación EEPROM | Resultado |
|---|---|---|---|
| **`N1`** | Normal | Arranque con EEPROM virgen (formateo inicial y creación de perfil por defecto). | **PASA** |
| **`N5`** | Normal | Fin de partida a 7 puntos y registro de victoria en la ranura correcta. | **PASA** |
| **`N6`** | Normal | Persistencia real tras reiniciar la consola + actualización ordenada de `TOP 3`. | **PASA** |
| **`N8`** | Normal | Creación de nuevo usuario desde el teclado `6 × 6` y guardado en ranura libre. | **PASA** |
| **`L4`** | Límite | Nombres de más de 7 letras truncados con seguridad sin desbordar buffers. | **PASA** |
| **`L5`** | Límite | Comportamiento correcto con las 3 ranuras de perfil llenas. | **PASA** |
| **`L6`** | Límite | Perfil acumulando 100 victorias sin overflow ni corrupción de formato. | **PASA** |
| **`E5`** | Error | Recuperación limpia ante datos corruptos en EEPROM (Magic Byte inválido). | **PASA** |
| **`E6`** | Error | Continuidad del juego cuando la EEPROM no responde por I2C (`ACKERR`/timeout). | **PASA** |

Además, el funcionamiento sobre hardware real fue validado en consola física **Funnyplaying FPGBC** (`GW2AR-LV18EQ144PC8/I7`) comprobando la carga de perfiles al encendido y el incremento independiente de victorias locales en cada placa.
