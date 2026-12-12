# Rastreo GPS: escala por CPU.
resource "aws_appautoscaling_target" "rastreo_gps" {
  max_capacity       = var.rastreo_max_tareas
  min_capacity       = var.rastreo_min_tareas
  resource_id        = "service/${aws_ecs_cluster.main.name}/${aws_ecs_service.rastreo_gps.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

resource "aws_appautoscaling_policy" "rastreo_gps_cpu" {
  name               = "${var.project}-${var.environment}-rastreo-cpu"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.rastreo_gps.resource_id
  scalable_dimension = aws_appautoscaling_target.rastreo_gps.scalable_dimension
  service_namespace  = aws_appautoscaling_target.rastreo_gps.service_namespace

  target_tracking_scaling_policy_configuration {
    target_value = 60

    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }

    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
}

# Worker GPS: escala por mensajes pendientes en la cola.
resource "aws_appautoscaling_target" "worker_gps" {
  max_capacity       = var.worker_max_tareas
  min_capacity       = var.worker_min_tareas
  resource_id        = "service/${aws_ecs_cluster.main.name}/${aws_ecs_service.worker_gps.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

resource "aws_appautoscaling_policy" "worker_gps_cola" {
  name               = "${var.project}-${var.environment}-worker-cola"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.worker_gps.resource_id
  scalable_dimension = aws_appautoscaling_target.worker_gps.scalable_dimension
  service_namespace  = aws_appautoscaling_target.worker_gps.service_namespace

  target_tracking_scaling_policy_configuration {
    target_value = 100

    customized_metric_specification {
      metric_name = "ApproximateNumberOfMessagesVisible"
      namespace   = "AWS/SQS"
      statistic   = "Average"

      dimensions {
        name  = "QueueName"
        value = aws_sqs_queue.gps.name
      }
    }

    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
}
