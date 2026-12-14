# Prueba corta del puente Wishbone -> cartucho (unos 10 us simulados, < 1 s real)
sim:
	iverilog -g2012 -o tb_cart_bus.vvp tb_cart_bus.v ../rtl/cart_bus_wb.v ../rtl/cart_bus_control.v ../rtl/cart_bus_datapath.v
	vvp tb_cart_bus.vvp
clean:
	rm -f tb_cart_bus.vvp
.PHONY: sim clean
