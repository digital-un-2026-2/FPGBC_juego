/*
 * envoltura_juego.c - Incluye el game.c REAL de la consola (sin copiarlo ni
 * cambiarlo) y le agrega funciones para que la prueba pueda leer su estado.
 * Se compila dos veces: -DCONSOLA=a y -DCONSOLA=b (ver renombrar.h).
 */
#include "game.c"
#include "pruebas.h"

_Static_assert((int)ST_TITLE == (int)E_TITLE && (int)ST_SERVE == (int)E_SERVE && (int)ST_PLAY == (int)E_PLAY &&
               (int)ST_PAUSE == (int)E_PAUSE && (int)ST_OVER == (int)E_OVER &&
               (int)ST_LINK_WAIT == (int)E_LINK_WAIT && (int)ST_LOST == (int)E_LOST, "estados cambiaron en game.c");
_Static_assert((int)ROL_CPU == (int)R_CPU && (int)ROL_LOCAL == (int)R_LOCAL && (int)ROL_MAESTRO == (int)R_MAESTRO &&
               (int)ROL_ESCLAVO == (int)R_ESCLAVO, "roles cambiaron en game.c");
_Static_assert((int)PAG_MODO == (int)P_MODO && (int)PAG_IA == (int)P_IA && (int)PAG_1VS1 == (int)P_1VS1 && (int)PAG_TOP3 == (int)P_TOP3 &&
               (int)PAG_LOCAL_P2 == (int)P_LOCAL_P2 && (int)PAG_CONFIRM_USER == (int)P_CONFIRM_USER &&
               (int)PAG_KEYBOARD == (int)P_KEYBOARD, "paginas cambiaron en game.c");
_Static_assert(FIELD_TOP == G_FIELD_TOP && FIELD_BOTTOM == G_FIELD_BOTTOM &&
               PADDLE_H == G_PADDLE_H && BALL_S == G_BALL_S && WIN_SCORE == G_WIN_SCORE &&
               LINK_TIMEOUT == G_LINK_TIMEOUT, "geometria cambio en game.c");

/* Deja las variables como recien encendida la consola (en la FPGA lo hace el reset). */
void juego_reiniciar_prueba(void)
{
    prev_btn = 0u; frame_count = 0u;
    menu_pag = PAG_MODO; modo_sel = 0u; dif_sel = DIF_NORMAL; enl_sel = 0u;
    rol = ROL_CPU; state = ST_TITLE; azar = 0xACE1u; mi_id = 0u;
    remoto_btn = remoto_prev = 0u; sin_datos = 0u; seq_tx = 0u; evento_snd = 0u;
    g_user_count = 0u; g_active_user = 0u; user_cursor = 0u; local_p2_user = 0u;
    kb_len = 0u; kb_buf[0] = '\0'; match_recorded = 0u;
    score1 = score2 = 0u; hits = 0u;
    link_reset();
}

void juego_leer(EstadoJuego *e)
{
    uint8_t i;
    e->state = state; e->menu_pag = menu_pag; e->rol = rol;
    e->p1_y = p1_y; e->p2_y = p2_y; e->ball_x = ball_x; e->ball_y = ball_y;
    e->ball_vx = ball_vx; e->ball_vy = ball_vy;
    e->score1 = score1; e->score2 = score2; e->hits = hits;
    e->user_count = g_user_count; e->active_user = g_active_user;
    for (i = 0u; i < 3u; i++) {
        memcpy(e->nombres[i], g_users[i].nombre, 8);
        e->victorias[i] = g_users[i].victorias;
    }
    e->vel_max_bola = dif ? dif->vel_max_bola : 0;
}

void juego_poner_bola(int16_t x, int16_t y, int8_t vx, int8_t vy)
{
    ball_x = x; ball_y = y; ball_vx = vx; ball_vy = vy;
}

void juego_poner_marcador(uint8_t s1, uint8_t s2)
{
    score1 = s1; score2 = s2;
}
