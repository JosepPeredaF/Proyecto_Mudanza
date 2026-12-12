import importlib.util
import os

# Se carga lambda/app.py por su ruta y con un nombre propio, porque gps/app.py
# tiene el mismo nombre de archivo y pytest lo confundiría.
_ruta = os.path.join(os.path.dirname(os.path.abspath(__file__)), "app.py")
_spec = importlib.util.spec_from_file_location("lambda_app", _ruta)
app = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(app)


def _debe_fallar(funcion, *argumentos, excepcion=ValueError):
    try:
        funcion(*argumentos)
    except excepcion:
        return
    raise AssertionError(f"{funcion.__name__} debio fallar con {excepcion.__name__}")


def test_punto_valido():
    assert app.validar_punto({"lat": -12.0, "lon": -77.0}, "origen") == (-12.0, -77.0)


def test_punto_fuera_de_rango():
    _debe_fallar(app.validar_punto, {"lat": 95, "lon": 0}, "origen")
    _debe_fallar(app.validar_punto, {"lat": 0, "lon": 181}, "destino")


def test_punto_no_numerico():
    _debe_fallar(app.validar_punto, {"lat": "12", "lon": 0}, "origen")
    _debe_fallar(app.validar_punto, {"lat": True, "lon": 0}, "origen")


def test_volumen_limites():
    assert app.validar_volumen(10) == 10.0
    _debe_fallar(app.validar_volumen, 0)
    _debe_fallar(app.validar_volumen, app.VOLUMEN_MAX_M3 + 1)


def test_distancia_estimada_lima_trujillo():
    distancia = app.distancia_estimada_km((-12.046, -77.043), (-8.111, -79.029))
    assert 400 < distancia < 700, distancia


def test_precio_con_tarifas_de_referencia():
    for variable in ("TARIFA_BASE", "TARIFA_KM", "TARIFA_M3"):
        os.environ.pop(variable, None)
    assert app.calcular_precio(10, 2) == 250.0


def _con_usuario(grupos, funcion):
    original = app._usuario
    app._usuario = lambda event: ("sub-1", set(grupos))
    try:
        funcion()
    finally:
        app._usuario = original


def test_rol_sin_permiso():
    _con_usuario({"empresa"}, lambda: _debe_fallar(
        app._autenticar, {}, {"cliente", "administrador"}, excepcion=app.Prohibido))


def test_rol_con_permiso():
    _con_usuario({"cliente"}, lambda: app._autenticar({}, {"cliente", "administrador"}))


def test_metodo_incorrecto():
    assert app._metodo_incorrecto({"httpMethod": "GET"}, "POST") is True
    assert app._metodo_incorrecto({"httpMethod": "post"}, "POST") is False


def test_cuerpo_debe_ser_objeto():
    _debe_fallar(app._cuerpo_json, {"body": "[]"})


def test_id_valido():
    assert app._id_valido("7") == 7
    _debe_fallar(app._id_valido, "0")
    _debe_fallar(app._id_valido, "abc")


if __name__ == "__main__":
    for nombre, funcion in list(globals().items()):
        if nombre.startswith("test_"):
            funcion()
            print("OK  ", nombre)
    print("todas las pruebas de lambda pasaron")
