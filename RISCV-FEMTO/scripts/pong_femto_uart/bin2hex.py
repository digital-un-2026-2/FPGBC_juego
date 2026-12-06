import sys
from pathlib import Path

RAM_SIZE = 32768

entrada = Path(sys.argv[1])
salida = Path(sys.argv[2])

data = entrada.read_bytes()

if len(data) > RAM_SIZE:
    raise ValueError("El firmware supera la memoria RAM")

data = data.ljust(RAM_SIZE, b"\x00")

with salida.open("w") as archivo:

    for i in range(0, len(data), 4):

        word = int.from_bytes(
            data[i:i+4],
            byteorder="little"
        )

        archivo.write(f"{word:08x}\n")

print(f"Archivo generado: {salida}")
