"""Funciones de negocio: cotizar, reservar y consultar.

Cada funcion es un destino del balanceador (ALB) y recibe el evento HTTP del ALB.
psycopg, PyJWT y redis vienen en la capa de Lambda que arma scripts/build_layer.py.
boto3 ya viene incluido en el runtime de Python.
"""

import base64
import json
import math
import os

VOLUMEN_MAX_M3 = 100.0    # volumen maximo aceptado en una cotizacion
FACTOR_RUTA = 1.3         # factor de distancia vial sobre la distancia en linea recta
TIMEOUT_RUTA_S = 3        # RNF 03: si la ruta no responde en 3 s, se usa una estimacion
TIMEOUT_BD_S = 5          # RNF 01: si la base no responde en 5 s, la reserva no se confirma
TTL_CACHE_S = 60          # tiempo de vida de una consulta guardada en Redis
MONEDA = "PEN"

ROL_CLIENTE = "cliente"
ROL_EMPRESA = "empresa"
ROL_ADMIN = "administrador"

ESQUEMA = """
CREATE TABLE IF NOT EXISTS reservas (
    id BIGSERIAL PRIMARY KEY,
    cliente_sub TEXT NOT NULL,
    empresa_sub TEXT,
    origen_lat DOUBLE PRECISION NOT NULL,
    origen_lon DOUBLE PRECISION NOT NULL,
    destino_lat DOUBLE PRECISION NOT NULL,
    destino_lon DOUBLE PRECISION NOT NULL,
    volumen_m3 DOUBLE PRECISION NOT NULL,
    distancia_km DOUBLE PRECISION NOT NULL,
    precio NUMERIC(12, 2) NOT NULL,
    referencial BOOLEAN NOT NULL,
    estado TEXT NOT NULL DEFAULT 'confirmada',
    creada_en TIMESTAMPTZ NOT NULL DEFAULT now()
)
"""

COLUMNAS = (
    "id", "cliente_sub", "empresa_sub", "origen_lat", "origen_lon",
    "destino_lat", "destino_lon", "volumen_m3", "distancia_km", "precio",
    "referencial", "estado", "creada_en",
)

_memoria = {}  # clientes y secretos reutilizados entre invocaciones de la misma instancia


class SinAutorizacion(Exception):
    """Token ausente o no valido: responde 401."""


class Prohibido(Exception):
    """El rol del usuario no permite la operacion: responde 403."""


# ---------- HTTP ----------

def _respuesta(codigo, cuerpo):
    return {
        "statusCode": codigo,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(cuerpo, ensure_ascii=False),
    }


def _metodo_incorrecto(event, esperado):
    return event.get("httpMethod", "").upper() != esperado


def _cuerpo_json(event):
    crudo = event.get("body") or "{}"
    if event.get("isBase64Encoded"):
        crudo = base64.b64decode(crudo).decode("utf-8")
    datos = json.loads(crudo)
    if not isinstance(datos, dict):
        raise ValueError("el cuerpo debe ser un objeto JSON")
    return datos


def _cabecera(event, nombre):
    for clave, valor in (event.get("headers") or {}).items():
        if clave.lower() == nombre:
            return valor
    return None


# ---------- validacion ----------

def _numero(valor, nombre):
    if isinstance(valor, bool) or not isinstance(valor, (int, float)):
        raise ValueError(f"{nombre} debe ser numerico")
    if math.isnan(valor) or math.isinf(valor):
        raise ValueError(f"{nombre} debe ser un numero finito")
    return float(valor)


def validar_punto(punto, nombre):
    if not isinstance(punto, dict):
        raise ValueError(f"{nombre} debe tener lat y lon")
    lat = _numero(punto.get("lat"), f"{nombre}.lat")
    lon = _numero(punto.get("lon"), f"{nombre}.lon")
    if not -90 <= lat <= 90 or not -180 <= lon <= 180:
        raise ValueError(f"{nombre} esta fuera de rango")
    return lat, lon


