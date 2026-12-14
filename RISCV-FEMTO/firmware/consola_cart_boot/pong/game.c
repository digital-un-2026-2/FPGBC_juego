/*
 * game.c - Pong integrado para el SoC oficial FPGBC_digital_UN (--video scene).
 *
 * Implementa el diseno grafico completo multi-fila del equipo de juego sobre la
 * rejilla HUD 15x15 y fondo RGB888 de nuestro motor oficial soc/FPGBC_pantalla:
 *   - Titulo completo: P O N G / FPGBC / CONTRA IA / 1 VS 1 / TOP 3 +
 *     barra USUARIO / SCORE (>NOMBRE WINS:N) navegable con IZQ/DER
 *   - Teclado en pantalla 6x6 (A-Z, 0-9, BORRAR, OK) y confirmacion
 *   - Selector de rival en 1 VS 1 LOCAL y pantalla TOP 3
 *   - Marcador superior de 2 filas (nombres / TU + puntajes) sobre la cancha
 *   - EEPROM ST24C04 oficial via lib_unal (eeprom_perfil.h + eeprom_scores.h)
 *   - Red 1 VS 1 oficial via soc/FPGBC_red (Link32Host + uart_link.c)
 *   - Sonido oficial via soc/FPGBC_sonido (AudioAPU + hal_audio.c)
 */
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#include <generated/mem.h>
#ifdef EEPROM_I2C_BASE
#include <lib_unal/eeprom_perfil.h>
#include <lib_unal/eeprom_scores.h>
#endif

#include "game.h"
#include "hal.h"
#include "tiles.h"
#include "link.h"
#include "sound.h"
#include "scene_hud.h"

#ifndef USE_SOUND
#define sound_init()     ((void)0)
#define sound_update()   ((void)0)
#define sound_play(id)   ((void)(id))
#endif

#ifndef MAX_PERFIL_SLOTS
#define MAX_PERFIL_SLOTS 3
#endif
#ifndef MAX_SCORES
#define MAX_SCORES 3
#endif
#ifndef EEPROM_SCORES_MAX_NAME_LEN
#define EEPROM_SCORES_MAX_NAME_LEN 7
#endif

/* Geometria logica de Pong (hal_scene.c la escala y centra en 120x120) */
#define FIELD_TOP      24
#define FIELD_BOTTOM   (SCREEN_H - 8)
#define PADDLE_W       8
#define PADDLE_H       32
#define BALL_S         8
#define P1_X           8
#define P2_X           (SCREEN_W - 8 - PADDLE_W)

/* Reglas */
#define WIN_SCORE      7
#define PLAYER_SPEED   2
#define LINK_TIMEOUT   120

/* Efectos visuales */
#define SHAKE_FRAMES   6
#define BLINK_FRAMES   24

/* IDs de sprites */
#define SPR_P1         0
#define SPR_P2         4
#define SPR_BALL       8

/* Columnas del marcador en la fila 1 de la rejilla 15x15 */
#define SCORE1_COL     4u
#define SCORE2_COL     10u

enum { ST_TITLE, ST_SERVE, ST_PLAY, ST_PAUSE, ST_OVER, ST_LINK_WAIT, ST_LOST };

enum {
    ROL_CPU,
    ROL_LOCAL,
    ROL_MAESTRO,
    ROL_ESCLAVO
};

#define BTN_J2_UP    BTN_A
#define BTN_J2_DOWN  BTN_B

/* ------------------------------------------------------------------ */
/* Dificultad                                                          */
/* ------------------------------------------------------------------ */
enum { DIF_FACIL, DIF_NORMAL, DIF_DIFICIL, DIF_COUNT };

struct Dificultad {
    uint8_t vel_cpu;
    uint8_t vel_perdiendo;
    uint8_t apunta;
    uint8_t salta_cuadros;
    int8_t  vel_max_bola;
};

static const struct Dificultad dificultades[DIF_COUNT] = {
    { 1, 1, 0, 1, 3 },
    { 1, 2, 1, 0, 4 },
    { 2, 3, 1, 0, 5 },
};

/* Paginas de menu */
enum {
    PAG_MODO,
    PAG_IA,
    PAG_1VS1,
    PAG_TOP3,
    PAG_LOCAL_P2,
    PAG_CONFIRM_USER,
    PAG_KEYBOARD,
    PAG_PERFILES,
    PAG_PERFIL_ACT,
    PAG_CONFIRM_DEL
};
enum { MODO_IA, MODO_1VS1, MODO_TOP3, MODO_PERFILES, MODO_COUNT };
enum { ENL_LOCAL, ENL_CABLE, ENL_COUNT };

static const char *const nombres_modo[MODO_COUNT] = { "CONTRA IA", "1 VS 1", "TOP 3", "PERFILES" };
static const char *const nombres_dif[DIF_COUNT]   = { "FACIL", "NORMAL", "DIFICIL" };
static const char *const nombres_enl[ENL_COUNT]   = { "LOCAL", "CABLE" };

#define USER_BAR_ROW    10u
#define PF_OPT_ADD      0xFEu
#define PF_OPT_CLR_TOP3 0xFFu
#define DEL_TARGET_TOP3 0xFFu
#define KB_MODE_ADD     0u
#define KB_MODE_EDIT    1u

/* Teclado en pantalla 6x6 (A-Z, 0-9) que cabe limpio en 15 columnas */
static const char kb_chars[6][6] = {
    { 'A', 'B', 'C', 'D', 'E', 'F' },
    { 'G', 'H', 'I', 'J', 'K', 'L' },
    { 'M', 'N', 'O', 'P', 'Q', 'R' },
    { 'S', 'T', 'U', 'V', 'W', 'X' },
    { 'Y', 'Z', '0', '1', '2', '3' },
    { '4', '5', '6', '7', '8', '9' }
};

/* ------------------------------------------------------------------ */
/* Perfiles y Top 3 (lib_unal EEPROM ST24C04)                          */
/* ------------------------------------------------------------------ */
typedef struct {
    char     nombre[EEPROM_SCORES_MAX_NAME_LEN + 1];
    uint32_t victorias;
    uint8_t  slot_eeprom;
} UsuarioPong;

typedef struct {
    char     nombre[EEPROM_SCORES_MAX_NAME_LEN + 1];
    uint32_t score;
} TopEntryPong;

static UsuarioPong  g_users[MAX_PERFIL_SLOTS];
static uint8_t      g_user_count;
static uint8_t      g_active_user;
static TopEntryPong g_top3[MAX_SCORES];
static uint8_t      match_recorded;

static uint8_t user_cursor;
static uint8_t confirm_sel;
static uint8_t kb_row, kb_col;
static char    kb_buf[EEPROM_SCORES_MAX_NAME_LEN + 1];
static uint8_t kb_len;
static uint8_t kb_mode;
static uint8_t kb_ret_pag;

static uint8_t pf_list[MAX_PERFIL_SLOTS + 2];
static uint8_t pf_count, pf_sel;
static uint8_t pf_edit_user, pf_act_sel, pf_act_ret_pag;
static uint8_t del_target, del_sel;

#define P2_OPT_GUEST 0xFEu
#define P2_OPT_ADD   0xFFu
static uint8_t local_p2_user;
static uint8_t p2_list[MAX_PERFIL_SLOTS + 1];
static uint8_t p2_count, p2_sel;

/* ------------------------------------------------------------------ */
/* Estado del juego                                                    */
/* ------------------------------------------------------------------ */
static int16_t p1_y, p2_y;
static int16_t ball_x, ball_y;
static int8_t  ball_vx, ball_vy;
static int8_t  serve_dir;
static uint8_t score1, score2;
static uint8_t state, hits;
static uint8_t frame_count, prev_btn;

