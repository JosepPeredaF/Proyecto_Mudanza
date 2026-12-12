resource "aws_security_group" "alb" {
  #checkov:skip=CKV_AWS_260:Acceso publico al ALB necesario para cotizar, reservar y rastrear (RNF 02); sin dominio para HTTPS

  name        = "${var.project}-${var.environment}-alb-sg"
  description = "Trafico web hacia el balanceador"
  vpc_id      = aws_vpc.myvpc.id

  ingress {
    description = "HTTP desde internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Salida hacia las tareas y funciones"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  tags = { Name = "${var.project}-${var.environment}-alb-sg" }
}

resource "aws_security_group" "rastreo_gps" {
  name        = "${var.project}-${var.environment}-rastreo-gps-sg"
  description = "Trafico del balanceador hacia el rastreo GPS"
  vpc_id      = aws_vpc.myvpc.id

  ingress {
    description     = "Desde el ALB"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    description = "Salida HTTPS (SQS, CloudWatch)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Escritura de la posicion actual en Redis"
    from_port   = 6379
    to_port     = 6379
    protocol    = "tcp"
    cidr_blocks = var.private_data_subnet_cidrs
  }

  tags = { Name = "${var.project}-${var.environment}-rastreo-gps-sg" }
}

resource "aws_security_group" "worker_gps" {
  name        = "${var.project}-${var.environment}-worker-gps-sg"
  description = "Worker GPS sin trafico entrante"
  vpc_id      = aws_vpc.myvpc.id

  egress {
    description = "Salida HTTPS (SQS, Secrets Manager, CloudWatch)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Escritura del historial en PostgreSQL"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = var.private_data_subnet_cidrs
  }

  tags = { Name = "${var.project}-${var.environment}-worker-gps-sg" }
}

resource "aws_security_group" "lambda" {
  name        = "${var.project}-${var.environment}-lambda-sg"
  description = "Funciones de negocio dentro de la VPC"
  vpc_id      = aws_vpc.myvpc.id

  egress {
    description = "HTTPS hacia el servicio de rutas (via NAT)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "PostgreSQL"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = var.private_data_subnet_cidrs
  }

  egress {
    description = "Redis"
    from_port   = 6379
    to_port     = 6379
    protocol    = "tcp"
    cidr_blocks = var.private_data_subnet_cidrs
  }

  tags = { Name = "${var.project}-${var.environment}-lambda-sg" }
}
