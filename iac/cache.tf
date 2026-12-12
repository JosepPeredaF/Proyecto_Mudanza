resource "aws_elasticache_subnet_group" "main" {
  name       = "${var.project}-${var.environment}-cache"
  subnet_ids = aws_subnet.private_data[*].id
}

resource "aws_security_group" "redis" {
  name        = "${var.project}-${var.environment}-redis-sg"
  description = "Redis solo desde las capas de aplicacion"
  vpc_id      = aws_vpc.myvpc.id

  ingress {
    description = "Redis desde subredes de aplicacion"
    from_port   = 6379
    to_port     = 6379
    protocol    = "tcp"
    cidr_blocks = var.private_app_subnet_cidrs
  }

  tags = { Name = "${var.project}-${var.environment}-redis-sg" }
}

# Primario en una zona y réplica en la otra, con conmutación automática.
resource "aws_elasticache_replication_group" "main" {
  replication_group_id       = "${var.project}-${var.environment}-redis"
  description                = "Posicion actual y cache de rutas"
  engine                     = "redis"
  engine_version             = "7.1"
  node_type                  = var.cache_node_type
  port                       = 6379
  num_cache_clusters         = 2
  automatic_failover_enabled = true
  multi_az_enabled           = true
  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  auth_token                 = random_password.redis_auth.result
  subnet_group_name          = aws_elasticache_subnet_group.main.name
  security_group_ids         = [aws_security_group.redis.id]
  snapshot_retention_limit   = 1

  kms_key_id = aws_kms_key.redis.arn
}

resource "aws_kms_key" "redis" {
  #checkov:skip=CKV2_AWS_64:Politica por defecto de KMS: la cuenta root delega permisos por IAM; cifrado en reposo cumple RNF 05

  description             = "Clave KMS para el cifrado en reposo de Redis"
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

# Token de autenticacion de Redis, guardado en Secrets Manager y cifrado con la clave KMS de Redis.
resource "random_password" "redis_auth" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "redis_auth" {
  #checkov:skip=CKV2_AWS_57:El token lo genera Terraform y se renueva al recrear el cluster; la rotacion automatica requiere una Lambda adicional fuera de los RNF

  name                    = "${var.project}-${var.environment}-redis-auth"
  kms_key_id              = aws_kms_key.redis.arn
  recovery_window_in_days = var.allow_destroy ? 0 : 30
}

resource "aws_secretsmanager_secret_version" "redis_auth" {
  secret_id     = aws_secretsmanager_secret.redis_auth.id
  secret_string = random_password.redis_auth.result
}
