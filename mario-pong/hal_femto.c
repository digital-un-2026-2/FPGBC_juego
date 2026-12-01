/*
 * hal_femto.c - HAL de Pong para FemtoRV32 Quark.
 *
 * Hardware de referencia (repositorio digital_UN, rama main):
 *   UART:      base 0x00400000, 40 MHz, 57600 baudios.
 *   Panel LED: base 0x00470000, matriz HUB75 64x64, overlay de texto 8x8.
 *
 * Conserva la interfaz de mario-pong/hal.h. El mapa logico de Game Boy
 * (20x18 tiles) se mantiene en RAM y se reduce a 8x8 caracteres del panel.
 * Las ocho piezas de las dos raquetas y la pelota se superponen al fondo.
 *
 * Entrada de controles:
 *   Cada byte recibido por RXD representa directamente BTN_* de hal.h.
 *   Ejemplos: 0x40 = START, 0x01 = UP, 0x02 = DOWN, 0x00 = liberado.
 *
 * El panel Femto no tiene memoria de tiles Game Boy ni audio; por ello
 * hal_load_tiles() y hal_tone() son intencionalmente no-op.
 *
 * Compilacion prevista: -march=rv32i -mabi=ilp32 (sin extension M ni FPU).
 */
#include <stdint.h>
#include "hal.h"

#ifndef FEMTO_FRAME_LOOPS
/* Ajustar tras medir el periodo real de cuadro en la simulacion. */
#define FEMTO_FRAME_LOOPS 270000u
#endif

#define FEMTO_UART_BASE       0x00400000u
#define FEMTO_PANEL_BASE      0x00470000u

#define PANEL_COLS            8u
#define PANEL_ROWS            8u
#define PANEL_TEXT_FG         15u
#define PANEL_TEXT_BG         0u

/* Registros UART: offsets en bytes. */
#define UART_RX_DATA          0x08u
#define UART_STATUS_CTRL      0x10u
#define UART_RX_AVAIL         (1u << 8)
#define UART_RX_ACK           (1u << 1)

/* Registros del panel: offsets en bytes. */
#define PANEL_TEXT_ADDR       0x04u
#define PANEL_TEXT_DATA       0x08u
#define PANEL_TEXT_WE         0x14u
#define PANEL_SPRITE_WE       0x18u

/* Indices de tiles definidos en mario-pong/tiles.h. */
#define TILE_EMPTY            0u
#define TILE_SOLID            1u
#define TILE_WALL             2u
#define TILE_BALL             3u
#define TILE_NET              4u
#define TILE_DIGIT0           5u
#define TILE_LETTER_A         15u
#define TILE_CURSOR           41u
#define TILE_COLON            42u

static volatile uint32_t * const uart_regs =
    (volatile uint32_t *)FEMTO_UART_BASE;
static volatile uint32_t * const panel_regs =
    (volatile uint32_t *)FEMTO_PANEL_BASE;

/* Mapa de fondo equivalente al tilemap 20x18 que espera game.c. */
static uint8_t bg_map[MAP_H][MAP_W];
static uint8_t last_buttons;

/* game.c usa IDs 0..3 para jugador, 4..7 para CPU y 8 para la pelota.
 * Guardamos cada segmento por separado: no se deben colapsar en un solo sprite. */
struct hal_sprite {
    int16_t x;
    int16_t y;
    uint8_t visible;
};
static struct hal_sprite sprites[MAX_SPRITES];

static uint8_t coord_to_cell(int16_t value, uint8_t cell_span,
                             uint8_t max_value)
{
    uint8_t cell = 0u;

    if (value < 0) value = 0;
    if (value >= (int16_t)max_value)
        value = (int16_t)(max_value - 1u);

    while (value >= (int16_t)cell_span) {
        value = (int16_t)(value - cell_span);
        cell++;
    }

    if (cell >= PANEL_COLS) cell = PANEL_COLS - 1u;
    return cell;
}