def validar_volumen(valor):
    volumen = _numero(valor, "volumen_m3")
    if not 0 < volumen <= VOLUMEN_MAX_M3:
        raise ValueError(f"volumen_m3 debe estar entre 0 y {VOLUMEN_MAX_M3:g}")
    return volumen


def validar_cotizacion(datos):
    origen = validar_punto(datos.get("origen"), "origen")
    destino = validar_punto(datos.get("destino"), "destino")
    volumen = validar_volumen(datos.get("volumen_m3"))
    return origen, destino, volumen


def _id_valido(valor):
    try:
        numero = int(valor)
    except (TypeError, ValueError):
        raise ValueError("id debe ser un numero entero")
    if numero <= 0:
        raise ValueError("id debe ser mayor que cero")
    return numero


# ---------- calculo ----------

def distancia_estimada_km(origen, destino):
    """Distancia en linea recta con factor vial. Se usa si el servicio de rutas no responde."""
    radio_tierra_km = 6371.0
    lat1, lon1 = map(math.radians, origen)
    lat2, lon2 = map(math.radians, destino)
    a = (math.sin((lat2 - lat1) / 2) ** 2
         + math.cos(lat1) * math.cos(lat2) * math.sin((lon2 - lon1) / 2) ** 2)
    return 2 * radio_tierra_km * math.asin(math.sqrt(a)) * FACTOR_RUTA


def calcular_ruta(origen, destino):
    """Devuelve (distancia_km, referencial). referencial es True si se uso la estimacion."""
    try:
        respuesta = _cliente_location().calculate_route(
            CalculatorName=os.environ["CALCULADORA"],
            DeparturePosition=[origen[1], origen[0]],
            DestinationPosition=[destino[1], destino[0]],
            TravelMode="Truck",
            DistanceUnit="Kilometers",
        )
        return float(respuesta["Summary"]["Distance"]), False
    except Exception as error:
        print(f"ruta estimada por error del servicio de rutas: {error}")
        return distancia_estimada_km(origen, destino), True


def calcular_precio(distancia_km, volumen_m3):
    """Tarifas de referencia tomadas de variables de entorno; deben confirmarse antes de la entrega."""
    base = float(os.environ.get("TARIFA_BASE", "150"))
    por_km = float(os.environ.get("TARIFA_KM", "4"))
    por_m3 = float(os.environ.get("TARIFA_M3", "30"))
    return round(base + por_km * distancia_km + por_m3 * volumen_m3, 2)


# ---------- clientes de AWS y base de datos ----------

def _cliente_location():
    if "location" not in _memoria:
        import boto3
        from botocore.config import Config
        _memoria["location"] = boto3.client(
            "location",
            config=Config(
                connect_timeout=TIMEOUT_RUTA_S,
                read_timeout=TIMEOUT_RUTA_S,
                retries={"max_attempts": 1},
            ),
        )
    return _memoria["location"]


def _secreto(arn):
    if arn not in _memoria:
        import boto3
        _memoria[arn] = boto3.client("secretsmanager").get_secret_value(SecretId=arn)["SecretString"]
    return _memoria[arn]


def _conectar(host):
    import psycopg
    cred = json.loads(_secreto(os.environ["DB_SECRET_ARN"]))
    return psycopg.connect(
        host=host,
        port=5432,
        dbname=os.environ["DB_NAME"],
        user=cred["username"],
        password=cred["password"],
        connect_timeout=TIMEOUT_BD_S,
        sslmode="require",
        options="-c statement_timeout=5000",
    )


def _abrir(host):
    import psycopg
    try:
        return _conectar(host)
    except psycopg.OperationalError:
        # La contrasena de RDS rota periodicamente: se vuelve a leer el secreto una vez.
        _memoria.pop(os.environ["DB_SECRET_ARN"], None)
        return _conectar(host)