static uint8_t menu_pag;
static uint8_t modo_sel, dif_sel, enl_sel;
static const struct Dificultad *dif;

static uint8_t p1_shake, p2_shake;
static uint8_t ball_blink;

/* 1 VS 1 */
static uint8_t  rol;
static uint16_t azar = 0xACE1;
static uint16_t mi_id;
static uint8_t  remoto_btn, remoto_prev;
static uint8_t  sin_datos;
static uint8_t  seq_tx;
static uint8_t  evento_snd;

/* ------------------------------------------------------------------ */
/* Persistencia EEPROM (lib_unal: eeprom_perfil + eeprom_scores)       */
/* ------------------------------------------------------------------ */
static void copy_name_7(char dst[EEPROM_SCORES_MAX_NAME_LEN + 1], const char *src)
{
    uint8_t i;
    for (i = 0u; i < EEPROM_SCORES_MAX_NAME_LEN && src[i] != '\0'; i++)
        dst[i] = src[i];
    dst[i] = '\0';
}

static bool is_empty_profile_name(const char *s)
{
    return (s[0] == '\0') || (strcmp(s, "---") == 0);
}

static void eeprom_load_top3_ram(void)
{
    uint8_t i;
    for (i = 0u; i < MAX_SCORES; i++) {
        copy_name_7(g_top3[i].nombre, "---");
        g_top3[i].score = 0u;
    }
#ifdef EEPROM_I2C_BASE
    {
        HighScore top[MAX_SCORES];
        if (scores_cargar_top(top)) {
            for (i = 0u; i < MAX_SCORES; i++) {
                copy_name_7(g_top3[i].nombre, top[i].nombre);
                g_top3[i].score = top[i].score;
            }
        }
    }
#endif
}

static void eeprom_load_all(void)
{
    g_user_count  = 0u;
    g_active_user = 0u;

#ifdef EEPROM_I2C_BASE
    if (perfil_init()) {
        uint8_t s;
        for (s = 0u; s < MAX_PERFIL_SLOTS; s++) {
            PerfilJugador p;
            if (perfil_cargar(s, &p) && !is_empty_profile_name(p.nombre)) {
                copy_name_7(g_users[g_user_count].nombre, p.nombre);
                g_users[g_user_count].victorias   = p.victorias;
                g_users[g_user_count].slot_eeprom = s;
                g_user_count++;
            }
        }
    }
    (void)scores_init();
#endif

    if (g_user_count == 0u) {
        copy_name_7(g_users[0].nombre, "JUG1");
        g_users[0].victorias   = 0u;
        g_users[0].slot_eeprom = 0u;
        g_user_count           = 1u;
#ifdef EEPROM_I2C_BASE
        (void)perfil_guardar_nombre(0u, g_users[0].nombre, true);
#endif
    }

    eeprom_load_top3_ram();
}

static uint8_t find_free_eeprom_slot(void)
{
    uint8_t s, i;
    for (s = 0u; s < MAX_PERFIL_SLOTS; s++) {
        bool used = false;
        for (i = 0u; i < g_user_count; i++) {
            if (g_users[i].slot_eeprom == s) {
                used = true;
                break;
            }
        }
        if (!used)
            return s;
    }
    return 0u;
}

static void eeprom_add_user(const char *name)
{
    uint8_t slot, idx;

    if (name == 0 || name[0] == '\0')
        return;

    for (idx = 0u; idx < g_user_count; idx++) {
        if (strcmp(g_users[idx].nombre, name) == 0) {
            g_active_user = idx;
            return;
        }
    }

    if (g_user_count < MAX_PERFIL_SLOTS) {
        slot = find_free_eeprom_slot();
        idx  = g_user_count++;
        g_users[idx].slot_eeprom = slot;
    } else {
        idx  = g_active_user;
        slot = g_users[idx].slot_eeprom;
    }

    copy_name_7(g_users[idx].nombre, name);
    g_users[idx].victorias = 0u;
    g_active_user          = idx;

#ifdef EEPROM_I2C_BASE
    (void)perfil_guardar_nombre(slot, g_users[idx].nombre, true);
#endif
}

static bool eeprom_rename_user(uint8_t idx, const char *name)
{
    char    norm[EEPROM_SCORES_MAX_NAME_LEN + 1];
    uint8_t j;

    if (idx >= g_user_count || name == 0 || name[0] == '\0')
        return false;

    copy_name_7(norm, name);
    for (j = 0u; j < g_user_count; j++) {
        if (j != idx && strcmp(g_users[j].nombre, norm) == 0)
            return false;
    }

    copy_name_7(g_users[idx].nombre, norm);
#ifdef EEPROM_I2C_BASE
    (void)perfil_guardar_nombre(g_users[idx].slot_eeprom, g_users[idx].nombre, false);
#endif
    return true;
}

static void eeprom_delete_user(uint8_t idx)
{
    uint8_t i, slot;

    if (idx >= g_user_count)
        return;

    slot = g_users[idx].slot_eeprom;
#ifdef EEPROM_I2C_BASE
    (void)perfil_reset(slot);
#else
    (void)slot;
#endif

    for (i = idx; i + 1u < g_user_count; i++)
        g_users[i] = g_users[i + 1u];
    g_user_count--;

    if (g_user_count == 0u) {
        copy_name_7(g_users[0].nombre, "JUG1");
        g_users[0].victorias   = 0u;
        g_users[0].slot_eeprom = 0u;
        g_user_count           = 1u;
        g_active_user          = 0u;
#ifdef EEPROM_I2C_BASE
        (void)perfil_guardar_nombre(0u, g_users[0].nombre, true);
#endif
    } else if (g_active_user == idx) {
        g_active_user = 0u;
    } else if (g_active_user > idx) {
        g_active_user--;
    }

    if (g_active_user >= g_user_count)
        g_active_user = 0u;
    local_p2_user = P2_OPT_GUEST;
}

static void eeprom_reset_top3(void)
{
#ifdef EEPROM_I2C_BASE
    (void)scores_reset();
#endif
    eeprom_load_top3_ram();
}

static void eeprom_on_match_over(void)
{
    uint8_t win_user = 0xFFu;

    if (match_recorded)
        return;
    if (score1 < WIN_SCORE && score2 < WIN_SCORE)
        return;
    match_recorded = 1u;

    if (rol == ROL_CPU || rol == ROL_MAESTRO) {
        if (score1 >= WIN_SCORE && score1 > score2)
            win_user = g_active_user;
    } else if (rol == ROL_ESCLAVO) {
        if (score2 >= WIN_SCORE && score2 > score1)
            win_user = g_active_user;
    } else if (rol == ROL_LOCAL) {
        if (score1 >= WIN_SCORE && score1 > score2)
            win_user = g_active_user;
        else if (score2 >= WIN_SCORE && score2 > score1 && local_p2_user < g_user_count)
            win_user = local_p2_user;
    }

    if (win_user < g_user_count) {
        g_users[win_user].victorias++;
#ifdef EEPROM_I2C_BASE
        (void)perfil_sumar_victoria(g_users[win_user].slot_eeprom);
        (void)scores_registrar(g_users[win_user].nombre, g_users[win_user].victorias);
        eeprom_load_top3_ram();
#endif
    }
}

static const char *active_user_name(void)
{
    return g_users[g_active_user].nombre;
}

static uint32_t active_user_wins(void)
{
    return g_users[g_active_user].victorias;
}

static const char *local_p2_name(void)
{
    if (local_p2_user < g_user_count)
        return g_users[local_p2_user].nombre;
    return "INVITADO";
}

