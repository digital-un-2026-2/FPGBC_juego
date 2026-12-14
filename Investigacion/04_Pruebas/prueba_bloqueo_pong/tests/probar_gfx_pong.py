#!/usr/bin/env python3
"""Prueba de unidad del driver gfx corregido, sin FPGA ni cambios al repo."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

CSR = r'''#ifndef MOCK_CSR_H
#define MOCK_CSR_H
#include <stdint.h>
#define CSR_VIDEO_SCENE_STATUS_INIT_DONE_OFFSET 0
#define CSR_VIDEO_SCENE_STATUS_CMD_READY_OFFSET 4
#define CSR_VIDEO_SCENE_STATUS_COMMIT_PENDING_OFFSET 5
#define CSR_VIDEO_SCENE_SPRITE_CFG_ID_OFFSET 0
#define CSR_VIDEO_SCENE_SPRITE_CFG_PATTERN_OFFSET 2
#define CSR_VIDEO_SCENE_SPRITE_CFG_ENABLE_OFFSET 4
#define CSR_VIDEO_SCENE_SPRITE_CFG_X_OFFSET 5
#define CSR_VIDEO_SCENE_SPRITE_CFG_Y_OFFSET 13
#define CSR_VIDEO_SCENE_HUD_CFG_COL_OFFSET 0
#define CSR_VIDEO_SCENE_HUD_CFG_CHAR_OFFSET 4
uint32_t video_scene_status_read(void);
void video_scene_sprite_color_write(uint32_t);
void video_scene_sprite_cfg_write(uint32_t);
void video_scene_hud_cfg_write(uint32_t);
void video_scene_cmd_write(uint32_t);
void video_scene_mem_addr_write(uint32_t);
void video_scene_mem_data_write(uint32_t);
#endif
'''
TEST = r'''#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gfx.h"
#include <generated/csr.h>

#define INIT 1u
#define READY 16u
#define PENDING 32u
static unsigned mode, reads, writes, data_writes, commits, age;
static int in_flight;
static uint32_t last_status;

static void check(int ok, const char *what) {
    if (!ok) {
        fprintf(stderr, "FALLO: %s (lecturas=%u comandos=%u status=0x%02x fault=%u)\n",
                what, reads, writes, (unsigned)last_status, (unsigned)gfx_get_fault());
        exit(1);
    }
}
uint32_t video_scene_status_read(void) {
    ++reads;
    if (mode == 1) last_status = READY;                 /* panel no inicializado */
    else if (mode == 2) last_status = INIT;             /* no acepta comandos */
    else if (mode == 5) last_status = INIT|READY|PENDING; /* commit anterior atascado */
    else if (!in_flight) last_status = INIT|READY;
    else {
        ++age;
        if (mode == 4) last_status = INIT|PENDING;       /* sin acuse CDC */
        else if (age <= 2) last_status = INIT|PENDING;  /* CDC ocupado */
        else if (mode == 3 || age <= 5) last_status = INIT|READY|PENDING;
        else { last_status = INIT|READY; in_flight = 0; }
    }
    return last_status;
}
void video_scene_sprite_color_write(uint32_t v) { (void)v; ++data_writes; }
void video_scene_sprite_cfg_write(uint32_t v) { (void)v; ++data_writes; }
void video_scene_hud_cfg_write(uint32_t v) { (void)v; ++data_writes; }
void video_scene_mem_addr_write(uint32_t v) { (void)v; ++data_writes; }
void video_scene_mem_data_write(uint32_t v) { (void)v; ++data_writes; }
void video_scene_cmd_write(uint32_t v) {
    check((last_status & READY) != 0, "escritura sin CMD_READY");
    ++writes;
    if (v == 1) {
        check((last_status & PENDING) == 0, "COMMIT sobre otro pendiente");
        ++commits; in_flight = 1; age = 0;
    }
}
int main(int argc, char **argv) {
    check(argc == 2, "caso requerido");
    mode = (unsigned)atoi(argv[1]);
    if (mode == 0) {
        gfx_wait_panel_ready();
        gfx_sprite_set(0, 10, 20, GFX_PAT_INVADER, GFX_RGB(80,200,255), true);
        gfx_hud_putc(0, '0');
        gfx_commit(true);
        check(gfx_get_fault() == GFX_FAULT_NONE, "cuadro normal sin fallo");
        check(writes == 3 && commits == 1 && !in_flight && age >= 6,
              "espera acuse y publicacion completos");
        gfx_commit(false);
        check(in_flight && commits == 2, "commit asincrono");
        gfx_wait_vsync();
        check(!in_flight && !gfx_get_fault(), "fin de commit asincrono");
    } else {
        uint32_t expected;
        unsigned old_reads, old_writes, old_data;
        if (mode == 1) { gfx_wait_panel_ready(); expected = GFX_FAULT_PANEL; }
        else if (mode == 2) { gfx_sprite_set(0,0,0,0,0,true); expected = GFX_FAULT_COMMAND; }
        else { gfx_commit(true); expected = mode == 4 ? GFX_FAULT_COMMAND : GFX_FAULT_VSYNC; }
        check(gfx_get_fault() == expected, "codigo de fallo esperado");
        check(gfx_get_fault_status() == last_status, "estado CSR capturado");
        check(reads <= 32, "espera acotada en prueba");
        check(writes == ((mode == 3 || mode == 4) ? 1u : 0u), "cantidad de comandos antes del fallo");
        old_reads = reads; old_writes = writes; old_data = data_writes;
        gfx_sprite_set(0,0,0,0,0,true);
        gfx_hud_putc(0,'X');
        gfx_commit(true);
        check(reads == old_reads && writes == old_writes && data_writes == old_data,
              "no emitir comandos ni reintentar tras fallo persistente");
        check(gfx_get_fault() == expected, "primer fallo preservado");
    }
    printf("OK: caso %u, fallo=%u, lecturas=%u, comandos=%u\n", mode,
           (unsigned)gfx_get_fault(), reads, writes);
    return 0;
}
'''

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--lab', type=Path, default=Path.cwd(), help='carpeta prueba_bloqueo')
    p.add_argument('--cc', default='/usr/bin/gcc', help='compilador C NATIVO de Ubuntu')
    a = p.parse_args()
    sw = a.lab.resolve() / 'sw'
    if not (sw/'gfx.c').is_file() or not (sw/'gfx.h').is_file():
        p.error('No se encuentran sw/gfx.c y sw/gfx.h en --lab')
    cases = ['Normal: sprites, HUD, COMMIT y VSync', 'Panel sin inicializar',
             'CMD_READY no llega', 'VSync pendiente indefinidamente',
             'COMMIT sin acuse CDC', 'COMMIT anterior pendiente']
    with tempfile.TemporaryDirectory(prefix='pong-gfx-test-') as name:
        tmp = Path(name)
        (tmp/'generated').mkdir()
        (tmp/'generated/csr.h').write_text(CSR)
        (tmp/'test.c').write_text(TEST)
        exe = tmp/'test_gfx'
        subprocess.run([a.cc, '-std=c99', '-Wall', '-Wextra', '-Werror', '-O0',
                        '-DGFX_PANEL_POLL_LIMIT=8u', '-DGFX_CMD_POLL_LIMIT=8u',
                        '-DGFX_VSYNC_POLL_LIMIT=8u', '-I'+str(tmp), '-I'+str(sw),
                        str(sw/'gfx.c'), str(tmp/'test.c'), '-o', str(exe)], check=True)
        for i, title in enumerate(cases):
            print(f'[{i}] {title}', flush=True)
            subprocess.run([str(exe), str(i)], check=True, timeout=5)
    print('6/6 pruebas superadas. No se modificaron los archivos fuente ni el firmware.')
    print('Modelo CSR de software: no sustituye simulacion RTL ni prueba fisica.')

if __name__ == '__main__':
    main()
