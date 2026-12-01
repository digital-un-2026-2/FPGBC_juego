/*
 * gb/gb.h - Reemplazo MINIMO de <gb/gb.h> de GBDK para compilar en el PC.
 *
 * Con "-Ipc" el compilador encuentra ESTE archivo en lugar del de GBDK, asi
 * main.c, mario.c y game.c compilan en Windows (w64devkit) sin cambios.
 * Solo esta lo que usan los juegos de este proyecto; si un juego nuevo usa
 * otra funcion de GBDK, el compilador avisara y se agrega aqui.
 *
 * Detras hay una "mini Game Boy" (gbshim.c): memoria de tiles, mapa de fondo
 * de 32x32, 40 sprites, scroll y paletas, dibujada con raylib.
 *
 * NO SE EMULA: el procesador, los registros de sonido (NRxx son variables
 * sueltas: en el PC los juegos corren en silencio), los limites de VRAM ni el
 * limite de 10 sprites por linea.
 */
#ifndef GBSHIM_GB_H
#define GBSHIM_GB_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Tipos de GBDK */
typedef uint8_t   UINT8;
typedef int8_t    INT8;
typedef uint16_t  UINT16;
typedef int16_t   INT16;
typedef uint32_t  UINT32;
typedef int32_t   INT32;
typedef uint8_t   UBYTE;
typedef int8_t    BYTE;
typedef uint16_t  UWORD;
typedef int16_t   WORD;
typedef uint8_t   BOOLEAN;

/* Botones (los mismos valores que GBDK) */
#define J_RIGHT   0x01U
#define J_LEFT    0x02U
#define J_UP      0x04U
#define J_DOWN    0x08U
#define J_A       0x10U
#define J_B       0x20U
#define J_SELECT  0x40U
#define J_START   0x80U

/* Paletas (0xE4 = colores 0,1,2,3 en orden, de claro a oscuro) */
extern uint8_t gb_BGP, gb_OBP0, gb_OBP1;
#define BGP_REG   gb_BGP
#define OBP0_REG  gb_OBP0
#define OBP1_REG  gb_OBP1

/* Registros de sonido: variables sueltas (no suena nada en el PC) */
extern uint8_t gb_nr[0x30];
#define NR10_REG  gb_nr[0x10]
#define NR11_REG  gb_nr[0x11]
#define NR12_REG  gb_nr[0x12]
#define NR13_REG  gb_nr[0x13]
#define NR14_REG  gb_nr[0x14]
#define NR21_REG  gb_nr[0x16]
#define NR22_REG  gb_nr[0x17]
#define NR23_REG  gb_nr[0x18]
#define NR24_REG  gb_nr[0x19]
#define NR30_REG  gb_nr[0x1A]
#define NR31_REG  gb_nr[0x1B]
#define NR32_REG  gb_nr[0x1C]
#define NR33_REG  gb_nr[0x1D]
#define NR34_REG  gb_nr[0x1E]
#define NR41_REG  gb_nr[0x20]
#define NR42_REG  gb_nr[0x21]
#define NR43_REG  gb_nr[0x22]
#define NR44_REG  gb_nr[0x23]
#define NR50_REG  gb_nr[0x24]
#define NR51_REG  gb_nr[0x25]
#define NR52_REG  gb_nr[0x26]

/* Pantalla */
extern uint8_t gb_lcd_on, gb_bg_on, gb_spr_on;
#define DISPLAY_ON    (gb_lcd_on = 1)
#define DISPLAY_OFF   (gb_lcd_on = 0)
#define SHOW_BKG      (gb_bg_on = 1)
#define HIDE_BKG      (gb_bg_on = 0)
#define SHOW_SPRITES  (gb_spr_on = 1)
#define HIDE_SPRITES  (gb_spr_on = 0)
#define SPRITES_8x8   ((void)0)

/* Funciones */
void    set_bkg_data(uint8_t first_tile, uint8_t nb_tiles, const uint8_t *data);
void    set_sprite_data(uint8_t first_tile, uint8_t nb_tiles, const uint8_t *data);
void    set_bkg_tiles(uint8_t x, uint8_t y, uint8_t w, uint8_t h, const uint8_t *tiles);
uint8_t set_bkg_tile_xy(uint8_t x, uint8_t y, uint8_t tile);
void    set_sprite_tile(uint8_t nb, uint8_t tile);
void    move_sprite(uint8_t nb, uint8_t x, uint8_t y);
void    hide_sprite(uint8_t nb);
void    move_bkg(uint8_t x, uint8_t y);

uint8_t joypad(void);
void    waitpad(uint8_t mask);
void    waitpadup(void);

void    vsync(void);          /* dibuja el cuadro y espera 1/60 s */
void    wait_vbl_done(void);  /* igual que vsync() */
void    delay(uint16_t ms);

#endif
