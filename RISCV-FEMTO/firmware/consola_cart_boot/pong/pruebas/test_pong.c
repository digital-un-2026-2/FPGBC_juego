/*
 * test_pong.c - Pruebas automaticas en el PC del Pong FINAL de la consola
 * (RISCV-FEMTO/firmware/consola_cart_boot/pong/game.c), con la EEPROM oficial
 * de lib_unal y el protocolo de enlace de Juegos/Pong/src/link.c.
 *
 * Cada prueba declara: estimulo, resultado esperado y criterio de aprobacion
 * (ver README.md). Corre en segundos: no es simulacion RTL.
 *
 *   make            -> compila y corre todo (23 pruebas, ~1 s)
 *   ./test_pong -v  -> ademas imprime la pantalla HUD cuando algo falla
 */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "pruebas.h"
#include "hal.h"
#include <lib_unal/eeprom_perfil.h>
#include <lib_unal/eeprom_scores.h>

/* ---- simbolos de cada consola (renombrados con renombrar.h) ---- */
#define DECLARAR(p)                                                     \
    extern Consola p##_con;                                             \
    void p##_game_init(void);                                           \
    void p##_game_update(void);                                         \
    void p##_juego_reiniciar_prueba(void);                              \
    void p##_juego_leer(EstadoJuego *e);                                \
    void p##_juego_poner_bola(int16_t, int16_t, int8_t, int8_t);        \
    void p##_juego_poner_marcador(uint8_t, uint8_t);                    \
    bool p##_perfil_cargar(uint8_t, PerfilJugador *);                   \
    bool p##_scores_cargar_top(HighScore *);
DECLARAR(a)
DECLARAR(b)

typedef struct {
    const char *nombre;
    Consola *c;
    void (*init)(void), (*update)(void), (*reiniciar)(void);
    void (*leer)(EstadoJuego *);
    void (*bola)(int16_t, int16_t, int8_t, int8_t);
    void (*marcador)(uint8_t, uint8_t);
    bool (*perfil)(uint8_t, PerfilJugador *);
    bool (*top)(HighScore *);
} Lado;

#define LADO(p, n) { n, &p##_con, p##_game_init, p##_game_update, p##_juego_reiniciar_prueba, \
                     p##_juego_leer, p##_juego_poner_bola, p##_juego_poner_marcador,            \
                     p##_perfil_cargar, p##_scores_cargar_top }
static Lado A = LADO(a, "A"), B = LADO(b, "B");
static bool usar_b;          /* la prueba usa dos consolas */
static int  verboso;

/* ---------------- utilidades ---------------- */
static int fallas_prueba;
#define REVISAR(cond, ...) do { if (!(cond)) { fallas_prueba++;                       \
        printf("      x "); printf(__VA_ARGS__); printf("   (%s:%d)\n", __FILE__, __LINE__); } } while (0)

static EstadoJuego leer(Lado *l) { EstadoJuego e; l->leer(&e); return e; }

/* Enciende una consola. eeprom_byte < 0 conserva la EEPROM (reinicio con memoria). */
static void encender(Lado *l, int eeprom_byte)
{
    uint8_t ee[EEPROM_BYTES];
    memcpy(ee, l->c->eeprom, sizeof ee);
    memset(l->c, 0, sizeof *l->c);
    if (eeprom_byte < 0) memcpy(l->c->eeprom, ee, sizeof ee);
    else                 memset(l->c->eeprom, eeprom_byte, sizeof ee);
    l->c->par = (l == &A) ? B.c : A.c;
    l->reiniciar();
    l->init();
}

static void cuadros(int n)
{
    while (n-- > 0) {
        A.update();
        if (usar_b) B.update();
    }
}

/* Pulsa y suelta un boton (el juego detecta flancos). */
static void pulsar(Lado *l, uint8_t btn)
{
    l->c->botones = btn; cuadros(1);
    l->c->botones = 0u;  cuadros(1);
}

static bool hud_tiene(Lado *l, const char *txt)
{
    int r;
    for (r = 0; r < HUD_FILAS; r++)
        if (strstr(l->c->hud[r], txt)) return true;
    return false;
}

static void imprimir_hud(Lado *l)
{
    int r;
    if (!verboso) return;
    printf("      pantalla HUD de %s:\n", l->nombre);
    for (r = 0; r < HUD_FILAS; r++) printf("      |%-15s|\n", l->c->hud[r]);
}

/* Desde el titulo: CONTRA IA -> dificultad actual -> START -> partida en ST_SERVE */
static void ir_a_partida_ia(Lado *l)
{
    pulsar(l, BTN_START);           /* CONTRA IA -> pagina de dificultad */
    pulsar(l, BTN_START);           /* dificultad (NORMAL) -> cancha */
}

