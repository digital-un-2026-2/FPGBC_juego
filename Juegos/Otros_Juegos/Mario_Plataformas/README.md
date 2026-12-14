# Mario Plataformas — Game Boy (Proyecto FPGBC)

Videojuego de plataformas en 2D desarrollado en **C** con la suite de desarrollo **GBDK-2020**, diseñado para su ejecución en hardware de Game Boy / Game Boy Color y consolas de hardware abierto implementadas sobre **FPGA** (proyecto universitario FPGBC).

---

## 1. Características Técnicas Implementadas y Verificadas

- **Selector de Nivel Interactivo:** Menú principal en español (`ELIGE TU NIVEL`), selector visual con gema y 3 niveles distintos.
- **Arquitectura de 3 Niveles (96×16 tiles / 768×128 px):**
  - *Nivel 1 (Pradera e Islas):* plataformas escalonadas, saltos de aprendizaje, abismos y patrullas enemigas.
  - *Nivel 2 (Fortaleza y Torres):* estructuras escalonadas con desniveles suaves de máximo 1 tile (8 px) franqueables mediante salto.
  - *Nivel 3 (Desafío de Abismos y Precisión):* plataformas intermedias sobre el vacío que requieren saltos precisos.
- **Motor Físico:** Gravedad progresiva con aritmética de punto fijo subpíxel, impulso de salto parabólico y resolución de colisiones AABB contra el mapa de fondo.
- **Enemigos y Combate:** Gravedad real para enemigos (aterrizan en plataformas), rebote frontal con muros/escalones, patrullaje horizontal y disparo de proyectil con botón `A`.
- **Coleccionables, HUD y Audio:** Gemas coleccionables registradas mediante máscara de bits en WRAM (`[Gema] x [00]`) y motor de audio chiptune nativo (salto, disparo, moneda, muerte y victoria).
- **Flujo completo:** Pantallas `FIN DEL JUEGO` y `VICTORIA`, reintento con `START` y retorno al menú con `B`.

---

## 2. Estructura de Carpetas

```text
Mario_Plataformas/
├── README.md                 # Documentación del juego
├── mario_plataformas.gb      # ROM lista para ejecutar (32 KB)
├── src/                      # Código fuente y datos de niveles
│   ├── juego_completo.c
│   ├── Mapa.c / Mapa.h
│   ├── Tile1.c / Tile1.h
│   ├── Tile2.c / Tile2.h
│   └── niveles/
│       └── NivelesData.c / NivelesData.h
├── assets/                   # Proyectos GBTD originales (.gbr) y vistas previas de niveles
│   ├── Mapa.gbr / Tile1.gbr / Tile2.gbr
│   └── preview/nivel_1.png, nivel_2.png, nivel_3.png
└── tools/                    # Scripts de compilación y generación de niveles
    ├── compile.bat
    └── make_todos_niveles.py
```

---

## 3. Controles

| Acción | Control Game Boy | Tecla en BGB (Estándar) |
| :--- | :--- | :--- |
| **Menú: Cambiar nivel** | D-Pad Arriba / Abajo | Flechas Arriba / Abajo |
| **Menú: Iniciar nivel** | `A` / `START` | `S` / `Z` / `Enter` |
| **Mover personaje** | D-Pad Izquierda / Derecha | Flechas Izquierda / Derecha |
| **Saltar** | `B` / D-Pad Arriba | `A` / `X` / Flecha Arriba |
| **Disparar proyectil** | `A` | `S` / `Z` |
| **Fin de partida: Reintentar / Volver** | `START` / `B` (`SELECT`) | `Enter` / `A` (`Espacio`) |

---

## 4. Compilación, Pruebas y Vistas Previas

- **Ejecutar:** abrir [`mario_plataformas.gb`](mario_plataformas.gb) en **BGB** o **mGBA**.
- **Compilar desde fuente:** ejecutar [`tools/compile.bat`](tools/compile.bat) (usa GBDK-2020 y genera `mario_plataformas.gb`).
- **Suite de pruebas PyBoy (13/13 PASS):** ver [`../../../Investigacion/04_Pruebas/mario_pyboy/test_completo.py`](../../../Investigacion/04_Pruebas/mario_pyboy/test_completo.py) y las capturas en [`../../../Investigacion/05_Resultados/mario_pruebas_capturas/01_menu_seleccion_espanol.png`](../../../Investigacion/05_Resultados/mario_pruebas_capturas/01_menu_seleccion_espanol.png).

| Nivel 1 | Nivel 2 | Nivel 3 |
| :---: | :---: | :---: |
| ![Nivel 1](assets/preview/nivel_1.png) | ![Nivel 2](assets/preview/nivel_2.png) | ![Nivel 3](assets/preview/nivel_3.png) |