/* ------------------------------------------------------------------ */
/* Sonido                                                              */
/* ------------------------------------------------------------------ */
static void play(uint8_t id)
{
    sound_play(id);
    evento_snd = (uint8_t)(id + 1u);
}

static uint8_t snd_para_esclavo(uint8_t id)
{
    switch (id) {
    case SND_POINT_WIN:  return SND_POINT_LOSE;
    case SND_POINT_LOSE: return SND_POINT_WIN;
    case SND_WIN:        return SND_LOSE;
    case SND_LOSE:       return SND_WIN;
    default:             return id;
    }
}

/* ------------------------------------------------------------------ */
/* Dibujo en la rejilla HUD 15x15                                      */
/* ------------------------------------------------------------------ */
static void draw_centered(uint8_t row, const char *s)
{
    uint8_t len = 0u, col;
    while (s[len] != '\0' && len < HUD_W) len++;
    col = (uint8_t)((HUD_W - len) >> 1);
    hal_scene_hud_puts(col, row, s);
}

/* Formato compacto de 15 cols: ">NOMBRE  WINS:N" (o sin flecha) */
static void draw_user_wins_row(uint8_t row, const char *uname, uint32_t wins, char prefix)
{
    char     num[4];
    uint8_t  i, nlen = 0u, wcol;
    uint32_t w = wins;
    uint8_t  d2 = 0u, d1 = 0u;

    hal_scene_hud_clear_row(row);
    hal_scene_hud_putc(0u, row, prefix);

    for (i = 0u; i < 7u && uname[i] != '\0'; i++)
        hal_scene_hud_putc((uint8_t)(1u + i), row, uname[i]);

    if (w > 999u) w = 999u;
    while (w >= 100u) { w -= 100u; d2++; }
    while (w >= 10u)  { w -= 10u;  d1++; }
    if (d2 > 0u) {
        num[nlen++] = (char)('0' + d2);
        num[nlen++] = (char)('0' + d1);
    } else if (d1 > 0u) {
        num[nlen++] = (char)('0' + d1);
    }
    num[nlen++] = (char)('0' + w);
    num[nlen]   = '\0';

    /* "WINS:" + 1..2 digitos alineados al borde derecho. Con 3 digitos (100+)
     * se abrevia a "W:" para que flecha + nombre de 7 + numero quepan en 15
     * columnas (antes 100 se veia como "WINS:10"; prueba L6). */
    {
        const char *etq  = (nlen > 2u) ? "W:" : "WINS:";
        uint8_t     elen = (nlen > 2u) ? 2u : 5u;
        wcol = (uint8_t)(HUD_W - (elen + nlen));
        if (wcol < 8u) wcol = 8u;
        hal_scene_hud_puts(wcol, row, etq);
        hal_scene_hud_puts((uint8_t)(wcol + elen), row, num);
    }
}

static void draw_profile_line(uint8_t row)
{
    draw_user_wins_row(row, active_user_name(), active_user_wins(), '>');
}

static void draw_user_bar(uint8_t row)
{
    if (user_cursor < g_user_count) {
        draw_profile_line(row);
    } else {
        hal_scene_hud_clear_row(row);
        hal_scene_hud_puts(0u, row, ">AGREGAR USR");
    }
}

static void hide_all_sprites(void)
{
    hal_hide_sprite(SPR_P1);
    hal_hide_sprite(SPR_P2);
    hal_hide_sprite(SPR_BALL);
}

static void draw_sprites(void)
{
    int16_t x1 = (p1_shake & 2u) ? (P1_X - 1) : P1_X;
    int16_t x2 = (p2_shake & 2u) ? (P2_X + 1) : P2_X;

    hal_set_sprite(SPR_P1, x1, p1_y, TILE_SOLID);
    hal_set_sprite(SPR_P2, x2, p2_y, TILE_SOLID);

    if (state == ST_OVER || (ball_blink & 4u))
        hal_hide_sprite(SPR_BALL);
    else
        hal_set_sprite(SPR_BALL, ball_x, ball_y, TILE_BALL);
}

/* Marcador superior (filas 0 y 1, por encima de la cancha) */
static void draw_hud(void)
{
    hal_scene_hud_clear_row(0u);
    hal_scene_hud_clear_row(1u);

    if (rol == ROL_MAESTRO) {
        hal_scene_hud_puts(SCORE1_COL, 0u, "TU");
        hal_scene_hud_puts(SCORE2_COL, 0u, "P2");
    } else if (rol == ROL_ESCLAVO) {
        hal_scene_hud_puts(SCORE1_COL, 0u, "P1");
        hal_scene_hud_puts(SCORE2_COL, 0u, "TU");
    } else if (rol == ROL_LOCAL) {
        const char *p2 = local_p2_name();
        uint8_t p2len = 0u;
        hal_scene_hud_puts(0u, 0u, active_user_name());
        /* hasta 8 letras: "INVITADO" se cortaba en "INVITAD" (prueba N9) */
        while (p2len < 8u && p2[p2len] != '\0') p2len++;
        hal_scene_hud_puts((uint8_t)(HUD_W - p2len), 0u, p2);
    } else {
        hal_scene_hud_puts(0u, 0u, active_user_name());
        hal_scene_hud_puts(HUD_W - 3u, 0u, "CPU");
    }

    hal_scene_hud_putc(SCORE1_COL, 1u, (char)('0' + score1));
    hal_scene_hud_putc(7u,         1u, '-');
    hal_scene_hud_putc(SCORE2_COL, 1u, (char)('0' + score2));
}

/* ------------------------------------------------------------------ */
/* Pantallas de menu (15x15 multi-fila)                                */
/* ------------------------------------------------------------------ */
static uint8_t menu_count(void)
{
    if (menu_pag == PAG_IA)   return DIF_COUNT;
    if (menu_pag == PAG_1VS1) return ENL_COUNT;
    return MODO_COUNT;
}

static uint8_t *menu_sel(void)
{
    if (menu_pag == PAG_IA)   return &dif_sel;
    if (menu_pag == PAG_1VS1) return &enl_sel;
    return &modo_sel;
}

static const char *menu_name(uint8_t i)
{
    if (menu_pag == PAG_IA)   return nombres_dif[i];
    if (menu_pag == PAG_1VS1) return nombres_enl[i];
    return nombres_modo[i];
}

static uint8_t menu_row0(void)
{
    return (menu_pag == PAG_MODO) ? 4u : 6u;
}

static uint8_t menu_row_step(void)
{
    return (menu_pag == PAG_MODO) ? 1u : 2u;
}

static uint8_t menu_opt_col(const char *s)
{
    uint8_t len = 0u;
    while (s[len] != '\0' && len < HUD_W) len++;
    return (len + 2u < HUD_W) ? (uint8_t)((HUD_W - len) >> 1) : 2u;
}

static void draw_menu_cursor(void)
{
    uint8_t i, row = menu_row0(), step = menu_row_step();
    uint8_t n = menu_count(), sel = *menu_sel();

    for (i = 0u; i < n; i++) {
        uint8_t col = menu_opt_col(menu_name(i));
        uint8_t cx  = (col >= 2u) ? (uint8_t)(col - 2u) : 0u;
        hal_scene_hud_putc(cx, row, (i == sel) ? '>' : ' ');
        row = (uint8_t)(row + step);
    }
}

