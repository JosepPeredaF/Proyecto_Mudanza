resource "aws_ecs_task_definition" "rastreo_gps" {
  family                   = "${var.project}-${var.environment}-rastreo-gps"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.ecs_task_execution.arn
  task_role_arn            = aws_iam_role.rastreo_gps_task.arn

  container_definitions = jsonencode([
    {
      name                   = "rastreo-gps"
      image                  = "${aws_ecr_repository.app.repository_url}:${var.image_tag}"
      essential              = true
      readonlyRootFilesystem = true
      environment = [
        { name = "QUEUE_URL", value = aws_sqs_queue.gps.url },
        { name = "REDIS_HOST", value = aws_elasticache_replication_group.main.primary_endpoint_address }
      ]
      secrets      = [{ name = "REDIS_AUTH_TOKEN", valueFrom = aws_secretsmanager_secret.redis_auth.arn }]
      portMappings = [{ containerPort = 80, protocol = "tcp" }]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.rastreo_gps.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "rastreo-gps"
        }
      }
    }
  ])
}

resource "aws_ecs_service" "rastreo_gps" {
  name            = "rastreo-gps"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.rastreo_gps.arn
  desired_count   = 2
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = aws_subnet.private_app[*].id
    security_groups  = [aws_security_group.rastreo_gps.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.rastreo_gps.arn
    container_name   = "rastreo-gps"
    container_port   = 80
  }

  # El número de tareas lo maneja Auto Scaling.
  lifecycle {
    ignore_changes = [desired_count]
  }

  depends_on = [aws_lb_listener.http]
}
