# Pruebas en la consola (hardware)

Complementan las pruebas automáticas en el PC. Para cada una se graba un video
corto o se toma una foto, y se anota el resultado en la última columna.

| ID | Estímulo | Resultado esperado | Criterio de aprobación | Evidencia / resultado |
|---|---|---|---|---|
| H1 | Grabar `pong.fbi` en el cartucho con el grabador USB y encender la consola sin PC | La BIOS de LiteX encuentra la imagen en `0x20000000`, verifica el CRC y arranca Pong | Aparece el título `P O N G` sin usar `litex_term`, en menos de 5 s | |
| H2 | Encender con el cartucho borrado (o con una imagen con 1 byte cambiado) | La BIOS rechaza la imagen (CRC) y no salta a basura | La consola queda en la BIOS o en la espera de carga serial; no se cuelga mostrando basura | |
| H3 | Partida contra la IA hasta 7 | Juego completo, sonido en cada golpe | `GANASTE!` o `PERDISTE`; se oye el altavoz TC8002D | |
| H4 | Ganar una partida, apagar y encender | La victoria persiste en la EEPROM | `WINS` aumenta en 1 tras el reinicio | |
| H5 | 1 VS 1 por cable entre dos consolas (`--link`) | Se conectan y juegan | Ambas muestran `TU`; las raquetas se mueven en ambas pantallas | |
| H6 | Desconectar el cable a mitad de la partida | Ambas detectan la caída | `SIN CONEXION!` en las dos en unos 2 s | |
| H7 | Rueda de volumen `Vol+` / `Vol-` durante el juego | El volumen cambia | 9 niveles, del silencio al máximo | |