static void show_menu_page(uint8_t pag)
{
    uint8_t i, row, step, n;

    menu_pag = pag;
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();

    draw_centered(1u, "P O N G");
    draw_centered(2u, "FPGBC");

    row  = menu_row0();
    step = menu_row_step();
    n    = menu_count();
    for (i = 0u; i < n; i++) {
        const char *opt = menu_name(i);
        hal_scene_hud_puts(menu_opt_col(opt), row, opt);
        row = (uint8_t)(row + step);
    }

    if (pag == PAG_MODO) {
        user_cursor = g_active_user;
        hal_scene_hud_puts(0u, 9u, "USUARIO");
        hal_scene_hud_puts(10u, 9u, "SCORE");
        draw_user_bar(USER_BAR_ROW);
        draw_centered(11u, "IZQ/DER:PERFIL");
        draw_centered(12u, "START:OK A:EDIT");
    } else {
        draw_centered(4u, (pag == PAG_IA) ? "CONTRA LA IA" : "1 VS 1");
        draw_centered(11u, "START JUGAR");
        draw_centered(12u, "SELECT VOLVER");
    }
    draw_menu_cursor();
}

static void show_top3_page(void)
{
    uint8_t i;
    menu_pag = PAG_TOP3;
    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();
    eeprom_load_top3_ram();

    draw_centered(1u, "TOP 3 PUNTAJES");
    for (i = 0u; i < MAX_SCORES; i++) {
        uint8_t row = (uint8_t)(4u + (i << 1));
        draw_user_wins_row(row, g_top3[i].nombre, g_top3[i].score, (char)('1' + i));
    }
    draw_centered(12u, "SELECT VOLVER");
}

static void draw_perfiles_cursor(void)
{
    uint8_t i;
    for (i = 0u; i < pf_count; i++)
        hal_scene_hud_putc(0u, (uint8_t)(3u + (i << 1)), (i == pf_sel) ? '>' : ' ');
}

static void show_perfiles_page(void)
{
    uint8_t i;

    menu_pag = PAG_PERFILES;
    pf_count = 0u;
    for (i = 0u; i < g_user_count; i++)
        pf_list[pf_count++] = i;
    if (g_user_count < MAX_PERFIL_SLOTS)
        pf_list[pf_count++] = PF_OPT_ADD;
    pf_list[pf_count++] = PF_OPT_CLR_TOP3;

    if (pf_sel >= pf_count)
        pf_sel = 0u;

    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();

    draw_centered(1u, "PERFILES");
    for (i = 0u; i < pf_count; i++) {
        uint8_t row = (uint8_t)(3u + (i << 1));
        uint8_t opt = pf_list[i];
        if (opt < g_user_count)
            draw_user_wins_row(row, g_users[opt].nombre, g_users[opt].victorias, ' ');
        else if (opt == PF_OPT_ADD)
            hal_scene_hud_puts(1u, row, "+AGREGAR USR");
        else
            hal_scene_hud_puts(1u, row, "BORRAR TOP 3");
    }
    draw_centered(11u, "START:ELEGIR");
    draw_centered(12u, "SELECT:VOLVER");
    draw_perfiles_cursor();
}

static void draw_perfil_act_cursor(void)
{
    hal_scene_hud_putc(1u, 4u, (pf_act_sel == 0u) ? '>' : ' ');
    hal_scene_hud_putc(1u, 6u, (pf_act_sel == 1u) ? '>' : ' ');
    hal_scene_hud_putc(1u, 8u, (pf_act_sel == 2u) ? '>' : ' ');
}

static void show_perfil_act_page(uint8_t user_idx, uint8_t ret_pag)
{
    if (user_idx >= g_user_count) {
        show_perfiles_page();
        return;
    }
    menu_pag       = PAG_PERFIL_ACT;
    pf_edit_user   = user_idx;
    pf_act_sel     = 0u;
    pf_act_ret_pag = ret_pag;

    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();

    draw_centered(1u, "EDITAR PERFIL");
    draw_user_wins_row(2u, g_users[user_idx].nombre, g_users[user_idx].victorias, ' ');
    hal_scene_hud_puts(3u, 4u, "USAR PERFIL");
    hal_scene_hud_puts(3u, 6u, "RENOMBRAR");
    hal_scene_hud_puts(3u, 8u, "BORRAR");
    draw_centered(11u, "START:ELEGIR");
    draw_centered(12u, "SELECT:VOLVER");
    draw_perfil_act_cursor();
}

static void draw_confirm_del_cursor(void)
{
    hal_scene_hud_putc(4u, 7u, (del_sel == 0u) ? '>' : ' ');
    hal_scene_hud_putc(4u, 9u, (del_sel == 1u) ? '>' : ' ');
}

static void show_confirm_del(uint8_t target)
{
    menu_pag   = PAG_CONFIRM_DEL;
    del_target = target;
    del_sel    = 1u; /* Por seguridad, cursor inicia en NO */

    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();

    if (target == DEL_TARGET_TOP3) {
        draw_centered(2u, "BORRAR TOP 3?");
        draw_centered(4u, "TODOS PUNTAJES");
    } else {
        draw_centered(2u, "BORRAR PERFIL?");
        draw_centered(4u, (target < g_user_count) ? g_users[target].nombre : "---");
    }
    hal_scene_hud_puts(6u, 7u, "SI");
    hal_scene_hud_puts(6u, 9u, "NO");
    draw_centered(11u, "START CONFIRMA");
    draw_centered(12u, "SELECT VOLVER");
    draw_confirm_del_cursor();
}

static void draw_local_p2_cursor(void)
{
    uint8_t i;
    for (i = 0u; i < p2_count; i++)
        hal_scene_hud_putc(0u, (uint8_t)(6u + (i << 1)), (i == p2_sel) ? '>' : ' ');
}

static void show_local_p2_select(void)
{
    uint8_t u, i;

    menu_pag = PAG_LOCAL_P2;
    p2_count = 0u;
    p2_sel   = 0u;
    for (u = 0u; u < g_user_count; u++) {
        if (u != g_active_user)
            p2_list[p2_count++] = u;
    }
    if (p2_count == 0u)
        p2_list[p2_count++] = P2_OPT_GUEST;
    if (g_user_count < MAX_PERFIL_SLOTS && p2_count < 3u)
        p2_list[p2_count++] = P2_OPT_ADD;

    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();

    draw_centered(1u, "1 VS 1 LOCAL");
    hal_scene_hud_puts(0u, 2u, "J1:");
    hal_scene_hud_puts(3u, 2u, active_user_name());
    hal_scene_hud_puts(0u, 4u, "ELEGIR RIVAL:");

    for (i = 0u; i < p2_count; i++) {
        uint8_t row = (uint8_t)(6u + (i << 1));
        uint8_t opt = p2_list[i];
        if (opt < g_user_count)
            draw_user_wins_row(row, g_users[opt].nombre, g_users[opt].victorias, ' ');
        else if (opt == P2_OPT_GUEST)
            hal_scene_hud_puts(1u, row, "INVITADO");
        else
            hal_scene_hud_puts(1u, row, "AGREGAR USR");
    }
    draw_centered(11u, "START JUGAR");
    draw_centered(12u, "SELECT VOLVER");
    draw_local_p2_cursor();
}

static void draw_confirm_cursor(void)
{
    hal_scene_hud_putc(4u, 7u, (confirm_sel == 0u) ? '>' : ' ');
    hal_scene_hud_putc(4u, 9u, (confirm_sel == 1u) ? '>' : ' ');
}

static void show_confirm_user(void)
{
    menu_pag    = PAG_CONFIRM_USER;
    confirm_sel = 0u;
    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();

    draw_centered(2u, "AGREGAR NUEVO");
    draw_centered(4u, "USUARIO");
    hal_scene_hud_puts(6u, 7u, "SI");
    hal_scene_hud_puts(6u, 9u, "NO");
    draw_centered(11u, "START CONFIRMA");
    draw_centered(12u, "SELECT VOLVER");
    draw_confirm_cursor();
}

