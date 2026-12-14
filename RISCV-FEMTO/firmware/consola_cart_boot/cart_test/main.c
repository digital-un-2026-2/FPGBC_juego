/*
 * cart_test - Diagnostico del cartucho desde la FemtoRV (cargar por litex_term).
 *
 *   litex_term /dev/ttyUSB0 --kernel=cart_test.bin
 *
 * Imprime:
 *   1. La cabecera del cartucho (titulo, tipo, checksum) leida normal y con
 *      D0..D7 invertidos. Dice cual de los dos ordenes es el correcto.
 *   2. Si hay un juego para la FemtoRV (descriptor FRV1 en 0x0150).
 *   3. El tiempo de espera minimo (t_acc) con el que la lectura es estable.
 *   4. Un volcado de los primeros 64 bytes.
 * Despues queda esperando teclas: 'd' vuelca otros 256 bytes, 'r' repite.
 */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#include <generated/csr.h>
#include <generated/mem.h>
#include <irq.h>
#include <libbase/uart.h>

#define CART ((volatile uint8_t *)CART_BASE)
#define CARTW ((volatile uint32_t *)CART_BASE)

static void config(unsigned t_acc, unsigned invertir)
{
    cart_config_write((t_acc << CSR_CART_CONFIG_T_ACC_OFFSET) |
                      (invertir << CSR_CART_CONFIG_INVERTIR_OFFSET));
}

static uint8_t checksum_cabecera(void)
{
    uint8_t s = 0;
    for (int a = 0x134; a <= 0x14C; a++)
        s = (uint8_t)(s - CART[a] - 1);
    return s;
}

static bool cabecera_ok(void)
{
    return checksum_cabecera() == CART[0x14D] && CART[0x147] != 0xFF;
}

static void mostrar_cabecera(void)
{
    printf("  titulo   : \"");
    for (int a = 0x134; a < 0x144; a++) {
        char c = (char)CART[a];
        if (c == 0) break;
        putchar((c >= 32 && c < 127) ? c : '.');
    }
    printf("\"\n  tipo     : 0x%02x  rom: 0x%02x  checksum: 0x%02x (calculado 0x%02x) %s\n",
           CART[0x147], CART[0x148], CART[0x14D], checksum_cabecera(),
           cabecera_ok() ? "OK" : "NO coincide");
    if (CARTW[0x150 / 4] == 0x31565246u)
        printf("  juego FemtoRV: %lu bytes -> 0x%08lx (entrada 0x%08lx)\n",
               (unsigned long)CARTW[0x154 / 4], (unsigned long)CARTW[0x158 / 4],
               (unsigned long)CARTW[0x15C / 4]);
    else
        printf("  sin descriptor FRV1 en 0x0150 (no es un juego para la FemtoRV)\n");
}

static void volcar(unsigned desde, unsigned n)
{
    for (unsigned a = desde; a < desde + n; a += 16) {
        printf("  %04x:", a);
        for (unsigned i = 0; i < 16; i++)
            printf(" %02x", CART[a + i]);
        printf("\n");
    }
}

static unsigned invertir_elegido = 0;

static void diagnostico(void)
{
    bool ok[2];

    printf("\n=== cart_test: cartucho en 0x%08lx ===\n", (unsigned long)CART_BASE);
    for (unsigned inv = 0; inv < 2; inv++) {
        config(20, inv);
        printf("\n[D0..D7 %s]\n", inv ? "INVERTIDOS" : "normales");
        mostrar_cabecera();
        ok[inv] = cabecera_ok();
    }
    if (ok[0] && !ok[1]) {
        invertir_elegido = 0;
        printf("\n=> El orden normal es el correcto (no usar --cart-invertir).\n");
    } else if (ok[1] && !ok[0]) {
        invertir_elegido = 1;
        printf("\n=> Los datos estan AL REVES: sintetizar con --cart-invertir.\n");
    } else if (!ok[0] && !ok[1]) {
        printf("\n=> Ninguna cabecera es valida: revisar cartucho puesto, OE (48), DIR (59) y /RD (62).\n");
    } else {
        printf("\n=> Ambas validas (cabecera simetrica?): se usa el orden normal.\n");
    }

    /* Tiempo de espera: referencia con t_acc = 20 y se baja hasta que falle */
    static uint32_t ref[256];
    config(20, invertir_elegido);
    for (int i = 0; i < 256; i++) ref[i] = CARTW[i];
    unsigned minimo = 20;
    for (int t = 19; t >= 0; t--) {
        bool igual = true;
        config((unsigned)t, invertir_elegido);
        for (int r = 0; r < 4 && igual; r++)
            for (int i = 0; i < 256; i++)
                if (CARTW[i] != ref[i]) { igual = false; break; }
        if (!igual) break;
        minimo = (unsigned)t;
    }
    printf("\nt_acc minimo estable: %u ciclos (%u ns). Recomendado: --cart-t-acc %u\n",
           minimo, minimo * 25, minimo + 3);
    config(minimo + 3 > 20 ? 20 : minimo + 3, invertir_elegido);

    printf("\nPrimeros 64 bytes:\n");
    volcar(0, 64);
    printf("\nTeclas: d = volcar 256 bytes mas, r = repetir diagnostico\n");
}

int main(void)
{
#ifdef CONFIG_CPU_HAS_INTERRUPT
    irq_setmask(0);
    irq_setie(1);
#endif
    uart_init();
    diagnostico();

    unsigned dir = 64;
    while (1) {
        if (!uart_read_nonblock())
            continue;
        char c = uart_read();
        if (c == 'd') { volcar(dir, 256); dir = (dir + 256) & 0xFFFF; }
        if (c == 'r') { dir = 64; diagnostico(); }
    }
    return 0;
}
