import json


def _respuesta(codigo, cuerpo):
    return {
        "statusCode": codigo,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(cuerpo, ensure_ascii=False),
    }


# Las operaciones se implementan en el siguiente paso.

def cotizar(event, context):
    return _respuesta(501, {"mensaje": "cotizar pendiente"})


def reservar(event, context):
    return _respuesta(501, {"mensaje": "reservar pendiente"})


def consultar(event, context):
    return _respuesta(501, {"mensaje": "consultar pendiente"})