static void draw_kb_preview(void)
{
    uint8_t c;
    for (c = 4u; c < HUD_W; c++)
        hal_scene_hud_putc(c, 1u, ' ');
    hal_scene_hud_puts(4u, 1u, kb_buf);
}

static void draw_kb_cursor(bool show)
{
    uint8_t col, row;
    if (kb_row < 6u) {
        col = (uint8_t)(1u + (kb_col << 1));
        row = (uint8_t)(3u + kb_row);
    } else {
        col = (kb_col == 0u) ? 1u : 10u;
        row = 10u;
    }
    hal_scene_hud_putc(col, row, show ? '>' : ' ');
}

static void show_keyboard_ex(uint8_t mode, uint8_t ret_pag, const char *initial_name)
{
    uint8_t r, c;
    menu_pag   = PAG_KEYBOARD;
    kb_mode    = mode;
    kb_ret_pag = ret_pag;
    kb_row     = 0u;
    kb_col     = 0u;
    kb_len     = 0u;
    kb_buf[0]  = '\0';
    if (initial_name != 0) {
        copy_name_7(kb_buf, initial_name);
        while (kb_buf[kb_len] != '\0') kb_len++;
    }
    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();

    draw_centered(0u, (mode == KB_MODE_EDIT) ? "EDITAR NOMBRE" : "NUEVO USUARIO");
    hal_scene_hud_puts(0u, 1u, "NOM:");
    for (r = 0u; r < 6u; r++) {
        for (c = 0u; c < 6u; c++)
            hal_scene_hud_putc((uint8_t)(2u + (c << 1)), (uint8_t)(3u + r), kb_chars[r][c]);
    }
    hal_scene_hud_puts(2u,  10u, "BORRAR");
    hal_scene_hud_puts(11u, 10u, "OK");
    draw_centered(11u, "START:ELEGIR");
    draw_centered(12u, "B:BORRA SEL:NO");
    draw_kb_preview();
    draw_kb_cursor(true);
}

static void show_keyboard(void)
{
    show_keyboard_ex(KB_MODE_ADD, PAG_MODO, 0);
}

static void show_title(void)
{
    state = ST_TITLE;
    rol   = ROL_CPU;
    hide_all_sprites();
    show_menu_page(PAG_MODO);

    ball_x  = 16;
    ball_y  = 40;
    ball_vx = 1;
    ball_vy = 1;
}

static void update_title(uint8_t pressed)
{
    uint8_t *sel;

    if (menu_pag == PAG_TOP3)
        return;

    if (menu_pag == PAG_LOCAL_P2) {
        if ((pressed & BTN_DOWN) && p2_sel + 1u < p2_count) { p2_sel++; draw_local_p2_cursor(); sound_play(SND_MENU); }
        if ((pressed & BTN_UP)   && p2_sel > 0u)            { p2_sel--; draw_local_p2_cursor(); sound_play(SND_MENU); }
        return;
    }

    if (menu_pag == PAG_CONFIRM_USER) {
        if (pressed & (BTN_UP | BTN_DOWN)) { confirm_sel ^= 1u; draw_confirm_cursor(); sound_play(SND_MENU); }
        return;
    }

    if (menu_pag == PAG_PERFILES) {
        if ((pressed & BTN_DOWN) && pf_sel + 1u < pf_count) { pf_sel++; draw_perfiles_cursor(); sound_play(SND_MENU); }
        if ((pressed & BTN_UP)   && pf_sel > 0u)            { pf_sel--; draw_perfiles_cursor(); sound_play(SND_MENU); }
        return;
    }

    if (menu_pag == PAG_PERFIL_ACT) {
        if ((pressed & BTN_DOWN) && pf_act_sel < 2u) { pf_act_sel++; draw_perfil_act_cursor(); sound_play(SND_MENU); }
        if ((pressed & BTN_UP)   && pf_act_sel > 0u) { pf_act_sel--; draw_perfil_act_cursor(); sound_play(SND_MENU); }
        return;
    }

    if (menu_pag == PAG_CONFIRM_DEL) {
        if (pressed & (BTN_UP | BTN_DOWN)) { del_sel ^= 1u; draw_confirm_del_cursor(); sound_play(SND_MENU); }
        return;
    }

    if (menu_pag == PAG_KEYBOARD) {
        if (pressed & (BTN_UP | BTN_DOWN | BTN_LEFT | BTN_RIGHT)) {
            draw_kb_cursor(false);
            if (pressed & BTN_UP) {
                if (kb_row == 0u) {
                    kb_row = 6u;
                    kb_col = (kb_col >= 3u) ? 1u : 0u;
                } else if (kb_row == 6u) {
                    kb_row = 5u;
                    kb_col = (kb_col == 1u) ? 4u : 1u;
                } else {
                    kb_row--;
                }
            } else if (pressed & BTN_DOWN) {
                if (kb_row == 5u) {
                    kb_row = 6u;
                    kb_col = (kb_col >= 3u) ? 1u : 0u;
                } else if (kb_row == 6u) {
                    kb_row = 0u;
                    kb_col = (kb_col == 1u) ? 4u : 1u;
                } else {
                    kb_row++;
                }
            } else if (pressed & BTN_LEFT) {
                if (kb_row < 6u) kb_col = (kb_col == 0u) ? 5u : (uint8_t)(kb_col - 1u);
                else             kb_col ^= 1u;
            } else if (pressed & BTN_RIGHT) {
                if (kb_row < 6u) kb_col = (kb_col == 5u) ? 0u : (uint8_t)(kb_col + 1u);
                else             kb_col ^= 1u;
            }
            draw_kb_cursor(true);
            sound_play(SND_MENU);
        }
        if ((pressed & BTN_B) && kb_len > 0u) {
            kb_len--;
            kb_buf[kb_len] = '\0';
            draw_kb_preview();
            sound_play(SND_MENU);
        }
        return;
    }

    sel = menu_sel();
    if ((pressed & BTN_DOWN) && *sel + 1u < menu_count()) { (*sel)++; draw_menu_cursor(); sound_play(SND_MENU); }
    if ((pressed & BTN_UP)   && *sel > 0u)                { (*sel)--; draw_menu_cursor(); sound_play(SND_MENU); }

    if (menu_pag == PAG_MODO && (pressed & (BTN_LEFT | BTN_RIGHT))) {
        uint8_t slots = (uint8_t)(g_user_count + ((g_user_count < MAX_PERFIL_SLOTS) ? 1u : 0u));
        if (pressed & BTN_RIGHT)
            user_cursor = (uint8_t)((user_cursor + 1u < slots) ? (user_cursor + 1u) : 0u);
        else
            user_cursor = (user_cursor == 0u) ? (uint8_t)(slots - 1u) : (uint8_t)(user_cursor - 1u);

        if (user_cursor < g_user_count)
            g_active_user = user_cursor;
        draw_user_bar(USER_BAR_ROW);
        sound_play(SND_MENU);
    }

    /* Bola de demostracion */
    ball_x += ball_vx;
    ball_y += ball_vy;
    if (ball_x <= 0 || ball_x >= SCREEN_W - BALL_S) ball_vx = (int8_t)-ball_vx;
    if (ball_y <= 0 || ball_y >= SCREEN_H - BALL_S) ball_vy = (int8_t)-ball_vy;
    hal_set_sprite(SPR_BALL, ball_x, ball_y, TILE_BALL);
}

/* ------------------------------------------------------------------ */
/* Partida                                                             */
/* ------------------------------------------------------------------ */
static int16_t clamp_paddle(int16_t y)
{
    if (y < FIELD_TOP) return FIELD_TOP;
    if (y > FIELD_BOTTOM - PADDLE_H) return FIELD_BOTTOM - PADDLE_H;
    return y;
}