/* Teclado en pantalla 6x6: lleva el cursor a la letra y la elige */
static const char *const kb = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
static int kb_f, kb_c;
static void tecla(Lado *l, char ch)
{
    int idx = (int)(strchr(kb, ch) - kb), f = idx / 6, c = idx % 6;
    while (kb_f < f) { pulsar(l, BTN_DOWN);  kb_f++; }
    while (kb_f > f) { pulsar(l, BTN_UP);    kb_f--; }
    while (kb_c < c) { pulsar(l, BTN_RIGHT); kb_c++; }
    while (kb_c > c) { pulsar(l, BTN_LEFT);  kb_c--; }
    pulsar(l, BTN_START);
}
static void tecla_ok(Lado *l)
{
    while (kb_c < 3) { pulsar(l, BTN_RIGHT); kb_c++; }   /* columna >= 3 -> cae en OK */
    while (kb_f < 6) { pulsar(l, BTN_DOWN);  kb_f++; }
    pulsar(l, BTN_START);
}

/* Titulo -> DER hasta "AGREGAR USR" -> SI -> teclado -> nombre -> OK */
static void agregar_usuario(Lado *l, const char *nombre)
{
    int i;
    for (i = 0; i < 4 && !hud_tiene(l, ">AGREGAR USR"); i++) pulsar(l, BTN_RIGHT);
    pulsar(l, BTN_START);           /* AGREGAR NUEVO USUARIO? */
    pulsar(l, BTN_START);           /* SI -> teclado */
    kb_f = kb_c = 0;
    for (i = 0; nombre[i]; i++) tecla(l, nombre[i]);
    tecla_ok(l);
}

/* Lleva una consola a la pantalla 1 VS 1 -> CABLE (CONECTANDO...) */
static void ir_a_cable(Lado *l)
{
    pulsar(l, BTN_DOWN);            /* 1 VS 1 */
    pulsar(l, BTN_START);
    pulsar(l, BTN_DOWN);            /* CABLE */
    pulsar(l, BTN_START);
}

/* Conecta A y B por cable y espera a que arranque la partida 1 VS 1 */
static int conectar_1vs1_con_ruido(const uint8_t *ruido, unsigned largo)
{
    int n;
    unsigned i;
    usar_b = true;
    encender(&A, 0xFF);
    encender(&B, 0xFF);
    for (i = 0; i < largo; i++) { A.c->rx[A.c->rx_fin++] = ruido[i]; B.c->rx[B.c->rx_fin++] = ruido[i]; }
    A.c->cable = B.c->cable = 1;
    cuadros(3);
    ir_a_cable(&A);                  /* mientras tanto B no pulsa nada: sus numeros  */
    cuadros(5);                      /* al azar (id de enlace) quedan distintos a A  */
    ir_a_cable(&B);
    for (n = 0; n < 120; n++) {
        if (leer(&A).state == E_SERVE && leer(&B).state == E_SERVE) return n;
        cuadros(1);
    }
    return -1;
}

static int conectar_1vs1(void) { return conectar_1vs1_con_ruido(0, 0); }

static bool hud_marcador(Lado *l, int s1, int s2)
{
    return l->c->hud[1][4] == '0' + s1 && l->c->hud[1][7] == '-' && l->c->hud[1][10] == '0' + s2;
}

static Lado *maestro(void) { return leer(&A).rol == R_MAESTRO ? &A : &B; }
static Lado *esclavo(void) { return leer(&A).rol == R_MAESTRO ? &B : &A; }

/* ============================ PRUEBAS ============================ */

/* N1 */ static void p_arranque(void)
{
    EstadoJuego e;
    PerfilJugador p;
    encender(&A, 0xFF);                       /* EEPROM nueva (todo 0xFF) */
    e = leer(&A);
    REVISAR(e.state == E_TITLE && e.menu_pag == P_MODO, "debe quedar en el titulo");
    REVISAR(hud_tiene(&A, "P O N G") && hud_tiene(&A, "CONTRA IA") && hud_tiene(&A, "TOP 3"),
            "el titulo debe mostrar P O N G y el menu");
    REVISAR(e.user_count == 1 && strcmp(e.nombres[0], "JUG1") == 0, "debe crear el perfil JUG1");
    REVISAR(A.perfil(0, &p) && strcmp(p.nombre, "JUG1") == 0 && A.c->eeprom[0x40] == 0xB8,
            "JUG1 debe quedar escrito en la EEPROM (ranura 0, firma 0xB8 en 0x40)");
    REVISAR(A.c->hud_fuera == 0, "ningun texto debe salirse de la rejilla 15x15");
}

