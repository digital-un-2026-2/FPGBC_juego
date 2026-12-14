/*
 * pruebas.h - Tipos compartidos entre el banco de pruebas y las dos consolas falsas.
 */
#ifndef PRUEBAS_H
#define PRUEBAS_H

#include <stdint.h>

#define HUD_COLS 15
#define HUD_FILAS 15
#define EEPROM_BYTES 256      /* ST24C04, bloque 0 (el que usa lib_unal) */
#define RX_MAX 8192

/* Copia de los enum privados de game.c. envoltura_juego.c verifica con
 * _Static_assert que sigan coincidiendo: si alguien cambia game.c, no compila. */
enum { E_TITLE, E_SERVE, E_PLAY, E_PAUSE, E_OVER, E_LINK_WAIT, E_LOST };
enum { R_CPU, R_LOCAL, R_MAESTRO, R_ESCLAVO };
enum { P_MODO, P_IA, P_1VS1, P_TOP3, P_LOCAL_P2, P_CONFIRM_USER, P_KEYBOARD };

/* Constantes de geometria de game.c (tambien verificadas) */
#define G_FIELD_TOP    24
#define G_FIELD_BOTTOM 136
#define G_PADDLE_H     32
#define G_BALL_S       8
#define G_WIN_SCORE    7
#define G_LINK_TIMEOUT 120

typedef struct Consola {
    uint8_t  botones;                    /* botones que "se estan pulsando" */
    char     hud[HUD_FILAS][HUD_COLS + 1];
    uint8_t  fondo;                      /* SCENE_BG_MENU o SCENE_BG_FIELD */
    struct { int16_t x, y; uint8_t tile, visible; } spr[16];
    uint32_t hud_fuera;                  /* letras que se salieron de la rejilla 15x15 */
    uint8_t  eeprom[EEPROM_BYTES];
    int      eeprom_falla;               /* 1 = el I2C no responde (lecturas y escrituras fallan) */
    uint32_t eeprom_escrituras;
    uint8_t  rx[RX_MAX];
    uint32_t rx_ini, rx_fin;
    int      cable;                      /* 1 = cable conectado al par */
    int      eco;                        /* 1 = lo que envia le vuelve (cable en lazo) */
    struct Consola *par;
    uint16_t tono;                       /* ultima frecuencia pedida a hal_tone */
    uint32_t tonos;                      /* cuantas notas (hz != 0) ha pedido */
} Consola;

typedef struct {
    uint8_t state, menu_pag, rol;
    int16_t p1_y, p2_y, ball_x, ball_y;
    int8_t  ball_vx, ball_vy;
    uint8_t score1, score2, hits;
    uint8_t user_count, active_user;
    char    nombres[3][8];
    uint32_t victorias[3];
    int8_t  vel_max_bola;
} EstadoJuego;

#endif