static void reset_ball(void)
{
    ball_x     = (SCREEN_W - BALL_S) / 2;
    ball_y     = (FIELD_TOP + FIELD_BOTTOM - BALL_S) / 2;
    ball_vx    = 0;
    ball_vy    = 0;
    hits       = 0u;
    ball_blink = 0u;
}

static void game_reset(void)
{
    dif            = &dificultades[(rol == ROL_CPU) ? dif_sel : DIF_NORMAL];
    score1         = 0u;
    score2         = 0u;
    match_recorded = 0u;
    p1_y = p2_y    = (FIELD_TOP + FIELD_BOTTOM - PADDLE_H) / 2;
    p1_shake = p2_shake = 0u;
    serve_dir      = 1;
    reset_ball();
    state = ST_SERVE;
    hal_scene_bg_mode(SCENE_BG_FIELD);
    hal_scene_hud_clear();
    draw_hud();
}

static void serve(void)
{
    static const int8_t vy_tab[4] = { -1, 1, -2, 2 };
    ball_vx = (serve_dir > 0) ? 2 : -2;
    ball_vy = vy_tab[frame_count & 3u];
    state   = ST_PLAY;
    play(SND_SERVE);
}

static void show_game_over(void)
{
    uint8_t mio  = (rol == ROL_ESCLAVO) ? score2 : score1;
    uint8_t otro = (rol == ROL_ESCLAVO) ? score1 : score2;

    state = ST_OVER;
    eeprom_on_match_over();

    if (rol == ROL_LOCAL) {
        const char *wname = (score1 > score2) ? active_user_name() : local_p2_name();
        char banner[16];
        uint8_t wlen = 0u;
        banner[0] = 'G'; banner[1] = 'A'; banner[2] = 'N'; banner[3] = 'A'; banner[4] = ' ';
        while (wlen < 8u && wname[wlen] != '\0') {
            banner[5u + wlen] = wname[wlen];
            wlen++;
        }
        banner[5u + wlen] = '\0';
        draw_centered(5u, banner);
        play(SND_WIN);
        if (score1 > score2)
            draw_profile_line(7u);
        else if (local_p2_user < g_user_count)
            draw_user_wins_row(7u, g_users[local_p2_user].nombre, g_users[local_p2_user].victorias, '>');
    } else if (mio > otro) {
        draw_centered(5u, "GANASTE!");
        play(SND_WIN);
        draw_profile_line(7u);
    } else {
        draw_centered(5u, "PERDISTE");
        play(SND_LOSE);
        draw_profile_line(7u);
    }
    draw_centered(10u, "START OTRA");
    draw_centered(12u, "SELECT MENU");
}

static void point_for(uint8_t who)
{
    if (who == 1u) { score1++; serve_dir =  1; }
    else           { score2++; serve_dir = -1; }
    draw_hud();
    reset_ball();
    play((who == 1u || rol == ROL_LOCAL) ? SND_POINT_WIN : SND_POINT_LOSE);
    if (score1 >= WIN_SCORE || score2 >= WIN_SCORE)
        show_game_over();
    else
        state = ST_SERVE;
}

static uint8_t ball_hits(int16_t px, int16_t py)
{
    return (ball_x < px + PADDLE_W) && (ball_x + BALL_S > px) &&
           (ball_y < py + PADDLE_H) && (ball_y + BALL_S > py);
}

static void paddle_bounce(int16_t paddle_y, int8_t dir)
{
    int16_t off = (int16_t)((ball_y + BALL_S / 2) - (paddle_y + PADDLE_H / 2));
    int8_t  s, prev_s;

    prev_s = (ball_vx < 0) ? (int8_t)-ball_vx : ball_vx;
    hits++;
    s = (int8_t)(2 + (hits >> 2));
    if (s > dif->vel_max_bola) s = dif->vel_max_bola;
    if (s > prev_s) ball_blink = BLINK_FRAMES;

    ball_vx = (dir > 0) ? s : (int8_t)-s;
    if      (off < -10) ball_vy = -2;
    else if (off <  -3) ball_vy = -1;
    else if (off <=  3) ball_vy =  0;
    else if (off <= 10) ball_vy =  1;
    else                ball_vy =  2;

    if (dir > 0) p1_shake = SHAKE_FRAMES;
    else         p2_shake = SHAKE_FRAMES;
    play((s > prev_s) ? SND_SPEEDUP : ((dir > 0) ? SND_HIT_P1 : SND_HIT_P2));
}

static void move_player(uint8_t b)
{
    if (b & BTN_UP)   p1_y -= PLAYER_SPEED;
    if (b & BTN_DOWN) p1_y += PLAYER_SPEED;
    p1_y = clamp_paddle(p1_y);
}

static void move_p2(uint8_t b)
{
    if (rol == ROL_LOCAL) {
        if (b & BTN_J2_UP)   p2_y -= PLAYER_SPEED;
        if (b & BTN_J2_DOWN) p2_y += PLAYER_SPEED;
    } else if (rol == ROL_MAESTRO) {
        if (remoto_btn & BTN_UP)   p2_y -= PLAYER_SPEED;
        if (remoto_btn & BTN_DOWN) p2_y += PLAYER_SPEED;
    } else {
        return;
    }
    p2_y = clamp_paddle(p2_y);
}

static void move_cpu(void)
{
    int16_t center = (int16_t)(p2_y + PADDLE_H / 2);
    int16_t target;
    int8_t  speed;

    if (frame_count & dif->salta_cuadros)
        return;

    speed = (score1 >= score2 + 2u) ? (int8_t)dif->vel_perdiendo : (int8_t)dif->vel_cpu;

    if (ball_vx > 0) {
        target = (int16_t)(ball_y + BALL_S / 2);
        if (dif->apunta) {
            if (ball_y < (FIELD_TOP + FIELD_BOTTOM) / 2) target += 8;
            else                                         target -= 8;
        }
    } else {
        target = (FIELD_TOP + FIELD_BOTTOM) / 2;
    }

    if      (target < center - 2) p2_y -= speed;
    else if (target > center + 2) p2_y += speed;
    p2_y = clamp_paddle(p2_y);
}

static void update_ball(void)
{
    ball_x += ball_vx;
    ball_y += ball_vy;

    if (ball_y < FIELD_TOP) {
        ball_y  = FIELD_TOP;
        ball_vy = (int8_t)-ball_vy;
        play(SND_WALL);
    } else if (ball_y > FIELD_BOTTOM - BALL_S) {
        ball_y  = FIELD_BOTTOM - BALL_S;
        ball_vy = (int8_t)-ball_vy;
        play(SND_WALL);
    }

    if (ball_vx < 0 && ball_hits(P1_X, p1_y)) {
        ball_x = P1_X + PADDLE_W;
        paddle_bounce(p1_y, 1);
    } else if (ball_vx > 0 && ball_hits(P2_X, p2_y)) {
        ball_x = P2_X - BALL_S;
        paddle_bounce(p2_y, -1);
    }

    if      (ball_x + BALL_S < 0)  point_for(2u);
    else if (ball_x > SCREEN_W)    point_for(1u);
}

static void show_pause(void)
{
    draw_centered(6u,  "PAUSA");
    draw_centered(8u,  "START SEGUIR");
    draw_centered(10u, "SELECT MENU");
}

static void hide_pause(void)
{
    hal_scene_hud_clear_row(6u);
    hal_scene_hud_clear_row(8u);
    hal_scene_hud_clear_row(10u);
}

static void update_effects(void)
{
    if (p1_shake)   p1_shake--;
    if (p2_shake)   p2_shake--;
    if (ball_blink) ball_blink--;
}