def _cache_redis():
    if "redis" not in _memoria:
        import redis
        _memoria["redis"] = redis.Redis(
            host=os.environ["REDIS_HOST"],
            port=6379,
            password=_secreto(os.environ["REDIS_SECRET_ARN"]),
            ssl=True,
            socket_connect_timeout=0.5,
            socket_timeout=0.5,
        )
    return _memoria["redis"]


# ---------- autenticacion y roles ----------

def _usuario(event):
    import jwt
    from jwt import PyJWKClient

    token = _cabecera(event, "authorization") or ""
    if not token.startswith("Bearer "):
        raise SinAutorizacion()
    token = token[len("Bearer "):]
    emisor = f"https://cognito-idp.{os.environ['AWS_REGION']}.amazonaws.com/{os.environ['COGNITO_USER_POOL_ID']}"
    if "jwks" not in _memoria:
        _memoria["jwks"] = PyJWKClient(f"{emisor}/.well-known/jwks.json", cache_keys=True)
    clave = _memoria["jwks"].get_signing_key_from_jwt(token).key
    reclamos = jwt.decode(token, clave, algorithms=["RS256"], issuer=emisor, options={"verify_aud": False})
    if reclamos.get("token_use") != "access" or reclamos.get("client_id") != os.environ["COGNITO_APP_CLIENT_ID"]:
        raise SinAutorizacion()
    return reclamos["sub"], set(reclamos.get("cognito:groups", []))


def _autenticar(event, roles):
    try:
        sub, grupos = _usuario(event)
    except SinAutorizacion:
        raise
    except Exception:
        raise SinAutorizacion()
    if not grupos.intersection(roles):
        raise Prohibido()
    return sub, grupos


def _puede_ver(reserva, sub, grupos):
    if ROL_ADMIN in grupos:
        return True
    if ROL_EMPRESA in grupos and reserva.get("empresa_sub") == sub:
        return True
    return reserva.get("cliente_sub") == sub


# ---------- reservas ----------

def _fila_a_dict(fila):
    datos = dict(zip(COLUMNAS, fila))
    datos["precio"] = float(datos["precio"])
    datos["distancia_km"] = round(datos["distancia_km"], 2)
    datos["creada_en"] = datos["creada_en"].isoformat()
    return datos


def _insertar_reserva(sub, empresa, origen, destino, volumen, distancia, precio, referencial):
    conexion = _abrir(os.environ["DB_HOST"])
    try:
        with conexion, conexion.cursor() as cur:
            cur.execute(ESQUEMA)
            cur.execute(
                """INSERT INTO reservas (cliente_sub, empresa_sub, origen_lat, origen_lon,
                       destino_lat, destino_lon, volumen_m3, distancia_km, precio, referencial)
                   VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                   RETURNING id, estado""",
                (sub, empresa, origen[0], origen[1], destino[0], destino[1],
                 volumen, distancia, precio, referencial),
            )
            nuevo_id, estado = cur.fetchone()
    finally:
        conexion.close()
    return {
        "id": nuevo_id,
        "estado": estado,
        "precio": precio,
        "distancia_km": round(distancia, 2),
        "referencial": referencial,
        "moneda": MONEDA,
    }


def _leer_reservas(condicion, parametros, limite):
    conexion = _abrir(os.environ["DB_LECTURA_HOST"])
    try:
        with conexion.cursor() as cur:
            cur.execute(
                f"SELECT {', '.join(COLUMNAS)} FROM reservas {condicion} ORDER BY id DESC LIMIT %s",
                (*parametros, limite),
            )
            return [_fila_a_dict(fila) for fila in cur.fetchall()]
    finally:
        conexion.close()


