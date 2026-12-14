/*
 * plat_test.c - "Plataforma" de pruebas SIN ventana ni raylib.
 *
 * Corre el juego completo y, en vez de dibujar en pantalla, guarda capturas
 * .ppm. Los botones salen de un guion de texto. Se configura con variables
 * de entorno:
 *   TEST_FRAMES = cuantos cuadros correr (por defecto 600)
 *   TEST_SCRIPT = archivo de guion
 *   TEST_OUT    = carpeta donde dejar las capturas (por defecto .)
 *
 * Formato del guion (una orden por linea, # = comentario):
 *   <cuadro> <botones en hexadecimal>   desde ese cuadro se mantienen esos botones
 *   d <cuadro>                          guarda una captura en ese cuadro
 *   e <cada>                            guarda una captura cada <cada> cuadros
 * Botones: 01 derecha, 02 izquierda, 04 arriba, 08 abajo, 10 A, 20 B, 40 SELECT, 80 START
 */
#include <stdio.h>
#include <stdlib.h>
#include "gbshim.h"

static unsigned frame;
static struct { unsigned f; uint8_t b; } keys[1024];
static int      nkeys;
static unsigned dumps[512];
static int      ndump;
static unsigned every;
static uint8_t  cur;
static unsigned maxf = 600;
static const char *outdir = ".";

static void load_script(const char *path)
{
    char line[128];
    unsigned f, v;
    FILE *fp = fopen(path, "r");
    if (!fp) { fprintf(stderr, "no se pudo abrir el guion %s\n", path); exit(2); }
    while (fgets(line, sizeof line, fp)) {
        if (line[0] == '#' || line[0] == '\n') continue;
        if (line[0] == 'd' && sscanf(line + 1, "%u", &f) == 1 && ndump < 512) dumps[ndump++] = f;
        else if (line[0] == 'e' && sscanf(line + 1, "%u", &f) == 1) every = f;
        else if (sscanf(line, "%u %x", &f, &v) == 2 && nkeys < 1024) { keys[nkeys].f = f; keys[nkeys].b = (uint8_t)v; nkeys++; }
    }
    fclose(fp);
}

static void dump(const uint8_t *rgba)
{
    char name[256];
    FILE *fp;
    int i;
    snprintf(name, sizeof name, "%s/f%05u.ppm", outdir, frame);
    fp = fopen(name, "wb");
    if (!fp) return;
    fprintf(fp, "P6\n%d %d\n255\n", GB_W, GB_H);
    for (i = 0; i < GB_W * GB_H; i++) fwrite(rgba + i * 4, 1, 3, fp);
    fclose(fp);
}

void plat_init(void)
{
    const char *s;
    if ((s = getenv("TEST_FRAMES")) != NULL) maxf = (unsigned)atoi(s);
    if ((s = getenv("TEST_OUT"))    != NULL) outdir = s;
    if ((s = getenv("TEST_SCRIPT")) != NULL) load_script(s);
}

void plat_present(const uint8_t *rgba)
{
    int i;
    int want = (every && frame % every == 0);
    for (i = 0; i < ndump && !want; i++) if (dumps[i] == frame) want = 1;
    if (want) dump(rgba);

    frame++;
    for (i = 0; i < nkeys; i++) if (keys[i].f <= frame) cur = keys[i].b;
}

uint8_t plat_joypad(void)      { return cur; }
int     plat_should_quit(void) { return frame >= maxf; }
void    plat_shutdown(void)    { }
