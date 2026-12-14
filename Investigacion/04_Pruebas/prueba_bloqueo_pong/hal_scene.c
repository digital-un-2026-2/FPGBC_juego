/*
 * hal_scene.c - HAL del Pong para el SoC OFICIAL de la consola
 *               (FemtoRV + video_scene MIPI + game_buttons + UART GB Link).
 *
 * game.c no cambia: sigue pensando en una pantalla de 160x144 con tiles de
 * 8x8 y hasta 16 sprites. Esta capa lo traduce a lo que ofrece video_scene:
 *
 *  PANTALLA  rejilla de 120x120. El campo del juego se dibuja a la MITAD
 *            (80x72) desplazado (OFS_X, OFS_Y). Asi una raqueta de 8x32 mide
 *            4x16 = exactamente un sprite de 16x16 con el patron "raqueta".
 *  SPRITES   game.c arma cada raqueta con 4 sprites de 8x8 y la pelota con 1.
 *            Aqui: raqueta J1 -> sprite 0, raqueta J2 -> sprite 1,
 *            pelota -> sprite 2. Las piezas 1..3 de cada raqueta se ignoran.
 *  FONDO     la cancha (paredes y red) esta en la ROM de fondo
 *            (roms_pong/background_rgb.hex), no se dibuja por software.
 *  TEXTO     game.c escribe letras y numeros como tiles del fondo. Se guardan
 *            en un mapa sombra de 20x18 y en cada cuadro se elige UNA fila
 *            para mostrar en el HUD (15 columnas):
 *              1) la fila con el cursor del menu (opcion elegida)
 *              2) si no hay, la primera fila con texto fuera del marcador
 *                 (PAUSA, GANASTE, SIN CONEXION...)
 *              3) si no hay, la fila del marcador.
 *  BOTONES   game_buttons (activos en bajo, con antirrebote de 2 cuadros) ->
 *            mascara BTN_* de hal.h.
 *  ENLACE    1 VS 1 por el mismo UART del GB Link (el de litex_term).
 *  SONIDO    todavia no hay pin de audio identificado: hal_tone no hace nada.
 *  CUADRO    gfx_commit(true) publica escena y espera el VSync (~63 Hz).
 */
#include <stdbool.h>
#include <stdint.h>
#ifdef HAL_DEBUG
#include <stdio.h>
#endif

#include <generated/csr.h>
#include <generated/soc.h>
#include <irq.h>
#include <libbase/uart.h>
#include <lib_unal/game_buttons.h>

#include "gfx.h"
#include "hal.h"
#include "tiles.h"

/* Geometria: igual que en roms_pong/generar_roms.py */
#define OFS_X  20
#define OFS_Y  28

/* Ids de sprite que usa game.c */
#define SPR_P1    0
#define SPR_P2    4
#define SPR_BALL  8

#define COLOR_P1    GFX_RGB(80, 200, 255)
#define COLOR_P2    GFX_RGB(255, 120, 80)
#define COLOR_BALL  GFX_RGB(255, 255, 255)

#define FILA_MARCADOR 1

static uint8_t mapa[MAP_H][MAP_W];      /* tiles de texto que escribio game.c */
static bool    mapa_cambio = true;
static char    hud_actual[GFX_HUD_COLS];

/* Antirrebote por bit (2 muestras consecutivas iguales) */
static uint8_t btn_prev_raw;
static uint8_t btn_stable;

/* ----------------------------------------------------------------- init */
void hal_init(void)
{
    uint32_t i;

#ifdef CONFIG_CPU_HAS_INTERRUPT
    irq_setmask(0);
    irq_setie(1);
#endif
    uart_init();

#ifdef HAL_DEBUG
    printf("\n[pong] video_scene_status=0x%02lx",
           (unsigned long)video_scene_status_read());
#ifdef CSR_GAME_BUTTONS_BASE
    printf(" game_buttons_in=0x%02lx\n",
           (unsigned long)(game_buttons_in_read() & 0xFFu));
#else
    printf(" (sin CSR_GAME_BUTTONS_BASE)\n");
#endif
#endif

    btn_prev_raw = 0;
    btn_stable   = 0;

    gfx_sprite_hide(0);
    gfx_sprite_hide(1);
    gfx_sprite_hide(2);
    gfx_hud_puts(0, "               ");
    for (i = 0; i < GFX_HUD_COLS; i++)
        hud_actual[i] = ' ';
    gfx_commit(true);
}

void hal_shutdown(void) {}

/* Los tiles los dibuja el hardware (ROMs): no hay que cargarlos */
void hal_load_tiles(uint8_t first, uint8_t count, const uint8_t *data)
{
    (void)first; (void)count; (void)data;
}

/* ---------------------------------------------------------------- texto */
void hal_set_bg(uint8_t tx, uint8_t ty, uint8_t tile)
{
    if (tx >= MAP_W || ty >= MAP_H)
        return;
    if (mapa[ty][tx] != tile) {
        mapa[ty][tx] = tile;
        mapa_cambio = true;
    }
}

static char tile_a_ascii(uint8_t t)
{
    if (t >= TILE_DIGIT0 && t < TILE_DIGIT0 + 10)
        return (char)('0' + (t - TILE_DIGIT0));
    if (t >= TILE_LETTER_A && t < TILE_LETTER_A + 26)
        return (char)('A' + (t - TILE_LETTER_A));
    if (t == TILE_CURSOR)
        return '>';
    return ' ';
}

static bool fila_tiene(uint8_t ty, bool solo_cursor)
{
    uint8_t x;
    for (x = 0; x < MAP_W; x++) {
        uint8_t t = mapa[ty][x];
        if (solo_cursor ? (t == TILE_CURSOR) : (tile_a_ascii(t) != ' '))
            return true;
    }
    return false;
}