static void blink_winner(void)
{
    uint8_t col = (score1 >= WIN_SCORE) ? SCORE1_COL : SCORE2_COL;
    uint8_t pts = (score1 >= WIN_SCORE) ? score1     : score2;
    hal_scene_hud_putc(col, 1u, (frame_count & 16u) ? ' ' : (char)('0' + pts));
}

/* ------------------------------------------------------------------ */
/* 1 VS 1 por cable (UART Verilog de soc/FPGBC_red via link.c)         */
/* ------------------------------------------------------------------ */
static void stir_random(uint8_t b)
{
    azar ^= (uint16_t)((uint16_t)b << 8) ^ frame_count;
    azar ^= (uint16_t)(azar << 7);
    azar ^= (uint16_t)(azar >> 9);
    azar ^= (uint16_t)(azar << 8);
    if (azar == 0u) azar = 0xACE1u;
}

static void new_link_id(void)
{
    stir_random(0u);
    mi_id = azar;
}

static void link_drain(void)
{
    uint8_t buf[LINK_MAX_DATOS];
    link_reset();
    while (link_poll(buf))
        ;
}

static void show_link_wait(void)
{
    state = ST_LINK_WAIT;
    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();
    draw_centered(2u,  "1 VS 1");
    draw_centered(5u,  "CONECTANDO...");
    draw_centered(8u,  "UNE CONSOLAS");
    draw_centered(9u,  "CON EL CABLE");
    draw_centered(13u, "SELECT CANCELA");
    link_drain();
    new_link_id();
}

static void show_link_lost(void)
{
    state = ST_LOST;
    rol   = ROL_CPU;
    hide_all_sprites();
    hal_scene_bg_mode(SCENE_BG_MENU);
    hal_scene_hud_clear();
    draw_centered(4u,  "SIN CONEXION!");
    draw_centered(7u,  "REVISA EL CABLE");
    draw_centered(12u, "SELECT MENU");
}

static void start_1vs1(uint8_t nuevo_rol)
{
    rol         = nuevo_rol;
    remoto_btn  = 0u;
    remoto_prev = 0u;
    sin_datos   = 0u;
    seq_tx      = 0u;
    evento_snd  = 0u;
    game_reset();
    sound_play(SND_START);
}

static void send_state(uint8_t st)
{
    uint8_t d[LINK_LEN_ESTADO];
    d[0] = st;
    d[1] = (uint8_t)p1_y;
    d[2] = (uint8_t)p2_y;
    d[3] = (uint8_t)(ball_x + 32);
    d[4] = (uint8_t)(ball_y + 32);
    d[5] = score1;
    d[6] = score2;
    d[7] = (uint8_t)(((p1_shake & 2u) ? 1u : 0u) |
                     ((p2_shake & 2u) ? 2u : 0u) |
                     ((ball_blink & 4u) ? 4u : 0u));
    d[8] = seq_tx++;
    d[9] = evento_snd;
    evento_snd = 0u;
    link_send(LINK_ESTADO, d);
}

static void go_to_title(void)
{
    if (rol == ROL_MAESTRO) {
        send_state(ST_TITLE);
        send_state(ST_TITLE);
    }
    show_title();
}

static void update_link_wait(uint8_t pressed)
{
    uint8_t d[LINK_MAX_DATOS], t;

    if (pressed & BTN_SELECT) { show_title(); return; }

    if ((frame_count & 7u) == 0u) {
        d[0] = (uint8_t)(mi_id >> 8);
        d[1] = (uint8_t)mi_id;
        link_send(LINK_HOLA, d);
    }

    while ((t = link_poll(d)) != 0u) {
        if (t == LINK_HOLA) {
            uint16_t otro = (uint16_t)((d[0] << 8) | d[1]);
            if (otro == mi_id) { new_link_id(); continue; }
            start_1vs1((mi_id > otro) ? ROL_MAESTRO : ROL_ESCLAVO);
            return;
        }
        if (t == LINK_ESTADO)  { start_1vs1(ROL_ESCLAVO); return; }
        if (t == LINK_BOTONES) { start_1vs1(ROL_MAESTRO); return; }
    }
}

static uint8_t read_slave(void)
{
    uint8_t d[LINK_MAX_DATOS], t;

    if (sin_datos < 255u) sin_datos++;
    while ((t = link_poll(d)) != 0u) {
        if (t == LINK_BOTONES) {
            remoto_btn = d[1];
            sin_datos  = 0u;
        }
    }
    if (sin_datos > LINK_TIMEOUT) {
        show_link_lost();
        return 0u;
    }
    return 1u;
}

static void apply_state(const uint8_t *d)
{
    uint8_t nuevo = d[0];

    if (nuevo == ST_TITLE) { show_title(); return; }
    if (nuevo > ST_OVER)   return;

    if (d[9] && d[9] <= SND_COUNT)
        sound_play(snd_para_esclavo((uint8_t)(d[9] - 1u)));

    p1_y   = d[1];
    p2_y   = d[2];
    ball_x = (int16_t)d[3] - 32;
    ball_y = (int16_t)d[4] - 32;
    if (d[5] != score1 || d[6] != score2) {
        score1 = d[5];
        score2 = d[6];
        draw_hud();
    }
    p1_shake   = (d[7] & 1u) ? 2u : 0u;
    p2_shake   = (d[7] & 2u) ? 2u : 0u;
    ball_blink = (d[7] & 4u) ? 4u : 0u;

    if (nuevo != state) {
        if (state == ST_PAUSE) hide_pause();
        if (state == ST_OVER)  { match_recorded = 0u; hal_scene_hud_clear(); draw_hud(); }
        if (nuevo == ST_PAUSE) show_pause();
        state = nuevo;
        if (nuevo == ST_OVER)  show_game_over();
    }
}

static void update_slave(uint8_t b)
{
    uint8_t d[LINK_MAX_DATOS], t, llego = 0u;

    d[0] = seq_tx++;
    d[1] = b;
    link_send(LINK_BOTONES, d);

    while (rol == ROL_ESCLAVO && (t = link_poll(d)) != 0u) {
        if (t == LINK_ESTADO) { apply_state(d); llego = 1u; }
    }
    if (rol != ROL_ESCLAVO) { link_drain(); return; }

    if (llego) sin_datos = 0u;
    else if (++sin_datos > LINK_TIMEOUT) { show_link_lost(); return; }

    if (state == ST_OVER) blink_winner();
    draw_sprites();
}

/* ------------------------------------------------------------------ */
/* Interfaz publica                                                    */
/* ------------------------------------------------------------------ */
void game_init(void)
{
    hal_load_tiles(0u, TILE_COUNT, game_tiles);
    sound_init();
    match_recorded = 0u;
    kb_mode        = KB_MODE_ADD;
    kb_ret_pag     = PAG_MODO;
    pf_sel         = 0u;
    pf_edit_user   = 0u;
    pf_act_sel     = 0u;
    pf_act_ret_pag = PAG_PERFILES;
    del_target     = 0u;
    del_sel        = 1u;
    eeprom_load_all();
    dif_sel = DIF_NORMAL;
    show_title();
}

