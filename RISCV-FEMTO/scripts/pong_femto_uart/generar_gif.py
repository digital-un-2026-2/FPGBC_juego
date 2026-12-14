from pathlib import Path
from PIL import Image

carpeta = Path("capturas_rapidas")
archivos = sorted(carpeta.glob("frame_*.png"))

if not archivos:
    raise SystemExit("No se encontraron frames")

frames = []

for archivo in archivos:

    imagen = Image.open(archivo).convert("RGB")

    # Ampliar la imagen sin perder el estilo pixelado
    imagen = imagen.resize(
        (640, 576),
        Image.Resampling.NEAREST
    )

    frames.append(imagen)

frames[0].save(
    "pong.gif",
    save_all=True,
    append_images=frames[1:],
    duration=100,
    loop=0,
    optimize=False
)

print("Frames utilizados:", len(frames))
print("Animacion generada: pong.gif")