/* N2 */ static void p_partida_ia(void)
{
    EstadoJuego e0, e1;
    encender(&A, 0xFF);
    ir_a_partida_ia(&A);
    e0 = leer(&A);
    REVISAR(e0.state == E_SERVE && A.c->fondo == 1, "START,START debe llevar a la cancha (ST_SERVE)");
    REVISAR(hud_tiene(&A, "JUG1") && hud_tiene(&A, "CPU") && hud_marcador(&A, 0, 0), "marcador JUG1 0 - 0 CPU");
    pulsar(&A, BTN_START);                    /* saque */
    e0 = leer(&A); cuadros(5); e1 = leer(&A);
    REVISAR(e1.state == E_PLAY, "despues del saque debe estar en ST_PLAY");
    REVISAR(e1.ball_x != e0.ball_x, "la bola debe moverse");
    REVISAR(A.c->spr[8].visible && A.c->spr[0].visible && A.c->spr[4].visible, "raquetas y bola visibles");
}

/* N3 */ static void p_rebote_raqueta(void)
{
    EstadoJuego e;
    encender(&A, 0xFF);
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    e = leer(&A);
    A.bola(17, (int16_t)(e.p1_y + 12), -2, 0);   /* bola pegada a la raqueta J1, yendo hacia ella */
    cuadros(1);
    e = leer(&A);
    REVISAR(e.ball_vx > 0, "la bola debe rebotar hacia la derecha (vx=%d)", e.ball_vx);
    REVISAR(e.hits == 1, "debe contar 1 golpe (hits=%d)", e.hits);
}

/* N4 */ static void p_punto(void)
{
    EstadoJuego e;
    encender(&A, 0xFF);
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    A.bola(2, G_FIELD_TOP, -4, 0);               /* arriba, lejos de la raqueta J1 */
    cuadros(4);
    e = leer(&A);
    REVISAR(e.score2 == 1 && e.score1 == 0, "punto para la CPU (marcador %d-%d)", e.score1, e.score2);
    REVISAR(e.state == E_SERVE, "despues del punto se espera nuevo saque");
    REVISAR(hud_marcador(&A, 0, 1), "el HUD debe mostrar 0 - 1");
}

/* N5 + L6 */ static void p_fin_y_eeprom(void)
{
    EstadoJuego e;
    PerfilJugador p;
    HighScore top[3];
    encender(&A, 0xFF);
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    A.marcador(6, 0);
    A.bola(158, G_FIELD_TOP, 4, 0);              /* ya paso la raqueta de la CPU */
    cuadros(1);
    e = leer(&A);
    REVISAR(e.state == E_OVER && e.score1 == 7, "con 7 puntos termina la partida (estado %d, %d-%d)",
            e.state, e.score1, e.score2);
    REVISAR(hud_tiene(&A, "GANASTE!"), "debe mostrar GANASTE!");
    REVISAR(e.victorias[0] == 1, "JUG1 debe tener 1 victoria en RAM");
    REVISAR(A.perfil(0, &p) && p.victorias == 1, "la victoria debe quedar en la EEPROM");
    REVISAR(A.top(top) && strcmp(top[0].nombre, "JUG1") == 0 && top[0].score == 1, "TOP 3: JUG1 con 1");
    cuadros(30);
    REVISAR(leer(&A).victorias[0] == 1, "la victoria se cuenta UNA sola vez aunque pasen cuadros");
    pulsar(&A, BTN_START);                        /* revancha */
    e = leer(&A);
    REVISAR(e.state == E_SERVE && e.score1 == 0 && e.score2 == 0, "START en fin de partida reinicia 0-0");
    imprimir_hud(&A);
}

/* N6 */ static void p_persistencia(void)
{
    EstadoJuego e;
    encender(&A, 0xFF);
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    A.marcador(6, 0); A.bola(158, G_FIELD_TOP, 4, 0); cuadros(1);
    encender(&A, -1);                             /* apagar y prender conservando la EEPROM */
    e = leer(&A);
    REVISAR(e.user_count == 1 && e.victorias[0] == 1, "tras reiniciar, JUG1 conserva 1 victoria");
    REVISAR(hud_tiene(&A, ">JUG1") && hud_tiene(&A, "WINS:1"), "la barra de usuario muestra >JUG1 WINS:1");
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START);   /* TOP 3 */
    REVISAR(leer(&A).menu_pag == P_TOP3 && hud_tiene(&A, "1JUG1"), "la pagina TOP 3 muestra 1JUG1");
    imprimir_hud(&A);
}

/* N7 */ static void p_pausa(void)
{
    EstadoJuego e0, e1;
    encender(&A, 0xFF);
    ir_a_partida_ia(&A); pulsar(&A, BTN_START); cuadros(3);
    pulsar(&A, BTN_START);
    e0 = leer(&A); cuadros(30); e1 = leer(&A);
    REVISAR(e1.state == E_PAUSE && hud_tiene(&A, "PAUSA"), "START durante el juego pausa");
    REVISAR(e0.ball_x == e1.ball_x && e0.ball_y == e1.ball_y, "en pausa la bola no se mueve");
    pulsar(&A, BTN_START);
    REVISAR(leer(&A).state == E_PLAY && !hud_tiene(&A, "PAUSA"), "START de nuevo continua");
    pulsar(&A, BTN_START); pulsar(&A, BTN_SELECT);
    REVISAR(leer(&A).state == E_TITLE, "SELECT en pausa vuelve al titulo");
}

