"""Servicios de rastreo GPS.

Un mismo código sirve para dos roles, según la variable WORKER_ROLE:
- Sin WORKER_ROLE: servidor HTTP que recibe POST /gps y envía la posición a SQS.
- WORKER_ROLE=gps: consumidor que lee la cola SQS y registra cada posición.
Los mensajes que fallan se devuelven a la cola; tras 3 intentos SQS los manda a la DLQ.
"""

import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import boto3

QUEUE_URL = os.environ["QUEUE_URL"]
REGION = os.environ.get("AWS_REGION", "us-east-2")
PUERTO = int(os.environ.get("PUERTO", "80"))
MAX_CUERPO = 1024

sqs = boto3.client("sqs", region_name=REGION)


def log(mensaje):
    print(mensaje, flush=True)


def validar_posicion(datos):
    """Devuelve la posición normalizada, o None si los datos no son válidos."""
    try:
        conductor = str(datos["conductor_id"]).strip()
        lat = float(datos["lat"])
        lon = float(datos["lon"])
    except (KeyError, TypeError, ValueError):
        return None
    if not conductor or len(conductor) > 64:
        return None
    if not (-90 <= lat <= 90) or not (-180 <= lon <= 180):
        return None
    return {"conductor_id": conductor, "lat": lat, "lon": lon, "recibido_en": int(time.time())}


class Servidor(BaseHTTPRequestHandler):
    server_version = "rastreo-gps"

    def _responder(self, codigo, cuerpo):
        datos = json.dumps(cuerpo).encode()
        self.send_response(codigo)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(datos)))
        self.end_headers()
        self.wfile.write(datos)

    def do_GET(self):
        # Health check del ALB.
        if self.path == "/":
            self._responder(200, {"estado": "ok"})
        else:
            self._responder(404, {"error": "Ruta no encontrada"})

    def do_POST(self):
        if self.path.split("?")[0] != "/gps":
            self._responder(404, {"error": "Ruta no encontrada"})
            return
        longitud = int(self.headers.get("Content-Length", "0") or 0)
        if longitud <= 0 or longitud > MAX_CUERPO:
            self._responder(413, {"error": "Cuerpo vacío o demasiado grande"})
            return
        try:
            datos = json.loads(self.rfile.read(longitud))
        except json.JSONDecodeError:
            self._responder(400, {"error": "JSON inválido"})
            return
        posicion = validar_posicion(datos) if isinstance(datos, dict) else None
        if posicion is None:
            self._responder(400, {"error": "Datos de posición inválidos"})
            return
        try:
            sqs.send_message(QueueUrl=QUEUE_URL, MessageBody=json.dumps(posicion))
        except Exception as error:  # noqa: BLE001
            log(f"error enviando a SQS: {error}")
            self._responder(503, {"error": "Servicio no disponible, reintente"})
            return
        self._responder(202, {"estado": "aceptado"})

    def log_message(self, formato, *args):
        # Evita registrar cada petición con IP; el ALB ya guarda sus accesos.
        return


def correr_servidor():
    log(f"rastreo-gps escuchando en el puerto {PUERTO}")
    ThreadingHTTPServer(("0.0.0.0", PUERTO), Servidor).serve_forever()


def correr_worker():
    log("worker-gps leyendo la cola")
    while True:
        respuesta = sqs.receive_message(
            QueueUrl=QUEUE_URL,
            MaxNumberOfMessages=10,
            WaitTimeSeconds=20,
        )
        for mensaje in respuesta.get("Messages", []):
            try:
                posicion = validar_posicion(json.loads(mensaje["Body"]))
            except json.JSONDecodeError:
                posicion = None
            if posicion is None:
                # No se borra: SQS lo reintenta y, tras 3 intentos, lo manda a la DLQ.
                log("mensaje inválido, se deja en la cola para la DLQ")
                continue
            # Pendiente: guardar en PostgreSQL. Por ahora se registra en CloudWatch Logs.
            log(f"posicion {posicion['conductor_id']} lat={posicion['lat']} lon={posicion['lon']}")
            sqs.delete_message(QueueUrl=QUEUE_URL, ReceiptHandle=mensaje["ReceiptHandle"])


if __name__ == "__main__":
    if os.environ.get("WORKER_ROLE") == "gps":
        correr_worker()
    else:
        correr_servidor()
    sys.exit(0)
