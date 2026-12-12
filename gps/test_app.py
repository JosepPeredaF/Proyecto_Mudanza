import math
import os
import sys
import types

os.environ.setdefault("QUEUE_URL", "https://sqs.us-east-2.amazonaws.com/000000000000/prueba")
sys.path.insert(0, os.path.dirname(__file__))
# Las pruebas solo validan datos; no necesitan el SDK de AWS.
sys.modules["boto3"] = types.SimpleNamespace(client=lambda *a, **k: None)

import app  # noqa: E402


def valida(**cambios):
    datos = {"conductor_id": "C-001", "lat": -8.11, "lon": -79.02}
    datos.update(cambios)
    return app.validar_posicion(datos)


def test_posicion_valida():
    p = valida()
    assert p["conductor_id"] == "C-001"
    assert p["lat"] == -8.11
    assert p["lon"] == -79.02
    assert isinstance(p["recibido_en"], int)


def test_latitud_fuera_de_rango():
    assert valida(lat=91) is None
    assert valida(lat=-90.1) is None


def test_longitud_fuera_de_rango():
    assert valida(lon=181) is None


def test_conductor_vacio_o_muy_largo():
    assert valida(conductor_id="   ") is None
    assert valida(conductor_id="x" * 65) is None


def test_campo_faltante():
    assert app.validar_posicion({"lat": 1, "lon": 1}) is None


def test_valores_no_numericos():
    assert valida(lat="abc") is None


def test_nan_no_es_valido():
    assert valida(lat=math.nan) is None
    assert valida(lon=math.nan) is None