def _consultar_una(reserva_id):
    clave = f"reserva:{reserva_id}"
    try:
        guardada = _cache_redis().get(clave)
        if guardada:
            return json.loads(guardada)
    except Exception as error:
        print(f"Redis no disponible, se consulta la base: {error}")
    filas = _leer_reservas("WHERE id = %s", (reserva_id,), 1)
    if not filas:
        return None
    try:
        _cache_redis().setex(clave, TTL_CACHE_S, json.dumps(filas[0]))
    except Exception as error:
        print(f"no se pudo guardar en Redis: {error}")
    return filas[0]


def _listar(sub, grupos):
    if ROL_ADMIN in grupos:
        return _leer_reservas("", (), 50)
    return _leer_reservas("WHERE cliente_sub = %s OR empresa_sub = %s", (sub, sub), 50)


# ---------- operaciones (puntos de entrada) ----------

def cotizar(event, context):
    if _metodo_incorrecto(event, "POST"):
        return _respuesta(405, {"error": "metodo no permitido"})
    try:
        _autenticar(event, {ROL_CLIENTE, ROL_ADMIN})
        origen, destino, volumen = validar_cotizacion(_cuerpo_json(event))
    except SinAutorizacion:
        return _respuesta(401, {"error": "token no valido"})
    except Prohibido:
        return _respuesta(403, {"error": "sin permiso para cotizar"})
    except ValueError as error:
        return _respuesta(400, {"error": str(error)})

    distancia, referencial = calcular_ruta(origen, destino)
    precio = calcular_precio(distancia, volumen)
    return _respuesta(200, {
        "distancia_km": round(distancia, 2),
        "precio": precio,
        "moneda": MONEDA,
        "referencial": referencial,
    })


def reservar(event, context):
    if _metodo_incorrecto(event, "POST"):
        return _respuesta(405, {"error": "metodo no permitido"})
    try:
        sub, _ = _autenticar(event, {ROL_CLIENTE, ROL_ADMIN})
        datos = _cuerpo_json(event)
        origen, destino, volumen = validar_cotizacion(datos)
        empresa = datos.get("empresa_sub")
        if empresa is not None and (not isinstance(empresa, str) or len(empresa) > 128):
            raise ValueError("empresa_sub no es valido")
    except SinAutorizacion:
        return _respuesta(401, {"error": "token no valido"})
    except Prohibido:
        return _respuesta(403, {"error": "sin permiso para reservar"})
    except ValueError as error:
        return _respuesta(400, {"error": str(error)})

    # El precio se calcula en el servidor; el valor enviado por el cliente no se usa.
    distancia, referencial = calcular_ruta(origen, destino)
    precio = calcular_precio(distancia, volumen)
    try:
        reserva = _insertar_reserva(sub, empresa, origen, destino, volumen, distancia, precio, referencial)
    except Exception as error:
        print(f"no se pudo guardar la reserva: {error}")
        return _respuesta(503, {"error": "servicio no disponible, la reserva no fue confirmada"})
    return _respuesta(201, reserva)


def consultar(event, context):
    if _metodo_incorrecto(event, "GET"):
        return _respuesta(405, {"error": "metodo no permitido"})
    try:
        sub, grupos = _autenticar(event, {ROL_CLIENTE, ROL_EMPRESA, ROL_ADMIN})
        filtro = (event.get("queryStringParameters") or {}).get("id")
        reserva_id = _id_valido(filtro) if filtro is not None else None
    except SinAutorizacion:
        return _respuesta(401, {"error": "token no valido"})
    except Prohibido:
        return _respuesta(403, {"error": "sin permiso para consultar"})
    except ValueError as error:
        return _respuesta(400, {"error": str(error)})

    try:
        if reserva_id is None:
            return _respuesta(200, {"reservas": _listar(sub, grupos)})
        reserva = _consultar_una(reserva_id)
        if reserva is None or not _puede_ver(reserva, sub, grupos):
            return _respuesta(404, {"error": "reserva no encontrada"})
        return _respuesta(200, reserva)
    except Exception as error:
        print(f"consulta fallida: {error}")
        return _respuesta(503, {"error": "servicio no disponible, intenta de nuevo"})