/* N8 */ static void p_nuevo_usuario(void)
{
    EstadoJuego e;
    PerfilJugador p;
    encender(&A, 0xFF);
    agregar_usuario(&A, "MALE");
    e = leer(&A);
    REVISAR(e.menu_pag == P_MODO, "al confirmar vuelve al titulo");
    REVISAR(e.user_count == 2 && strcmp(e.nombres[1], "MALE") == 0 && e.active_user == 1,
            "MALE queda como usuario activo (usuarios=%d, activo=%d)", e.user_count, e.active_user);
    REVISAR(A.perfil(1, &p) && strcmp(p.nombre, "MALE") == 0 && p.victorias == 0, "MALE guardado en ranura 1");
    REVISAR(hud_tiene(&A, ">MALE"), "la barra muestra >MALE");
    imprimir_hud(&A);
}

/* N9 */ static void p_1vs1_local(void)
{
    EstadoJuego e0, e1;
    encender(&A, 0xFF);
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START);  /* 1 VS 1 */
    pulsar(&A, BTN_START);                        /* LOCAL -> elegir rival */
    REVISAR(leer(&A).menu_pag == P_LOCAL_P2 && hud_tiene(&A, "INVITADO"), "ofrece INVITADO como rival");
    pulsar(&A, BTN_START);
    e0 = leer(&A);
    REVISAR(e0.state == E_SERVE && e0.rol == R_LOCAL, "arranca 1 VS 1 LOCAL");
    A.c->botones = BTN_A; cuadros(10); A.c->botones = 0;
    e1 = leer(&A);
    REVISAR(e1.p2_y == e0.p2_y - 20, "el boton A sube la raqueta J2 (de %d a %d)", e0.p2_y, e1.p2_y);
    REVISAR(e1.p1_y == e0.p1_y, "la raqueta J1 no se mueve con A");
    REVISAR(A.c->hud_fuera == 0, "el nombre INVITADO cabe en el marcador (%u letras fuera de la rejilla)",
            (unsigned)A.c->hud_fuera);
    imprimir_hud(&A);
}

/* N10 */ static void p_1vs1_cable(void)
{
    EstadoJuego m0, m1, s;
    Lado *M, *S;
    uint32_t tonos_s;
    int n = conectar_1vs1();
    REVISAR(n >= 0, "las dos consolas deben conectarse en menos de 2 s");
    if (n < 0) return;
    M = maestro(); S = esclavo();
    REVISAR(leer(M).rol == R_MAESTRO && leer(S).rol == R_ESCLAVO, "una consola es maestro y la otra esclavo");
    REVISAR(hud_tiene(M, "TU") && hud_tiene(M, "P2") && hud_tiene(S, "P1") && hud_tiene(S, "TU"),
            "marcadores TU/P2 y P1/TU");
    m0 = leer(M);
    S->c->botones = BTN_UP; cuadros(10); S->c->botones = 0; cuadros(2);
    m1 = leer(M);
    REVISAR(m1.p2_y < m0.p2_y, "el UP del esclavo mueve la raqueta J2 en el maestro (%d -> %d)", m0.p2_y, m1.p2_y);
    pulsar(S, BTN_START);                        /* el esclavo tambien puede sacar */
    cuadros(20);
    m1 = leer(M); s = leer(S);
    REVISAR(m1.state == E_PLAY && s.state == E_PLAY, "ambas consolas en juego");
    REVISAR(abs(m1.ball_x - s.ball_x) <= 5 && abs(m1.ball_y - s.ball_y) <= 5,
            "la bola del esclavo sigue a la del maestro (M %d,%d  S %d,%d)", m1.ball_x, m1.ball_y, s.ball_x, s.ball_y);
    cuadros(40);                                 /* que terminen los sonidos de saque */
    tonos_s = S->c->tonos;
    M->bola(158, G_FIELD_TOP, 4, 0);             /* el maestro anota */
    cuadros(10);
    REVISAR(leer(S).score1 == 1 && hud_marcador(S, 1, 0), "el punto llega al marcador del esclavo");
    REVISAR(S->c->tonos > tonos_s, "el esclavo reproduce el sonido del punto que le manda el maestro");
    pulsar(S, BTN_START); cuadros(5);
    pulsar(M, BTN_START); cuadros(2);
    REVISAR(leer(S).state == E_PAUSE && hud_tiene(S, "PAUSA"), "la pausa del maestro llega al esclavo");
}

