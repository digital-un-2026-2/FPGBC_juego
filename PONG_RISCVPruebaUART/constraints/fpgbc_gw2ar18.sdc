# ============================================================================
# fpgbc_gw2ar18.sdc - Restricciones de reloj y dominios asincronos
# Top: pong_fpgbc_top (GW2AR-LV18EQ144PC8/I7)
# ============================================================================

# Reloj principal de sistema / CPU / UART / Botones / Timer (40.000 MHz)
create_clock -name clk40    -period 25.000000 [get_ports {clk40}]

# Relojes generados internamente para el controlador MIPI DSI (rPLL y OSC/10)
create_clock -name clk_byte -period 18.181818 [get_nets {u_phy.CLK_BYTE}]
create_clock -name clk_hs   -period  4.545455 [get_nets {u_phy.CLK_HS}]
create_clock -name pclk_110 -period  9.090909 [get_nets {u_phy.forwarded.PCLK_110}]
create_clock -name clk_wd   -period 32.258064 [get_nets {u_phy_sup.CLK_WD}]

# Dominios asincronos cubiertos por CDC explicito (DPX9B dual-clock, 2-FF/3-FF sync)
set_clock_groups -asynchronous \
    -group {clk40} \
    -group {clk_byte clk_hs pclk_110} \
    -group {clk_wd}
