"""Descarga las dependencias de la capa de Lambda para Python 3.12 en Linux x86_64.

El resultado queda en lambda/capa/python y Terraform lo empaqueta como capa.
Se ejecuta en tu PC antes de terraform plan o apply, y en el pipeline.
"""

import pathlib
import shutil
import subprocess
import sys

raiz = pathlib.Path(__file__).resolve().parent.parent
destino = raiz / "lambda" / "capa" / "python"

if destino.exists():
    shutil.rmtree(destino)
destino.mkdir(parents=True)

subprocess.run(
    [
        sys.executable, "-m", "pip", "install", "--quiet", "--upgrade",
        "--target", str(destino),
        "--platform", "manylinux2014_x86_64",
        "--implementation", "cp",
        "--python-version", "3.12",
        "--only-binary=:all:",
        "-r", str(raiz / "lambda" / "requirements.txt"),
    ],
    check=True,
)
print(f"Capa lista en {destino}")