/* L1 */ static void p_bordes_raqueta(void)
{
    encender(&A, 0xFF);
    ir_a_partida_ia(&A);
    A.c->botones = BTN_UP; cuadros(100);
    REVISAR(leer(&A).p1_y == G_FIELD_TOP, "UP sostenido: la raqueta se detiene en el borde superior (%d)", leer(&A).p1_y);
    A.c->botones = BTN_DOWN; cuadros(100); A.c->botones = 0;
    REVISAR(leer(&A).p1_y == G_FIELD_BOTTOM - G_PADDLE_H, "DOWN sostenido: se detiene en el borde inferior (%d)",
            leer(&A).p1_y);
}

/* L2 */ static void p_bola_en_esquina(void)
{
    EstadoJuego e;
    encender(&A, 0xFF);
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    A.bola(80, G_FIELD_TOP, 2, -2);              /* contra el techo */
    cuadros(1); e = leer(&A);
    REVISAR(e.ball_vy > 0 && e.ball_y >= G_FIELD_TOP, "rebota en el techo");
    A.bola(80, G_FIELD_BOTTOM - G_BALL_S, 2, 2); /* contra el piso */
    cuadros(1); e = leer(&A);
    REVISAR(e.ball_vy < 0 && e.ball_y <= G_FIELD_BOTTOM - G_BALL_S, "rebota en el piso");
    A.bola(17, G_FIELD_TOP, -2, -2);             /* esquina sup. izq. junto a la raqueta */
    cuadros(3); e = leer(&A);
    REVISAR(e.ball_y >= G_FIELD_TOP && e.ball_y <= G_FIELD_BOTTOM - G_BALL_S, "en la esquina no se sale del campo");
}

/* L3 */ static void p_velocidad_maxima(void)
{
    EstadoJuego e;
    int i, vmax = 0;
    encender(&A, 0xFF);
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    for (i = 0; i < 40; i++) {                  /* 40 golpes seguidos */
        e = leer(&A);
        A.bola(17, (int16_t)(e.p1_y + 12), -3, 0);
        cuadros(1);
        e = leer(&A);
        if (abs(e.ball_vx) > vmax) vmax = abs(e.ball_vx);
    }
    REVISAR(vmax == e.vel_max_bola, "la bola acelera hasta el maximo de la dificultad y no mas (max %d, limite %d)",
            vmax, e.vel_max_bola);
}

/* L4 */ static void p_nombre_largo(void)
{
    EstadoJuego e;
    PerfilJugador p;
    encender(&A, 0xFF);
    agregar_usuario(&A, "ABCDEFGHI");          /* 9 letras */
    e = leer(&A);
    REVISAR(strcmp(e.nombres[1], "ABCDEFG") == 0, "solo se aceptan 7 letras (quedo '%s')", e.nombres[1]);
    REVISAR(A.perfil(1, &p) && strcmp(p.nombre, "ABCDEFG") == 0, "en la EEPROM tambien 7 letras");
    REVISAR(A.c->hud_fuera == 0, "el nombre de 7 letras + WINS cabe en 15 columnas");
}

/* L5 */ static void p_perfiles_llenos(void)
{
    EstadoJuego e;
    int i, vio_agregar = 0;
    encender(&A, 0xFF);
    agregar_usuario(&A, "ANA");
    agregar_usuario(&A, "LUIS");
    e = leer(&A);
    REVISAR(e.user_count == 3, "hay 3 perfiles (JUG1, ANA, LUIS)");
    for (i = 0; i < 6; i++) { pulsar(&A, BTN_RIGHT); if (hud_tiene(&A, "AGREGAR")) vio_agregar = 1; }
    REVISAR(!vio_agregar, "con las 3 ranuras llenas ya no se ofrece AGREGAR USR");
}

/* L6 */ static void p_cien_victorias(void)
{
    int k;
    encender(&A, 0xFF);
    agregar_usuario(&A, "ABCDEFG");               /* nombre de 7 letras */
    for (k = 0; k < 100; k++) {                   /* gana 100 partidas */
        A.c->botones = 0; cuadros(1);
        if (leer(&A).state == E_TITLE) ir_a_partida_ia(&A);
        if (leer(&A).state == E_SERVE) pulsar(&A, BTN_START);
        A.marcador(6, 0); A.bola(158, G_FIELD_TOP, 4, 0); cuadros(1);
        pulsar(&A, BTN_SELECT);                   /* volver al titulo */
    }
    REVISAR(leer(&A).victorias[1] == 100, "ABCDEFG tiene 100 victorias (%u)", (unsigned)leer(&A).victorias[1]);
    A.c->hud_fuera = 0;
    pulsar(&A, BTN_RIGHT); pulsar(&A, BTN_LEFT);  /* redibuja la barra de usuario */
    imprimir_hud(&A);
    REVISAR(A.c->hud_fuera == 0, "nombre de 7 letras + WINS:100 cabe en 15 columnas (%u letras fuera)",
            (unsigned)A.c->hud_fuera);
}