/* Elige la fila a mostrar y la centra en las 15 columnas del HUD */
static void actualizar_hud(void)
{
    char linea[MAP_W];
    char nuevo[GFX_HUD_COLS];
    int fila = -1, ini, fin, largo, x, col;

    for (x = 0; x < MAP_H && fila < 0; x++)
        if (fila_tiene((uint8_t)x, true)) fila = x;
    for (x = 0; x < MAP_H && fila < 0; x++)
        if (x != FILA_MARCADOR && fila_tiene((uint8_t)x, false)) fila = x;
    if (fila < 0)
        fila = FILA_MARCADOR;

    for (x = 0; x < MAP_W; x++)
        linea[x] = tile_a_ascii(mapa[fila][x]);
    ini = 0;
    while (ini < MAP_W && linea[ini] == ' ') ini++;
    fin = MAP_W - 1;
    while (fin >= ini && linea[fin] == ' ') fin--;
    largo = fin - ini + 1;
    if (largo > GFX_HUD_COLS) {            /* mas de 15: se recorta al centro */
        ini += (largo - GFX_HUD_COLS) / 2;
        largo = GFX_HUD_COLS;
    }

    for (col = 0; col < GFX_HUD_COLS; col++)
        nuevo[col] = ' ';
    if (largo > 0) {
        int desde = (GFX_HUD_COLS - largo) / 2;
        for (x = 0; x < largo; x++)
            nuevo[desde + x] = linea[ini + x];
    }
    /* Solo se envian las columnas que cambiaron */
    for (col = 0; col < GFX_HUD_COLS; col++) {
        if (nuevo[col] != hud_actual[col]) {
            gfx_hud_putc((uint8_t)col, nuevo[col]);
            hud_actual[col] = nuevo[col];
        }
    }
}

/* -------------------------------------------------------------- sprites */
static int8_t a_x(int16_t x) { return (int8_t)(OFS_X + (x >> 1)); }
static int8_t a_y(int16_t y) { return (int8_t)(OFS_Y + (y >> 1)); }

void hal_set_sprite(uint8_t id, int16_t x, int16_t y, uint8_t tile)
{
    (void)tile;
    if (id == SPR_P1)
        gfx_sprite_set(0, a_x(x), a_y(y), GFX_PAT_INVADER, COLOR_P1, true);   /* patron 0 = raqueta */
    else if (id == SPR_P2)
        gfx_sprite_set(1, a_x(x), a_y(y), GFX_PAT_INVADER, COLOR_P2, true);
    else if (id == SPR_BALL)
        gfx_sprite_set(2, a_x(x), a_y(y), GFX_PAT_SAUCER, COLOR_BALL, true);  /* patron 1 = pelota */
}

void hal_hide_sprite(uint8_t id)
{
    if (id == SPR_P1)        gfx_sprite_hide(0);
    else if (id == SPR_P2)   gfx_sprite_hide(1);
    else if (id == SPR_BALL) gfx_sprite_hide(2);
}

/* -------------------------------------------------------------- botones */
uint8_t hal_buttons(void)
{
#ifdef CSR_GAME_BUTTONS_BASE
    uint32_t n   = game_buttons_in_read();    /* activos en bajo: 0 = presionado */
    uint8_t  raw = 0;
    uint8_t  same;

    if (!(n & (1u << GAME_BUTTONS_UP)))     raw |= BTN_UP;
    if (!(n & (1u << GAME_BUTTONS_DOWN)))   raw |= BTN_DOWN;
    if (!(n & (1u << GAME_BUTTONS_LEFT)))   raw |= BTN_LEFT;
    if (!(n & (1u << GAME_BUTTONS_RIGHT)))  raw |= BTN_RIGHT;
    if (!(n & (1u << GAME_BUTTONS_A)))      raw |= BTN_A;
    if (!(n & (1u << GAME_BUTTONS_B)))      raw |= BTN_B;
    if (!(n & (1u << GAME_BUTTONS_START)))  raw |= BTN_START;
    if (!(n & (1u << GAME_BUTTONS_SELECT))) raw |= BTN_SELECT;

    /* Solo actualiza cada bit si coincide en 2 cuadros seguidos */
    same         = (uint8_t)~(raw ^ btn_prev_raw);
    btn_stable   = (uint8_t)((btn_stable & (uint8_t)~same) | (raw & same));
    btn_prev_raw = raw;
    return btn_stable;
#else
    return 0;
#endif
}

/* --------------------------------------------------------------- enlace */
void hal_link_send(uint8_t byte)
{
    uart_write((char)byte);
}

int hal_link_recv(void)
{
    if (!uart_read_nonblock())
        return -1;
    return (uint8_t)uart_read();
}

/* --------------------------------------------------------------- sonido */
void hal_tone(uint16_t hz);     /* (hal.h viejo no la declara) */
void hal_tone(uint16_t hz)
{
    (void)hz;   /* sin pin de audio identificado todavia (TC8002D) */
}

/* --------------------------------------------------------------- cuadro */
int hal_frame(void)
{
    if (gfx_get_fault()) goto video_error;
    if (mapa_cambio) {
        actualizar_hud();
        mapa_cambio = false;
    }
    gfx_commit(true);              /* publica y espera el VSync (~63 Hz) */
    if (!gfx_get_fault()) return 1;
video_error:
#ifdef HAL_DEBUG
    printf("\n[pong] error video=%lu status=0x%02lx\n",
           (unsigned long)gfx_get_fault(),
           (unsigned long)gfx_get_fault_status());
#endif
    return 0; /* main sale del bucle; no seguir jugando con la escena averiada */
}
