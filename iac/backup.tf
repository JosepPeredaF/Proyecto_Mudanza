resource "aws_kms_key" "backup" {
  #checkov:skip=CKV2_AWS_64:Politica por defecto de KMS: la cuenta root delega permisos por IAM; cifrado en reposo cumple RNF 05

  description             = "Clave KMS para el vault de AWS Backup"
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

resource "aws_backup_vault" "main" {
  name        = "${var.project}-${var.environment}-vault"
  kms_key_arn = aws_kms_key.backup.arn
}

resource "aws_backup_plan" "main" {
  name = "${var.project}-${var.environment}-respaldo-diario"

  rule {
    rule_name         = "respaldo-diario"
    target_vault_name = aws_backup_vault.main.name
    # 02:00 UTC. Ajustar si el informe fija otra zona horaria.
    schedule          = "cron(0 2 * * ? *)"
    start_window      = 60
    completion_window = 180

    lifecycle {
      delete_after = 7
    }
  }
}

resource "aws_iam_role" "backup" {
  name = "${var.project}-${var.environment}-backup"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "backup.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "backup" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

resource "aws_backup_selection" "rds" {
  name         = "rds-primario"
  plan_id      = aws_backup_plan.main.id
  iam_role_arn = aws_iam_role.backup.arn
  resources    = [aws_db_instance.primary.arn]
}