void game_update(void)
{
    uint8_t b       = hal_buttons();
    uint8_t pressed = (uint8_t)(b & (uint8_t)~prev_btn);
    uint8_t rp      = 0u;
    prev_btn = b;
    frame_count++;
    stir_random(b);
    sound_update();

    if (rol == ROL_ESCLAVO) {
        update_slave(b);
        return;
    }
    if (rol == ROL_MAESTRO) {
        if (!read_slave()) return;
        rp = (uint8_t)(remoto_btn & (uint8_t)~remoto_prev);
        remoto_prev = remoto_btn;
    }

    switch (state) {
    case ST_TITLE:
        link_drain();
        update_title(pressed);

        if (menu_pag == PAG_TOP3) {
            if (pressed & (BTN_SELECT | BTN_B | BTN_START))
                show_menu_page(PAG_MODO);
            return;
        }
        if (menu_pag == PAG_LOCAL_P2) {
            if (pressed & (BTN_START | BTN_A)) {
                uint8_t opt = p2_list[p2_sel];
                if (opt == P2_OPT_ADD) {
                    show_confirm_user();
                    sound_play(SND_MENU);
                } else {
                    local_p2_user = opt;
                    rol = ROL_LOCAL;
                    game_reset();
                    sound_play(SND_START);
                }
            } else if (pressed & BTN_SELECT) {
                show_menu_page(PAG_1VS1);
            }
            return;
        }
        if (menu_pag == PAG_CONFIRM_USER) {
            if (pressed & (BTN_START | BTN_A)) {
                if (confirm_sel == 0u) show_keyboard();
                else                   show_menu_page(PAG_MODO);
                sound_play(SND_MENU);
            } else if (pressed & (BTN_SELECT | BTN_B)) {
                show_menu_page(PAG_MODO);
            }
            return;
        }
        if (menu_pag == PAG_PERFILES) {
            if (pressed & (BTN_START | BTN_A)) {
                uint8_t opt = pf_list[pf_sel];
                if (opt == PF_OPT_ADD) {
                    show_keyboard_ex(KB_MODE_ADD, PAG_PERFILES, 0);
                    sound_play(SND_MENU);
                } else if (opt == PF_OPT_CLR_TOP3) {
                    show_confirm_del(DEL_TARGET_TOP3);
                    sound_play(SND_MENU);
                } else {
                    show_perfil_act_page(opt, PAG_PERFILES);
                    sound_play(SND_MENU);
                }
            } else if (pressed & (BTN_SELECT | BTN_B)) {
                show_menu_page(PAG_MODO);
            }
            return;
        }
        if (menu_pag == PAG_PERFIL_ACT) {
            if (pressed & (BTN_START | BTN_A)) {
                if (pf_act_sel == 0u) {
                    g_active_user = pf_edit_user;
                    sound_play(SND_START);
                    show_menu_page(PAG_MODO);
                } else if (pf_act_sel == 1u) {
                    show_keyboard_ex(KB_MODE_EDIT, pf_act_ret_pag, g_users[pf_edit_user].nombre);
                    sound_play(SND_MENU);
                } else {
                    show_confirm_del(pf_edit_user);
                    sound_play(SND_MENU);
                }
            } else if (pressed & (BTN_SELECT | BTN_B)) {
                if (pf_act_ret_pag == PAG_PERFILES) show_perfiles_page();
                else                                show_menu_page(PAG_MODO);
            }
            return;
        }
        if (menu_pag == PAG_CONFIRM_DEL) {
            if (pressed & (BTN_START | BTN_A)) {
                if (del_sel == 0u) {
                    if (del_target == DEL_TARGET_TOP3) eeprom_reset_top3();
                    else                               eeprom_delete_user(del_target);
                    sound_play(SND_START);
                    pf_sel = 0u;
                    show_perfiles_page();
                } else if (del_target == DEL_TARGET_TOP3) {
                    show_perfiles_page();
                    sound_play(SND_MENU);
                } else {
                    show_perfil_act_page(del_target, pf_act_ret_pag);
                    sound_play(SND_MENU);
                }
            } else if (pressed & (BTN_SELECT | BTN_B)) {
                if (del_target == DEL_TARGET_TOP3) show_perfiles_page();
                else                               show_perfil_act_page(del_target, pf_act_ret_pag);
            }
            return;
        }
        if (menu_pag == PAG_KEYBOARD) {
            if (pressed & (BTN_START | BTN_A)) {
                if (kb_row < 6u) {
                    if (kb_len < EEPROM_SCORES_MAX_NAME_LEN) {
                        kb_buf[kb_len++] = kb_chars[kb_row][kb_col];
                        kb_buf[kb_len]   = '\0';
                        draw_kb_preview();
                        sound_play(SND_MENU);
                    }
                } else if (kb_col == 0u) {
                    if (kb_len > 0u) {
                        kb_len--;
                        kb_buf[kb_len] = '\0';
                        draw_kb_preview();
                        sound_play(SND_MENU);
                    }
                } else if (kb_len > 0u) {
                    if (kb_mode == KB_MODE_EDIT) {
                        if (eeprom_rename_user(pf_edit_user, kb_buf)) {
                            sound_play(SND_START);
                            if (kb_ret_pag == PAG_PERFILES) show_perfiles_page();
                            else                            show_menu_page(PAG_MODO);
                        } else {
                            sound_play(SND_LOSE);
                        }
                    } else {
                        eeprom_add_user(kb_buf);
                        sound_play(SND_START);
                        if (kb_ret_pag == PAG_PERFILES) show_perfiles_page();
                        else                            show_menu_page(PAG_MODO);
                    }
                }
            } else if (pressed & BTN_SELECT) {
                if (kb_ret_pag == PAG_PERFILES) show_perfiles_page();
                else                            show_menu_page(PAG_MODO);
            }
            return;
        }

        if (pressed & BTN_START) {
            if (menu_pag == PAG_MODO) {
                if (user_cursor >= g_user_count)
                    show_confirm_user();
                else if (modo_sel == MODO_IA)
                    show_menu_page(PAG_IA);
                else if (modo_sel == MODO_1VS1)
                    show_menu_page(PAG_1VS1);
                else if (modo_sel == MODO_TOP3)
                    show_top3_page();
                else {
                    pf_sel = 0u;
                    show_perfiles_page();
                }
            } else if (menu_pag == PAG_IA) {
                game_reset();
                sound_play(SND_START);
            } else if (enl_sel == ENL_LOCAL) {
                show_local_p2_select();
                sound_play(SND_MENU);
            } else {
                show_link_wait();
            }
        } else if ((pressed & BTN_A) && menu_pag == PAG_MODO) {
            if (user_cursor >= g_user_count)
                show_confirm_user();
            else {
                show_perfil_act_page(g_active_user, PAG_MODO);
                sound_play(SND_MENU);
            }
        } else if ((pressed & BTN_SELECT) && menu_pag != PAG_MODO) {
            show_menu_page(PAG_MODO);
        }
        return;

    case ST_LINK_WAIT:
        update_link_wait(pressed);
        return;

    case ST_LOST:
        link_drain();
        if (pressed & (BTN_SELECT | BTN_START)) show_title();
        return;

    case ST_SERVE:
        move_player(b);
        move_p2(b);
        if ((pressed | rp) & BTN_START) serve();
        break;

    case ST_PLAY:
        if ((pressed | rp) & BTN_START) {
            state = ST_PAUSE;
            show_pause();
            play(SND_PAUSE);
            break;
        }
        move_player(b);
        if (rol == ROL_CPU) move_cpu();
        else                move_p2(b);
        update_ball();
        update_effects();
        break;

    case ST_PAUSE:
        if ((pressed | rp) & BTN_START) {
            hide_pause();
            state = ST_PLAY;
            play(SND_RESUME);
        } else if ((pressed | rp) & BTN_SELECT) {
            go_to_title();
            return;
        }
        break;

    case ST_OVER:
        blink_winner();
        if ((pressed | rp) & BTN_START) {
            game_reset();
            play(SND_START);
        } else if ((pressed | rp) & BTN_SELECT) {
            go_to_title();
            return;
        }
        break;
    }

    draw_sprites();
    if (rol == ROL_MAESTRO) send_state(state);
}
