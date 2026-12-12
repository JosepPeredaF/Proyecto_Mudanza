resource "aws_lb" "main" {
  #checkov:skip=CKV_AWS_91:Logs de acceso no son requisito de RNF; la disponibilidad (RNF 02) se monitorea con alarmas de 5xx en CloudWatch

  #checkov:skip=CKV2_AWS_20:Sin dominio no hay certificado ACM; HTTP es excepcion documentada al RNF 05 (cifrado en transito)
  #checkov:skip=CKV2_AWS_28:Conductores envian GPS directo al ALB (RNF 04); WAF regional en el ALB por confirmar

  #checkov:skip=CKV_AWS_150:RNF 06 (integridad de datos): proteccion contra borrado solo en prod; en dev se permite destruir para cerrar costos
  name                       = "${var.project}-${var.environment}-alb"
  load_balancer_type         = "application"
  security_groups            = [aws_security_group.alb.id]
  subnets                    = aws_subnet.public[*].id
  enable_deletion_protection = var.enable_deletion_protection
  drop_invalid_header_fields = true
}

resource "aws_lb_target_group" "rastreo_gps" {
  #checkov:skip=CKV_AWS_378:Trafico interno ALB-tareas en HTTP; excepcion documentada al RNF 05 por falta de dominio y certificado

  name        = "${var.project}-${var.environment}-rastreo-gps"
  port        = 80
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = aws_vpc.myvpc.id

  health_check {
    path = "/"
  }
}

resource "aws_lb_target_group" "lambda" {
  for_each    = local.funciones
  name        = "${var.project}-${var.environment}-${each.key}"
  target_type = "lambda"
}

resource "aws_lb_target_group_attachment" "lambda" {
  for_each         = local.funciones
  target_group_arn = aws_lb_target_group.lambda[each.key].arn
  target_id        = aws_lambda_function.fn[each.key].arn
  depends_on       = [aws_lambda_permission.alb]
}

resource "aws_lambda_permission" "alb" {
  for_each      = local.funciones
  statement_id  = "AllowALB-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.fn[each.key].function_name
  principal     = "elasticloadbalancing.amazonaws.com"
  source_arn    = aws_lb_target_group.lambda[each.key].arn
}

resource "aws_lb_listener" "http" {
  #checkov:skip=CKV_AWS_103:Listener HTTP sin certificado por falta de dominio; excepcion documentada al RNF 05

  #checkov:skip=CKV_AWS_2:Sin dominio no hay certificado ACM; excepcion documentada al RNF 05 (cifrado en transito)
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "Ruta no encontrada"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_rule" "rastreo_gps" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.rastreo_gps.arn
  }

  condition {
    path_pattern {
      values = ["/gps*"]
    }
  }
}

resource "aws_lb_listener_rule" "lambda" {
  for_each     = local.funciones
  listener_arn = aws_lb_listener.http.arn
  priority     = each.value.prioridad

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.lambda[each.key].arn
  }

  condition {
    path_pattern {
      values = ["/api/${each.key}*"]
    }
  }
}