/* Los codigos ASCII se corresponden con la ROM de fuentes del panel. */
static uint8_t tile_to_ascii(uint8_t tile)
{
    if (tile == TILE_EMPTY) return (uint8_t)' ';
    if (tile == TILE_SOLID) return (uint8_t)'|';
    if (tile == TILE_WALL)  return (uint8_t)'#';
    if (tile == TILE_BALL)  return (uint8_t)'o';
    if (tile == TILE_NET)   return (uint8_t)':';

    if (tile >= TILE_DIGIT0 && tile < TILE_DIGIT0 + 10u)
        return (uint8_t)('0' + (tile - TILE_DIGIT0));

    if (tile >= TILE_LETTER_A && tile < TILE_LETTER_A + 26u)
        return (uint8_t)('A' + (tile - TILE_LETTER_A));

    if (tile == TILE_CURSOR) return (uint8_t)'>';
    if (tile == TILE_COLON)  return (uint8_t)':';
    return (uint8_t)' ';
}

/* Pulso de escritura: el panel captura WE en el flanco negativo de clk. */
static void panel_io_settle(void)
{
    volatile uint8_t n;
    for (n = 0u; n < 16u; n++)
        __asm__ volatile ("nop");
}

static void panel_write_char(uint8_t x, uint8_t y, uint8_t ch)
{
    uint32_t address;
    uint32_t data;

    if (x >= PANEL_COLS || y >= PANEL_ROWS) return;

    /* El registro de texto tiene 64 posiciones: 8 columnas x 8 filas.
     * La logica RTL separa internamente las filas 0..3 y 4..7. */
    address = (uint32_t)y * PANEL_COLS + (uint32_t)x;

    /* Formato usado por panel_test.S: {bg[14:11], fg[10:7], char[6:0]}. */
    data = ((uint32_t)PANEL_TEXT_BG << 11) |
           ((uint32_t)PANEL_TEXT_FG << 7) |
           ((uint32_t)ch & 0x7Fu);

    panel_regs[PANEL_TEXT_WE / 4u] = 0u;
    panel_regs[PANEL_TEXT_ADDR / 4u] = address;
    panel_regs[PANEL_TEXT_DATA / 4u] = data;
    panel_regs[PANEL_TEXT_WE / 4u] = 1u;
    panel_io_settle();
    panel_regs[PANEL_TEXT_WE / 4u] = 0u;
}

static void panel_clear(void)
{
    uint8_t x, y;
    for (y = 0u; y < PANEL_ROWS; y++)
        for (x = 0u; x < PANEL_COLS; x++)
            panel_write_char(x, y, (uint8_t)' ');
}

static void render_panel(void)
{
    /* Muestreo de la matriz 20x18 sobre las 64 celdas del panel.
     * La reduccion es deliberada: el panel solo tiene 8x8 caracteres. */
    static const uint8_t source_x[PANEL_COLS] =
        { 0u, 2u, 5u, 7u, 10u, 12u, 15u, 17u };
    static const uint8_t source_y[PANEL_ROWS] =
        { 0u, 2u, 4u, 6u, 9u, 11u, 13u, 15u };

    uint8_t screen[PANEL_ROWS][PANEL_COLS];
    uint8_t x, y, id, px, py;

    for (y = 0u; y < PANEL_ROWS; y++) {
        for (x = 0u; x < PANEL_COLS; x++) {
            screen[y][x] =
                tile_to_ascii(bg_map[source_y[y]][source_x[x]]);
        }
    }

    /* Primero las raquetas (IDs 0..7), despues la pelota (ID 8). */
    for (id = 0u; id < 8u && id < MAX_SPRITES; id++) {
        if (!sprites[id].visible) continue;

        px = coord_to_cell(sprites[id].x, 20u, SCREEN_W);
        py = coord_to_cell(sprites[id].y, 18u, SCREEN_H);
        screen[py][px] = '|';
    }

    if (MAX_SPRITES > 8u && sprites[8].visible) {
        px = coord_to_cell(sprites[8].x, 20u, SCREEN_W);
        py = coord_to_cell(sprites[8].y, 18u, SCREEN_H);
        screen[py][px] = 'o';
    }

    for (y = 0u; y < PANEL_ROWS; y++)
        for (x = 0u; x < PANEL_COLS; x++)
            panel_write_char(x, y, screen[y][x]);
}

