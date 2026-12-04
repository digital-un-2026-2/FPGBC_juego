/*
 * cart_boot.S - Arranque desde el cartucho (va en 0x0000 del cartucho).
 *
 * La BIOS de LiteX salta aqui (ROM_BOOT_ADDRESS = 0x2000_0000) cuando nadie
 * cargo un programa por litex_term. Este codigo corre directo del cartucho
 * (lento, pero son pocas instrucciones) y:
 *   1. Revisa el descriptor en 0x0150: "FRV1", tamano, destino y entrada.
 *   2. Copia el juego (desde 0x0200 del cartucho) a la RAM, cambiando de
 *      banco del MBC5 cada 16 KB si el juego es grande.
 *   3. Salta a la entrada del juego, que ya corre desde la RAM a toda velocidad.
 *
 * Imagen del cartucho (la arma empaquetar_cartucho.py):
 *   0x0000  este codigo (< 256 bytes)
 *   0x0100  cabecera estilo Game Boy (titulo, MBC5, tamano)
 *   0x0150  descriptor: 'F','R','V','1' | tamano | destino | entrada
 *   0x0200  juego.bin (el mismo archivo que se carga con litex_term)
 *
 * Si el descriptor no es valido se queda en un ciclo infinito (usar
 * cart_test por litex_term para ver que esta leyendo la consola).
 */
    .equ CART,      0x20000000
    .equ DESC,      0x150
    .equ PAYLOAD,   0x200
    .equ MAGIC,     0x31565246      /* "FRV1" en little-endian */

    .section .text.inicio, "ax"
    .globl _start
_start:
    li   s0, CART                   /* s0 = base del cartucho */
    li   t0, MAGIC
    lw   t1, DESC+0(s0)
    bne  t0, t1, fallo
    lw   s1, DESC+4(s0)             /* s1 = tamano del juego en bytes */
    lw   s2, DESC+8(s0)             /* s2 = destino en RAM */
    lw   s3, DESC+12(s0)            /* s3 = entrada */

    li   s4, PAYLOAD                /* s4 = desplazamiento lineal en el cartucho */
    add  s5, s4, s1                 /* s5 = fin */
    li   s6, 1                      /* s6 = banco actual del MBC5 (1 tras reset) */
    li   s7, 0x4000                 /* tamano de un banco */
    mv   a0, s2                     /* a0 = puntero destino */
    li   s8, CART+0x2000            /* s8 = registro de banco MBC5 (bits 7..0) */
    li   s9, CART+0x3000            /* s9 = registro de banco MBC5 (bit 8) */

copia:
    bgeu s4, s5, listo
    bltu s4, s7, banco0
    /* desplazamiento >= 16 KB: ventana 0x4000-0x7FFF con banco = off / 16K */
    srli t2, s4, 14
    beq  t2, s6, ventana
    sb   t2, 0(s8)                  /* MBC5: bits 7..0 del banco */
    srli t3, t2, 8
    sb   t3, 0(s9)                  /* MBC5: bit 8 del banco */
    mv   s6, t2
ventana:
    addi t3, s7, -1
    and  t3, s4, t3                 /* off % 16K */
    add  t3, t3, s7                 /* + 0x4000 */
    add  t3, t3, s0
    j    leer
banco0:
    add  t3, s4, s0
leer:
    lw   t5, 0(t3)
    sw   t5, 0(a0)
    addi a0, a0, 4
    addi s4, s4, 4
    j    copia

listo:
    /* Deja el MBC5 otra vez en el banco 1 (como tras un reset) */
    li   t2, 1
    sb   t2, 0(s8)
    sb   zero, 0(s9)
    jr   s3

fallo:
    j    fallo
