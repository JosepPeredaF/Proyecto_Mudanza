resource "aws_ecs_task_definition" "worker_gps" {
  family                   = "${var.project}-${var.environment}-worker-gps"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.ecs_task_execution.arn
  task_role_arn            = aws_iam_role.worker_gps_task.arn

  container_definitions = jsonencode([
    {
      name                   = "worker-gps"
      image                  = "${aws_ecr_repository.app.repository_url}:${var.image_tag}"
      essential              = true
      readonlyRootFilesystem = true
      environment = [
        { name = "WORKER_ROLE", value = "gps" },
        { name = "QUEUE_URL", value = aws_sqs_queue.gps.url },
        { name = "DB_HOST", value = aws_db_instance.primary.address },
        { name = "DB_NAME", value = "mudanza" },
        { name = "DB_SECRET_ARN", value = aws_db_instance.primary.master_user_secret[0].secret_arn }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.worker_gps.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "worker-gps"
        }
      }
    }
  ])
}

resource "aws_ecs_service" "worker_gps" {
  name            = "worker-gps"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.worker_gps.arn
  desired_count   = 2
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = aws_subnet.private_app[*].id
    security_groups  = [aws_security_group.worker_gps.id]
    assign_public_ip = false
  }

  # El número de tareas lo maneja Auto Scaling.
  lifecycle {
    ignore_changes = [desired_count]
  }
}
