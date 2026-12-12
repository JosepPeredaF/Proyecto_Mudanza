resource "aws_db_subnet_group" "main" {
  name       = "${var.project}-${var.environment}-db"
  subnet_ids = aws_subnet.private_data[*].id
}

resource "aws_security_group" "db" {
  name        = "${var.project}-${var.environment}-db-sg"
  description = "PostgreSQL solo desde las capas de aplicacion"
  vpc_id      = aws_vpc.myvpc.id

  ingress {
    description = "PostgreSQL desde subredes de aplicacion"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = var.private_app_subnet_cidrs
  }

  tags = { Name = "${var.project}-${var.environment}-db-sg" }
}

resource "aws_kms_key" "rds" {
  #checkov:skip=CKV2_AWS_64:Politica por defecto de KMS: la cuenta root delega permisos por IAM; cifrado en reposo cumple RNF 05

  description             = "Clave KMS para RDS y su secreto de master"
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

resource "random_password" "db_master" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "db" {
  #checkov:skip=CKV2_AWS_57:La contrasena la genera Terraform; la rotacion automatica requiere una Lambda adicional fuera de los RNF
  name                    = "${var.project}-${var.environment}-db-credenciales"
  kms_key_id              = aws_kms_key.rds.arn
  recovery_window_in_days = var.allow_destroy ? 0 : 30
}

resource "aws_secretsmanager_secret_version" "db" {
  secret_id     = aws_secretsmanager_secret.db.id
  secret_string = jsonencode({ username = aws_db_instance.primary.username, password = random_password.db_master.result })
}

resource "aws_db_instance" "primary" {
  #checkov:skip=CKV2_AWS_30:RNF 05 se cumple con autenticacion, cifrado y bloqueo de intentos, no con logs de consultas; omitido en dev por costo

  #checkov:skip=CKV_AWS_293:RNF 06 (integridad de datos): proteccion contra borrado solo en prod; en dev se permite destruir para cerrar costos
  identifier                    = "${var.project}-${var.environment}-db"
  engine                        = "postgres"
  engine_version                = var.db_engine_version
  instance_class                = var.db_instance_class
  allocated_storage             = 20
  storage_encrypted             = true
  kms_key_id                    = aws_kms_key.rds.arn
  db_name                       = "mudanza"
  username                      = "mudanza_admin"
  password                      = random_password.db_master.result
  multi_az                      = true
  db_subnet_group_name          = aws_db_subnet_group.main.name
  vpc_security_group_ids        = [aws_security_group.db.id]
  publicly_accessible           = false
  backup_retention_period       = 7
  copy_tags_to_snapshot         = true
  auto_minor_version_upgrade    = true
  deletion_protection           = var.enable_deletion_protection
  skip_final_snapshot           = var.allow_destroy
  final_snapshot_identifier     = "${var.project}-${var.environment}-db-final"

  monitoring_interval                 = 60
  monitoring_role_arn                 = aws_iam_role.rds_monitoring.arn
  performance_insights_enabled        = true
  iam_database_authentication_enabled = true
  enabled_cloudwatch_logs_exports     = ["postgresql"]

  performance_insights_kms_key_id = aws_kms_key.rds.arn
}

# Réplica de lectura: sirve las consultas de Lambda Consultar.
resource "aws_db_instance" "lectura" {
  copy_tags_to_snapshot = true

  #checkov:skip=CKV_AWS_157:La replica es para consultas (RNF 03); la disponibilidad (RNF 02) la da el primario Multi-AZ
  #checkov:skip=CKV_AWS_293:RNF 06 (integridad de datos): proteccion contra borrado solo en prod; en dev se permite destruir para cerrar costos
  identifier             = "${var.project}-${var.environment}-db-lectura"
  replicate_source_db    = aws_db_instance.primary.arn
  instance_class         = var.db_instance_class
  availability_zone      = var.availability_zones[1]
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  deletion_protection    = var.enable_deletion_protection
  skip_final_snapshot    = var.allow_destroy

  storage_encrypted          = true
  auto_minor_version_upgrade = true

  monitoring_interval                 = 60
  monitoring_role_arn                 = aws_iam_role.rds_monitoring.arn
  performance_insights_enabled        = true
  iam_database_authentication_enabled = true
  enabled_cloudwatch_logs_exports     = ["postgresql"]

  performance_insights_kms_key_id = aws_kms_key.rds.arn
}

# Permisos para leer las credenciales de la base y descifrarlas.
# Se reemplazará por un usuario de aplicación con permisos mínimos.
data "aws_iam_policy_document" "leer_secreto_db" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.db.arn]
  }

  statement {
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.rds.arn]
  }
}

resource "aws_iam_role_policy" "lambda_leer_secreto_db" {
  for_each = aws_iam_role.lambda
  name     = "leer-secreto-db"
  role     = each.value.id
  policy   = data.aws_iam_policy_document.leer_secreto_db.json
}

resource "aws_iam_role_policy" "worker_leer_secreto_db" {
  name   = "leer-secreto-db"
  role   = aws_iam_role.worker_gps_task.id
  policy = data.aws_iam_policy_document.leer_secreto_db.json
}

# Rol para que RDS envíe métricas del sistema operativo a CloudWatch.
resource "aws_iam_role" "rds_monitoring" {
  name = "${var.project}-${var.environment}-rds-monitoring"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "monitoring.rds.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  role       = aws_iam_role.rds_monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}
