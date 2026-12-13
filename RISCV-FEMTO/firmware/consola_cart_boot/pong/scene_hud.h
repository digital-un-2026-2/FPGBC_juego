#ifndef PONG_SCENE_HUD_H
#define PONG_SCENE_HUD_H

#include <stdint.h>

#define HUD_W 15u
#define HUD_H 15u

enum {
    SCENE_BG_MENU  = 0,
    SCENE_BG_FIELD = 1,
};

/* Escritura en la rejilla de texto 15x15 del HUD oficial de video_scene. */
void hal_scene_hud_clear(void);
void hal_scene_hud_clear_row(uint8_t row);
void hal_scene_hud_putc(uint8_t col, uint8_t row, char c);
void hal_scene_hud_puts(uint8_t col, uint8_t row, const char *s);

/* Cambia el fondo dinamico 24x24 RGB888 entre pantalla de menu y cancha. */
void hal_scene_bg_mode(uint8_t mode);

#endif