/* E1 */ static void p_cable_desconectado(void)
{
    int n;
    if (conectar_1vs1() < 0) { REVISAR(0, "no se pudo conectar"); return; }
    pulsar(&A, BTN_START); cuadros(5);
    A.c->cable = B.c->cable = 0;                  /* se cae el cable */
    for (n = 0; n < 200; n++) {
        if (leer(&A).state == E_LOST && leer(&B).state == E_LOST) break;
        cuadros(1);
    }
    REVISAR(n <= G_LINK_TIMEOUT + 5, "ambas detectan la desconexion en <= %d cuadros (fueron %d)",
            G_LINK_TIMEOUT + 5, n);
    REVISAR(hud_tiene(&A, "SIN CONEXION!") && hud_tiene(&B, "SIN CONEXION!"), "ambas muestran SIN CONEXION!");
    pulsar(&A, BTN_SELECT);
    REVISAR(leer(&A).state == E_TITLE && leer(&A).rol == R_CPU, "SELECT vuelve al titulo");
}

/* E2 */ static void p_ruido_en_linea(void)
{
    static const uint8_t basura[] = { 0x5A, 'S', 1, 2, 3, 0x5A, 0x5A, 'Z', 0xFF, 0x00, 0x5A, 'I', 7, 9, 0x00 };
    static const uint8_t mala_suma[] = { 0x5A, 'S', 4, 50, 50, 90, 90, 6, 6, 0, 0, 0, 0x00 };
    EstadoJuego s0, s1;
    Lado *S;
    unsigned i;
    /* ruido antes de conectar (mensajes del BIOS, cable que se mueve) */
    {
        int n = conectar_1vs1_con_ruido(basura, sizeof basura);
        REVISAR(n >= 0, "con ruido previo igual se conectan");
        if (n < 0) return;
    }
    S = esclavo();
    s0 = leer(S);
    for (i = 0; i < sizeof mala_suma; i++) S->c->rx[S->c->rx_fin++ % RX_MAX] = mala_suma[i];
    cuadros(1);
    s1 = leer(S);
    REVISAR(s1.score1 == s0.score1 && s1.score2 == s0.score2 && s1.state == s0.state,
            "un paquete con suma incorrecta se descarta (no cambia marcador ni estado)");
    cuadros(60);
    REVISAR(leer(S).state != E_LOST, "la partida sigue despues del ruido");
}

/* E3 */ static void p_sin_rival(void)
{
    encender(&A, 0xFF);
    usar_b = false;
    ir_a_cable(&A);
    cuadros(300);                                 /* 5 s sin nadie al otro lado */
    REVISAR(leer(&A).state == E_LINK_WAIT && hud_tiene(&A, "CONECTANDO..."), "sigue esperando sin bloquearse");
    pulsar(&A, BTN_SELECT);
    REVISAR(leer(&A).state == E_TITLE, "SELECT cancela y vuelve al titulo");
}

/* E4 */ static void p_eco_del_cable(void)
{
    encender(&A, 0xFF);
    usar_b = false;
    A.c->eco = 1;                                 /* TX unido a RX de la misma consola */
    ir_a_cable(&A);
    cuadros(300);
    REVISAR(leer(&A).state == E_LINK_WAIT, "no empieza una partida contra si misma");
}

/* E5 */ static void p_eeprom_corrupta(void)
{
    EstadoJuego e;
    int s;
    encender(&A, 0x00);                           /* EEPROM borrada con ceros: sin firmas */
    e = leer(&A);
    REVISAR(e.state == E_TITLE && e.user_count == 1 && strcmp(e.nombres[0], "JUG1") == 0,
            "EEPROM sin firma: se reinicializa y arranca con JUG1");
    /* firma valida pero nombre sin '\0' (13 letras 'Z') */
    memset(A.c->eeprom, 0xFF, EEPROM_BYTES);
    for (s = 0; s < 3; s++) {
        A.c->eeprom[0x40 + 0x20 * s] = 0xB8;
        memset(&A.c->eeprom[0x41 + 0x20 * s], 'Z', 13);
    }
    encender(&A, -1);
    e = leer(&A);
    REVISAR(e.user_count == 3 && strlen(e.nombres[0]) == 7, "nombre sin terminador se corta a 7 letras");
}

/* E6 */ static void p_eeprom_no_responde(void)
{
    EstadoJuego e;
    encender(&A, 0xFF);
    A.c->eeprom_falla = 1;                        /* I2C sin ACK */
    encender(&A, -1);
    A.c->eeprom_falla = 1;
    e = leer(&A);
    REVISAR(e.state == E_TITLE && e.user_count == 1, "sin EEPROM arranca igual, con JUG1 en RAM");
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    A.marcador(6, 0); A.bola(158, G_FIELD_TOP, 4, 0); cuadros(1);
    e = leer(&A);
    REVISAR(e.state == E_OVER && e.victorias[0] == 1, "se puede jugar y ganar sin EEPROM (victoria en RAM)");
}

