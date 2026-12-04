"""Junta las capturas .ppm de una carpeta en una sola imagen PNG (hoja de contacto).

    python pruebas/hoja.py pruebas/capturas/demo demo.png

Necesita Pillow:  pip install pillow
"""
import glob
import os
import sys

from PIL import Image, ImageDraw

carpeta, salida = sys.argv[1], sys.argv[2]
archivos = sorted(glob.glob(os.path.join(carpeta, "f*.ppm")))
if not archivos:
    sys.exit("no hay capturas en " + carpeta)

columnas = 6
filas = (len(archivos) + columnas - 1) // columnas
hoja = Image.new("RGB", (columnas * 172, filas * 170), (255, 255, 255))
pincel = ImageDraw.Draw(hoja)
for i, ruta in enumerate(archivos):
    x, y = (i % columnas) * 172 + 6, (i // columnas) * 170
    hoja.paste(Image.open(ruta), (x, y + 14))
    pincel.text((x, y), "cuadro " + str(int(os.path.basename(ruta)[1:6])), fill=(0, 0, 0))
hoja.save(salida)
print(len(archivos), "capturas ->", salida)
