/*
 * test_cpu_mem.c - Firmware minimo RV32I de verificacion para Etapa 2
 *                  (FemtoRV32 Quark UN IRQ + BSRAM interna 32 KiB)
 *
 * Verifica de forma determinista y observable en BSRAM:
 *   Bit 0 (0x01): Operaciones aritmeticas, logicas y desplazamientos (ADD/SUB/AND/OR/XOR/SLT/SLL/SRL/SRA)
 *   Bit 1 (0x02): Saltos condicionales, bucles, llamadas a funciones y uso de pila (SP/RA)
 *   Bit 2 (0x04): Escritura/lectura de palabras de 32 bits (SW/LW) en BSRAM
 *   Bit 3 (0x08): Escritura/lectura por byte (SB/LB/LBU) con extension de signo
 *   Bit 4 (0x10): Escritura/lectura por media palabra (SH/LH/LHU) con extension de signo
 *   Bit 5 (0x20): Secciones .data (incluyendo reset en caliente), .bss y contador CSR rdcycle
 *
 * Bloque de resultados en BSRAM fija: 0x0000_7800 .. 0x0000_781F (8 palabras)
 * Registro de estado/firma externa:   0x0043_0000 (0xC0DE_003F = PASS, 0xDEAD_xxxx = FAIL)
 */
#include <stdint.h>

#define STATUS_REG   (*(volatile uint32_t *)0x00430000u)
#define RESULT_BASE  ((volatile uint32_t *)0x00007800u)
#define SCRATCH_BASE ((volatile uint8_t  *)0x00007840u)

#define MAGIC_PONG   0x504F4E47u  /* "PONG" */

/* Variables en .data (inicializada) y .bss (cero) */
static uint32_t g_init_data = 0x13579BDFu;
static uint32_t g_bss_array[8];

/* Funcion no-inline para ejercitar JAL/JALR y guardado en pila */
__attribute__((noinline))
static uint32_t sum_range(uint32_t n)
{
    if (n == 0u) return 0u;
    return n + sum_range(n - 1u);
}

__attribute__((noinline))
static int32_t arithmetic_probe(int32_t a, int32_t b)
{
    int32_t  s1 = (a + b) - (a ^ b);
    uint32_t u1 = ((uint32_t)a << 3) | ((uint32_t)b >> 2);
    int32_t  s2 = (-64) >> 2;  /* SRA: debe dar -16 */
    return s1 + (int32_t)(u1 & 0xFFu) + s2;
}

static inline uint32_t read_cycle(void)
{
    uint32_t c;
    __asm__ volatile ("rdcycle %0" : "=r"(c));
    return c;
}

