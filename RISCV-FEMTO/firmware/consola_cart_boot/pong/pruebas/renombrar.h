/*
 * renombrar.h - Permite tener DOS consolas en el mismo programa de prueba.
 *
 * Se incluye a la fuerza (-include renombrar.h) al compilar game.c, link.c,
 * sound.c, la EEPROM de lib_unal y consola_falsa.c, con -DCONSOLA=a o -DCONSOLA=b.
 * Asi cada consola tiene sus propias variables y funciones (a_game_update,
 * b_game_update, a_hal_link_send, ...) y se pueden conectar con un "cable" falso.
 * No se modifica ningun archivo del juego.
 */
#ifndef RENOMBRAR_H
#define RENOMBRAR_H

#ifndef CONSOLA
#error "Compile con -DCONSOLA=a o -DCONSOLA=b"
#endif

#define REN_CAT(x, y)  x##y
#define REN_XCAT(x, y) REN_CAT(x, y)

/* juego */
#define game_init               REN_XCAT(CONSOLA, _game_init)
#define game_update             REN_XCAT(CONSOLA, _game_update)
/* HAL (hal.h y scene_hud.h) */
#define hal_init                REN_XCAT(CONSOLA, _hal_init)
#define hal_shutdown            REN_XCAT(CONSOLA, _hal_shutdown)
#define hal_load_tiles          REN_XCAT(CONSOLA, _hal_load_tiles)
#define hal_set_bg              REN_XCAT(CONSOLA, _hal_set_bg)
#define hal_set_sprite          REN_XCAT(CONSOLA, _hal_set_sprite)
#define hal_hide_sprite         REN_XCAT(CONSOLA, _hal_hide_sprite)
#define hal_buttons             REN_XCAT(CONSOLA, _hal_buttons)
#define hal_link_send           REN_XCAT(CONSOLA, _hal_link_send)
#define hal_link_recv           REN_XCAT(CONSOLA, _hal_link_recv)
#define hal_tone                REN_XCAT(CONSOLA, _hal_tone)
#define hal_frame               REN_XCAT(CONSOLA, _hal_frame)
#define hal_scene_hud_clear     REN_XCAT(CONSOLA, _hal_scene_hud_clear)
#define hal_scene_hud_clear_row REN_XCAT(CONSOLA, _hal_scene_hud_clear_row)
#define hal_scene_hud_putc      REN_XCAT(CONSOLA, _hal_scene_hud_putc)
#define hal_scene_hud_puts      REN_XCAT(CONSOLA, _hal_scene_hud_puts)
#define hal_scene_bg_mode       REN_XCAT(CONSOLA, _hal_scene_bg_mode)
/* protocolo de enlace (link.c) */
#define link_reset              REN_XCAT(CONSOLA, _link_reset)
#define link_send               REN_XCAT(CONSOLA, _link_send)
#define link_poll               REN_XCAT(CONSOLA, _link_poll)
/* sonido (sound.c) */
#define sound_init              REN_XCAT(CONSOLA, _sound_init)
#define sound_play              REN_XCAT(CONSOLA, _sound_play)
#define sound_update            REN_XCAT(CONSOLA, _sound_update)
/* EEPROM oficial (lib_unal) */
#define perfil_init             REN_XCAT(CONSOLA, _perfil_init)
#define perfil_reset            REN_XCAT(CONSOLA, _perfil_reset)
#define perfil_cargar           REN_XCAT(CONSOLA, _perfil_cargar)
#define perfil_guardar_nombre   REN_XCAT(CONSOLA, _perfil_guardar_nombre)
#define perfil_sumar_victoria   REN_XCAT(CONSOLA, _perfil_sumar_victoria)
#define scores_init             REN_XCAT(CONSOLA, _scores_init)
#define scores_reset            REN_XCAT(CONSOLA, _scores_reset)
#define scores_cargar_top       REN_XCAT(CONSOLA, _scores_cargar_top)
#define scores_registrar        REN_XCAT(CONSOLA, _scores_registrar)
#define eeprom_i2c_write_byte   REN_XCAT(CONSOLA, _eeprom_i2c_write_byte)
#define eeprom_i2c_read_byte    REN_XCAT(CONSOLA, _eeprom_i2c_read_byte)
/* ganchos de prueba (envoltura_juego.c y consola_falsa.c) */
#define juego_reiniciar_prueba  REN_XCAT(CONSOLA, _juego_reiniciar_prueba)
#define juego_leer              REN_XCAT(CONSOLA, _juego_leer)
#define juego_poner_bola        REN_XCAT(CONSOLA, _juego_poner_bola)
#define juego_poner_marcador    REN_XCAT(CONSOLA, _juego_poner_marcador)
#define con                     REN_XCAT(CONSOLA, _con)

#endif