/* N11 */ static void p_renombrar_perfil(void)
{
    EstadoJuego e;
    PerfilJugador p;
    encender(&A, 0xFF);
    /* Gana 1 partida con JUG1 para verificar que renombrar conserva victorias */
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    A.marcador(6, 0); A.bola(158, G_FIELD_TOP, 4, 0); cuadros(1);
    pulsar(&A, BTN_SELECT); /* vuelve al titulo */
    /* Abre PERFILES (opcion 3: DOWN x3 + START) */
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START);
    REVISAR(hud_tiene(&A, "PERFILES"), "debe abrir la pagina PERFILES");
    pulsar(&A, BTN_START);              /* selecciona JUG1 -> EDITAR PERFIL */
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START); /* RENOMBRAR -> teclado prellenado con JUG1 */
    /* Borra "JUG1" con B x4 y escribe "UNAL" */
    pulsar(&A, BTN_B); pulsar(&A, BTN_B); pulsar(&A, BTN_B); pulsar(&A, BTN_B);
    kb_f = kb_c = 0;
    tecla(&A, 'U'); tecla(&A, 'N'); tecla(&A, 'A'); tecla(&A, 'L');
    tecla_ok(&A);
    /* Reinicia consola conservando EEPROM y verifica persistencia */
    encender(&A, -1);
    e = leer(&A);
    REVISAR(e.user_count == 1 && strcmp(e.nombres[0], "UNAL") == 0 && e.victorias[0] == 1,
            "UNAL debe conservar 1 victoria tras reiniciar (nom='%s', wins=%u)",
            e.nombres[0], (unsigned)e.victorias[0]);
    REVISAR(A.perfil(0, &p) && strcmp(p.nombre, "UNAL") == 0 && p.victorias == 1,
            "EEPROM ranura 0 debe guardar UNAL con 1 victoria");
}

/* N12 */ static void p_borrar_y_agregar_perfil(void)
{
    EstadoJuego e;
    encender(&A, 0xFF);
    agregar_usuario(&A, "ANA");
    agregar_usuario(&A, "LUIS");
    REVISAR(leer(&A).user_count == 3, "3 perfiles llenos (JUG1, ANA, LUIS)");
    /* Entra a PERFILES -> selecciona ANA (indice 1) -> BORRAR -> SI */
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START);
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START); /* ANA */
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START); /* BORRAR */
    REVISAR(hud_tiene(&A, "BORRAR PERFIL?"), "debe pedir confirmacion para borrar");
    pulsar(&A, BTN_UP); pulsar(&A, BTN_START);   /* cursor empieza en NO -> UP a SI -> START */
    e = leer(&A);
    REVISAR(e.user_count == 2 && strcmp(e.nombres[0], "JUG1") == 0 && strcmp(e.nombres[1], "LUIS") == 0,
            "ANA borrado, quedan JUG1 y LUIS (count=%d)", e.user_count);
    REVISAR(hud_tiene(&A, "+AGREGAR USR"), "al liberar ranura reaparece +AGREGAR USR");
    /* Agrega "SOL" desde +AGREGAR USR (indice 2 en PERFILES) */
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START);
    kb_f = kb_c = 0;
    tecla(&A, 'S'); tecla(&A, 'O'); tecla(&A, 'L');
    tecla_ok(&A);
    encender(&A, -1);
    e = leer(&A);
    REVISAR(e.user_count == 3 && strcmp(e.nombres[1], "SOL") == 0,
            "SOL ocupa la ranura libre y persiste tras reiniciar (count=%d, [1]='%s')",
            e.user_count, e.nombres[1]);
}

/* N13 */ static void p_borrar_top3(void)
{
    HighScore top[MAX_SCORES];
    encender(&A, 0xFF);
    ir_a_partida_ia(&A); pulsar(&A, BTN_START);
    A.marcador(6, 0); A.bola(158, G_FIELD_TOP, 4, 0); cuadros(1);
    pulsar(&A, BTN_SELECT);
    REVISAR(A.top(top) && top[0].score == 1, "TOP 3 tiene 1 victoria antes de borrar");
    /* PERFILES -> BORRAR TOP 3 (JUG1=0, +AGREGAR=1, BORRAR TOP 3=2) -> SI */
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START);
    pulsar(&A, BTN_DOWN); pulsar(&A, BTN_DOWN); pulsar(&A, BTN_START);
    REVISAR(hud_tiene(&A, "BORRAR TOP 3?"), "debe pedir confirmacion para borrar TOP 3");
    pulsar(&A, BTN_UP); pulsar(&A, BTN_START);
    encender(&A, -1);
    REVISAR(A.top(top) && top[0].score == 0 && strcmp(top[0].nombre, "---") == 0,
            "TOP 3 limpio en EEPROM tras reiniciar");
}

