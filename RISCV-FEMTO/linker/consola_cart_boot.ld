/* cart_boot.ld - El arranque vive en el cartucho (0x2000_0000) y debe caber
 * antes de la cabecera estilo Game Boy (0x100). */
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY { CART (rx) : ORIGIN = 0x20000000, LENGTH = 0x100 }
SECTIONS
{
    .text : { KEEP(*(.text.inicio)) *(.text .text.*) } > CART
    /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.note*) }
}