int main(void)
{
    uint32_t pass_mask = 0u;
    uint32_t errors    = 0u;
    uint32_t c0        = read_cycle();

    /* --- Prueba 0: Aritmetica, logica y desplazamientos --- */
    {
        int32_t r = arithmetic_probe(25, 12);
        /*
         * (25 + 12) - (25 ^ 12) = 37 - 21 = 16
         * ((25 << 3) | (12 >> 2)) & 0xFF = (200 | 3) & 0xFF = 203
         * (-64 >> 2) = -16
         * Total = 16 + 203 - 16 = 203
         */
        int32_t  neg = -5;
        uint32_t cmp_ok = (neg < 3) && ((uint32_t)neg > 3u); /* SLT vs SLTU */
        if (r == 203 && cmp_ok) {
            pass_mask |= (1u << 0);
        } else {
            errors++;
        }
    }

    /* --- Prueba 1: Bucles, saltos y recursion sobre pila --- */
    uint32_t sum20 = sum_range(20u); /* 20*21/2 = 210 */
    {
        uint32_t iter = 0u;
        for (uint32_t i = 1u; i <= 20u; i++) {
            iter += i;
        }
        if (sum20 == 210u && iter == 210u) {
            pass_mask |= (1u << 1);
        } else {
            errors++;
        }
    }

    /* --- Prueba 2: Accesos de palabra completa (SW / LW) en BSRAM --- */
    {
        volatile uint32_t *wptr = (volatile uint32_t *)(SCRATCH_BASE + 0x00u);
        wptr[0] = 0xDEADBEEFu;
        wptr[1] = 0x12345678u;
        wptr[2] = 0xA5A55A5Au;
        if (wptr[0] == 0xDEADBEEFu &&
            wptr[1] == 0x12345678u &&
            wptr[2] == 0xA5A55A5Au) {
            pass_mask |= (1u << 2);
        } else {
            errors++;
        }
    }

    /* --- Prueba 3: Accesos por byte (SB / LB / LBU) en los 4 bancos --- */
    uint32_t byte_word = 0u;
    {
        volatile uint8_t  *bptr = (volatile uint8_t  *)(SCRATCH_BASE + 0x10u);
        volatile int8_t   *sptr = (volatile int8_t   *)(SCRATCH_BASE + 0x10u);
        volatile uint32_t *wptr = (volatile uint32_t *)(SCRATCH_BASE + 0x10u);

        *wptr   = 0x00000000u;
        bptr[0] = 0x11u;
        bptr[1] = 0x22u;
        bptr[2] = 0x80u; /* negativo en complemento a 2 (-128) */
        bptr[3] = 0x44u;
        byte_word = *wptr; /* esperado: 0x44802211 */

        int32_t  lb_val  = (int32_t)sptr[2];  /* debe extender signo a -128 */
        uint32_t lbu_val = (uint32_t)bptr[2]; /* debe ser 128 */

        if (byte_word == 0x44802211u && lb_val == -128 && lbu_val == 128u) {
            pass_mask |= (1u << 3);
        } else {
            errors++;
        }
    }

    /* --- Prueba 4: Accesos por media palabra (SH / LH / LHU) --- */
    uint32_t half_word = 0u;
    {
        volatile uint16_t *hptr = (volatile uint16_t *)(SCRATCH_BASE + 0x20u);
        volatile int16_t  *shpt = (volatile int16_t  *)(SCRATCH_BASE + 0x20u);
        volatile uint32_t *wptr = (volatile uint32_t *)(SCRATCH_BASE + 0x20u);

        *wptr   = 0x00000000u;
        hptr[0] = 0x8001u; /* -32767 con signo */
        hptr[1] = 0xCAFEu;
        half_word = *wptr; /* esperado: 0xCAFE8001 */

        int32_t  lh_val  = (int32_t)shpt[0];
        uint32_t lhu_val = (uint32_t)hptr[0];

        if (half_word == 0xCAFE8001u && lh_val == -32767 && lhu_val == 0x8001u) {
            pass_mask |= (1u << 4);
        } else {
            errors++;
        }
    }

    /* --- Prueba 5: .data, .bss y CSR rdcycle --- */
    uint32_t bss_ok  = 1u;
    uint32_t data_ok = (g_init_data == 0x13579BDFu);
    g_init_data += 1u; /* queda en 0x13579BE0; un reset en caliente debe restaurarlo a 0x13579BDF */

    for (uint32_t i = 0u; i < 8u; i++) {
        if (g_bss_array[i] != 0u) bss_ok = 0u;
        g_bss_array[i] = 0x100u + i;
    }

    uint32_t c1 = read_cycle();
    uint32_t cycle_delta = c1 - c0;

    if (data_ok && bss_ok && cycle_delta > 100u) {
        pass_mask |= (1u << 5);
    } else {
        errors++;
    }

    /* Escribir bloque de resultados verificable en BSRAM (0x0000_7800) */
    RESULT_BASE[0] = MAGIC_PONG;
    RESULT_BASE[1] = pass_mask;
    RESULT_BASE[2] = sum20;
    RESULT_BASE[3] = byte_word;
    RESULT_BASE[4] = half_word;
    RESULT_BASE[5] = cycle_delta;
    RESULT_BASE[6] = g_init_data;
    RESULT_BASE[7] = errors;

    /* Señalizar resultado final en registro externo */
    if (errors == 0u && pass_mask == 0x3Fu) {
        STATUS_REG = 0xC0DE0000u | pass_mask;
    } else {
        STATUS_REG = 0xDEAD0000u | (errors & 0xFFFFu);
    }

    while (1) {
        /* Mantener ejecucion estable tras finalizar */
    }
}