/* F1 */ static void p_estres(void)
{
    uint32_t x = 12345u;
    int i, fuera_campo = 0, estados_malos = 0;
    encender(&A, 0xFF);
    usar_b = false;
    for (i = 0; i < 50000; i++) {                 /* ~14 minutos de juego a 60 Hz */
        EstadoJuego e;
        x = x * 1103515245u + 12345u;
        A.c->botones = (uint8_t)((x >> 16) & ((x >> 8) & 1u ? 0xFF : 0x0F));
        cuadros(1);
        e = leer(&A);
        if (e.state > E_LOST) estados_malos++;
        if (e.state == E_PLAY && (e.ball_y < G_FIELD_TOP || e.ball_y > G_FIELD_BOTTOM - G_BALL_S)) fuera_campo++;
        if (e.state == E_LINK_WAIT && (i % 500) == 0) pulsar(&A, BTN_SELECT);
    }
    REVISAR(estados_malos == 0, "nunca aparece un estado invalido");
    REVISAR(fuera_campo == 0, "la bola nunca sale del campo verticalmente (%d veces)", fuera_campo);
    REVISAR(A.c->hud_fuera == 0, "ningun texto se sale de la rejilla 15x15 (%u letras)", (unsigned)A.c->hud_fuera);
}

/* ============================ tabla ============================ */
typedef struct { const char *id, *tipo, *nombre; void (*f)(void); } Prueba;
static const Prueba pruebas[] = {
    { "N1",  "normal", "Arranque con EEPROM nueva",               p_arranque },
    { "N2",  "normal", "Partida contra la IA",                    p_partida_ia },
    { "N3",  "normal", "Rebote en la raqueta",                    p_rebote_raqueta },
    { "N4",  "normal", "Punto para la CPU",                       p_punto },
    { "N5",  "normal", "Fin de partida a 7 y victoria en EEPROM", p_fin_y_eeprom },
    { "N6",  "normal", "Victoria persiste tras reiniciar + TOP 3",p_persistencia },
    { "N7",  "normal", "Pausa y continuar",                       p_pausa },
    { "N8",  "normal", "Crear usuario con el teclado",            p_nuevo_usuario },
    { "N9",  "normal", "1 VS 1 local (botones A/B)",              p_1vs1_local },
    { "N10", "normal", "1 VS 1 por cable entre dos consolas",     p_1vs1_cable },
    { "N11", "normal", "Renombrar perfil en EEPROM (conserva wins)", p_renombrar_perfil },
    { "N12", "normal", "Borrar perfil y reusar ranura en EEPROM", p_borrar_y_agregar_perfil },
    { "N13", "normal", "Borrar tabla TOP 3 en EEPROM",            p_borrar_top3 },
    { "L1",  "limite", "Raqueta en los bordes",                   p_bordes_raqueta },
    { "L2",  "limite", "Bola en techo, piso y esquina",           p_bola_en_esquina },
    { "L3",  "limite", "Velocidad maxima de la bola",             p_velocidad_maxima },
    { "L4",  "limite", "Nombre de mas de 7 letras",               p_nombre_largo },
    { "L5",  "limite", "Tres perfiles llenos",                    p_perfiles_llenos },
    { "L6",  "limite", "Perfil con 100 victorias",                p_cien_victorias },
    { "E1",  "error",  "Cable desconectado en plena partida",     p_cable_desconectado },
    { "E2",  "error",  "Ruido y paquetes corruptos en la linea",  p_ruido_en_linea },
    { "E3",  "error",  "Nadie al otro lado del cable",            p_sin_rival },
    { "E4",  "error",  "Eco del propio cable (TX unido a RX)",    p_eco_del_cable },
    { "E5",  "error",  "EEPROM corrupta",                         p_eeprom_corrupta },
    { "E6",  "error",  "EEPROM que no responde (I2C)",            p_eeprom_no_responde },
    { "F1",  "estres", "50 000 cuadros con botones al azar",      p_estres },
};

int main(int argc, char **argv)
{
    size_t i, n = sizeof pruebas / sizeof pruebas[0];
    int pasan = 0;
    verboso = (argc > 1 && strcmp(argv[1], "-v") == 0);
    printf("Pruebas del Pong final (game.c de consola_cart_boot/pong)\n\n");
    for (i = 0; i < n; i++) {
        fallas_prueba = 0;
        usar_b = false;
        pruebas[i].f();
        printf("[%s] %-4s %-7s %s\n", fallas_prueba ? "FALLA" : "PASA ", pruebas[i].id, pruebas[i].tipo,
               pruebas[i].nombre);
        if (!fallas_prueba) pasan++;
    }
    printf("\nResultado: %d de %zu pruebas pasan\n", pasan, n);
    return pasan == (int)n ? 0 : 1;
}
