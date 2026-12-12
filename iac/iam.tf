data "aws_iam_policy_document" "ecs_tasks_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ecs_task_execution" {
  name               = "${var.project}-${var.environment}-ecs-task-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume_role.json
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution" {
  role       = aws_iam_role.ecs_task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Roles de tarea: la aplicación usa estos roles. Las políticas se agregan
# cuando existan la cola y el secreto (paso 3).
resource "aws_iam_role" "rastreo_gps_task" {
  name               = "${var.project}-${var.environment}-rastreo-gps-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume_role.json
}

resource "aws_iam_role" "worker_gps_task" {
  name               = "${var.project}-${var.environment}-worker-gps-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume_role.json
}

resource "aws_iam_role_policy" "rastreo_gps_enviar" {
  name = "enviar-posiciones"
  role = aws_iam_role.rastreo_gps_task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["sqs:SendMessage"]
      Resource = aws_sqs_queue.gps.arn
    }]
  })
}

resource "aws_iam_role_policy" "worker_gps_leer" {
  name = "leer-posiciones"
  role = aws_iam_role.worker_gps_task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "sqs:ReceiveMessage",
        "sqs:DeleteMessage",
        "sqs:ChangeMessageVisibility",
        "sqs:GetQueueAttributes"
      ]
      Resource = aws_sqs_queue.gps.arn
    }]
  })
}
# El agente de ECS lee el token de Redis para inyectarlo en el contenedor de rastreo.
resource "aws_iam_role_policy" "ecs_leer_redis_auth" {
  name = "leer-token-redis"
  role = aws_iam_role.ecs_task_execution.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = aws_secretsmanager_secret.redis_auth.arn
      },
      {
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = aws_kms_key.redis.arn
      }
    ]
  })
}
