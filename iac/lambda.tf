locals {
  funciones = {
    cotizar   = { prioridad = 20, timeout = 5 }
    reservar  = { prioridad = 30, timeout = 6 }
    consultar = { prioridad = 40, timeout = 3 }
  }

  variables_negocio = {
    DB_HOST               = aws_db_instance.primary.address
    DB_LECTURA_HOST       = aws_db_instance.lectura.address
    DB_NAME               = "mudanza"
    DB_SECRET_ARN         = aws_db_instance.primary.master_user_secret[0].secret_arn
    REDIS_HOST            = aws_elasticache_replication_group.main.primary_endpoint_address
    REDIS_SECRET_ARN      = aws_secretsmanager_secret.redis_auth.arn
    CALCULADORA           = aws_location_route_calculator.rutas.calculator_name
    COGNITO_USER_POOL_ID  = aws_cognito_user_pool.main.id
    COGNITO_APP_CLIENT_ID = aws_cognito_user_pool_client.app.id
  }
}

data "archive_file" "lambda" {
  type        = "zip"
  source_file = "${path.module}/../lambda/app.py"
  output_path = "${path.module}/build/lambda.zip"
}

resource "aws_iam_role" "lambda" {
  for_each = local.funciones
  name     = "${var.project}-${var.environment}-${each.key}-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_vpc" {
  for_each   = local.funciones
  role       = aws_iam_role.lambda[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_lambda_function" "fn" {
  #checkov:skip=CKV_AWS_115:Sin limite reservado para no frenar el escalado (RNF 04: 100 a 1,000 solicitudes por minuto)

  #checkov:skip=CKV_AWS_116:Invocacion sincrona desde el ALB: el error vuelve al cliente y la reserva no se confirma (RNF 01); un DLQ no aplica
  #checkov:skip=CKV_AWS_173:Variables sin credenciales (RNF 05); la contrasena vive en Secrets Manager y las variables se cifran con clave administrada
  #checkov:skip=CKV_AWS_272:Firma de codigo no es requisito de RNF; la integridad del codigo se controla con el repositorio y el pipeline
  #checkov:skip=CKV_AWS_50:Trazas X-Ray no son requisito de RNF; el rendimiento (RNF 03) se mide con metricas del ALB en CloudWatch

  for_each         = local.funciones
  function_name    = "${var.project}-${var.environment}-${each.key}"
  role             = aws_iam_role.lambda[each.key].arn
  handler          = "app.${each.key}"
  runtime          = "python3.12"
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  timeout          = each.value.timeout
  layers           = [aws_lambda_layer_version.dependencias.arn]

  environment {
    variables = local.variables_negocio
  }

  vpc_config {
    subnet_ids         = aws_subnet.private_app[*].id
    security_group_ids = [aws_security_group.lambda.id]
  }

  depends_on = [aws_iam_role_policy_attachment.lambda_vpc]
}

data "archive_file" "capa" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda/capa"
  output_path = "${path.module}/build/capa.zip"
}

resource "aws_lambda_layer_version" "dependencias" {
  layer_name          = "${var.project}-${var.environment}-dependencias"
  filename            = data.archive_file.capa.output_path
  source_code_hash    = data.archive_file.capa.output_base64sha256
  compatible_runtimes = ["python3.12"]
}

resource "aws_iam_role_policy" "lambda_secretos" {
  for_each = local.funciones
  name     = "leer-secretos"
  role     = aws_iam_role.lambda[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = [aws_db_instance.primary.master_user_secret[0].secret_arn, aws_secretsmanager_secret.redis_auth.arn]
      },
      {
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = [aws_kms_key.redis.arn]
      }
    ]
  })
}