void hal_init(void)
{
    uint8_t x, y, i;

    for (y = 0u; y < MAP_H; y++)
        for (x = 0u; x < MAP_W; x++)
            bg_map[y][x] = TILE_EMPTY;

    for (i = 0u; i < MAX_SPRITES; i++)
        sprites[i].visible = 0u;

    last_buttons = 0u;

    panel_regs[PANEL_TEXT_WE / 4u] = 0u;
    panel_regs[PANEL_SPRITE_WE / 4u] = 0u;
    panel_clear();
}

void hal_shutdown(void)
{
    uint8_t i;
    for (i = 0u; i < MAX_SPRITES; i++)
        sprites[i].visible = 0u;
    panel_clear();
}

void hal_load_tiles(uint8_t first, uint8_t count, const uint8_t *data)
{
    /* El hardware tiene una ROM de fuente ASCII fija, no VRAM Game Boy. */
    (void)first;
    (void)count;
    (void)data;
}

void hal_set_bg(uint8_t tx, uint8_t ty, uint8_t tile)
{
    if (tx < MAP_W && ty < MAP_H)
        bg_map[ty][tx] = tile;
}

void hal_set_sprite(uint8_t id, int16_t x, int16_t y, uint8_t tile)
{
    (void)tile; /* El panel usa caracteres, no patrones de tile Game Boy. */

    if (id < MAX_SPRITES) {
        sprites[id].x = x;
        sprites[id].y = y;
        sprites[id].visible = 1u;
    }
}

void hal_hide_sprite(uint8_t id)
{
    if (id < MAX_SPRITES)
        sprites[id].visible = 0u;
}

uint8_t hal_buttons(void)
{
    uint32_t status;

    /* Registro de estado: bit 8 = rx_avail. */
    status = uart_regs[UART_STATUS_CTRL / 4u];

    if (status & UART_RX_AVAIL) {
        last_buttons = (uint8_t)(uart_regs[UART_RX_DATA / 4u] & 0xFFu);

        /* rx_ack es uart_ctrl[1]. Se activa y luego se limpia. */
        uart_regs[UART_STATUS_CTRL / 4u] = UART_RX_ACK;
        uart_regs[UART_STATUS_CTRL / 4u] = 0u;
    }

    /* Mantiene el ultimo estado hasta que llegue otro byte por UART. */
    return last_buttons;
}

void hal_tone(uint16_t hz)
{
    /* No existe un periférico de audio conectado en este SoC. */
    (void)hz;
}

#define UART_TX_BUSY  (1u << 9)
#define UART_TX_DATA  0x08u
#define UART_TX_START 1u

static uint16_t frame_number = 0;

static void uart_send(uint8_t data)
{
    // Esperar a que el UART este disponible
    while (uart_regs[UART_STATUS_CTRL / 4u]
           & UART_TX_BUSY)
    {
    }

    // Escribir el dato
    uart_regs[UART_TX_DATA / 4u] = data;

    // Iniciar la transmision
    uart_regs[UART_STATUS_CTRL / 4u] =
        UART_TX_START;

    // Limpiar la orden de transmision
    uart_regs[UART_STATUS_CTRL / 4u] = 0u;
}

static void uart_send16(uint16_t value)
{
    uart_send((uint8_t)value);
    uart_send((uint8_t)(value >> 8));
}

static void send_frame(void)
{
    uint8_t x, y, i;

    // Encabezado del frame
    uart_send(0xAA);
    uart_send(0x55);

    // Numero de frame
    uart_send16(frame_number);

    // Transmitir el mapa de fondo
    for (y = 0; y < MAP_H; y++)
    {
        for (x = 0; x < MAP_W; x++)
        {
            uart_send(bg_map[y][x]);
        }
    }

    // Transmitir los sprites
    for (i = 0; i < MAX_SPRITES; i++)
    {
        uart_send(sprites[i].visible);

        uart_send16((uint16_t)sprites[i].x);
        uart_send16((uint16_t)sprites[i].y);
    }

    // Fin del frame
    uart_send(0x55);
    uart_send(0xAA);

    frame_number++;
}

int hal_frame(void)
{
    render_panel();

    send_frame();

    return 1;
}

/* game.c llama waitpadup() al salir. En Femto la liberacion llega como 0x00
 * por UART, por lo que no se bloquea esperando un teclado fisico. */
void waitpadup(void)
{
    /* Intencionalmente vacia. */
}
