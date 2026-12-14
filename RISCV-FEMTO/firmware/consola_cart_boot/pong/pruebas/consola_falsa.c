/*
 * consola_falsa.c - HAL de mentiras para correr el Pong final en el PC.
 *
 * Reemplaza a hal_scene.c (pantalla video_scene), uart_link.c (red),
 * hal_audio.c (sonido) y eeprom_i2c.c (I2C) por memoria del PC, para que la
 * prueba pueda pulsar botones, leer la rejilla HUD 15x15, revisar la EEPROM,
 * desconectar el cable o meter ruido en la linea.
 * Se compila dos veces (-DCONSOLA=a y -DCONSOLA=b): dos consolas independientes.
 */
#include <stdbool.h>
#include <string.h>
#include "pruebas.h"
#include "hal.h"
#include "scene_hud.h"
#include <lib_unal/eeprom_i2c.h>

Consola con;

/* ---------------- pantalla (hal.h + scene_hud.h) ---------------- */
void hal_init(void) {}
void hal_shutdown(void) {}
void hal_load_tiles(uint8_t first, uint8_t count, const uint8_t *data) { (void)first; (void)count; (void)data; }
void hal_set_bg(uint8_t tx, uint8_t ty, uint8_t tile) { (void)tx; (void)ty; (void)tile; }

void hal_set_sprite(uint8_t id, int16_t x, int16_t y, uint8_t tile)
{
    if (id >= 16u) return;
    con.spr[id].x = x; con.spr[id].y = y; con.spr[id].tile = tile; con.spr[id].visible = 1u;
}

void hal_hide_sprite(uint8_t id)
{
    if (id < 16u) con.spr[id].visible = 0u;
}

uint8_t hal_buttons(void) { return con.botones; }
int     hal_frame(void)   { return 1; }

/* Igual que hal_scene.c: lo que cae fuera de la rejilla se descarta,
 * pero aqui ademas se cuenta para detectar textos que se cortan. */
void hal_scene_hud_putc(uint8_t col, uint8_t row, char c)
{
    if (col >= HUD_COLS || row >= HUD_FILAS) { con.hud_fuera++; return; }
    con.hud[row][col] = c;
}

void hal_scene_hud_puts(uint8_t col, uint8_t row, const char *s)
{
    if (s == 0) return;
    while (*s != '\0') hal_scene_hud_putc(col++, row, *s++);
}

void hal_scene_hud_clear_row(uint8_t row)
{
    uint8_t c;
    if (row >= HUD_FILAS) { con.hud_fuera++; return; }
    for (c = 0u; c < HUD_COLS; c++) con.hud[row][c] = ' ';
    con.hud[row][HUD_COLS] = '\0';
}

void hal_scene_hud_clear(void)
{
    uint8_t r;
    for (r = 0u; r < HUD_FILAS; r++) hal_scene_hud_clear_row(r);
}

void hal_scene_bg_mode(uint8_t mode) { con.fondo = mode; }

/* ---------------- sonido ---------------- */
void hal_tone(uint16_t hz)
{
    if (hz != 0u && hz != con.tono) con.tonos++;
    con.tono = hz;
}

/* ---------------- cable de enlace (FPGBC_red) ---------------- */
static void meter(Consola *k, uint8_t b)
{
    if (k->rx_fin - k->rx_ini < RX_MAX) k->rx[k->rx_fin++ % RX_MAX] = b;
}

void hal_link_send(uint8_t b)
{
    if (con.eco)                        meter(&con, b);
    else if (con.cable && con.par)      meter(con.par, b);
}

int hal_link_recv(void)
{
    if (con.rx_ini == con.rx_fin) return -1;
    return con.rx[con.rx_ini++ % RX_MAX];
}

/* ---------------- EEPROM ST24C04 por I2C (lib_unal/eeprom_i2c.c) ---------------- */
bool eeprom_i2c_write_byte(uint8_t addr, uint8_t data)
{
    if (con.eeprom_falla) return false;
    con.eeprom[addr] = data;
    con.eeprom_escrituras++;
    return true;
}

bool eeprom_i2c_read_byte(uint8_t addr, uint8_t *out)
{
    if (con.eeprom_falla || out == 0) return false;
    *out = con.eeprom[addr];
    return true;
}
