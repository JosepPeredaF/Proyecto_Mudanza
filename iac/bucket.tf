
resource "aws_s3_bucket" "frontend" {
  #checkov:skip=CKV2_AWS_62:Ningun proceso depende de eventos de S3; no afecta RNF 05 ni RNF 06
  #checkov:skip=CKV_AWS_144:RNF 06: el respaldo se cumple con AWS Backup diario de 7 dias; replicacion entre regiones no es requisito

  bucket = var.frontend_bucket_name

  tags = {
    Name = "${var.project}-${var.environment}-frontend"
  }
}

resource "aws_s3_bucket_public_access_block" "frontend" {
  bucket = aws_s3_bucket.frontend.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}



resource "aws_kms_key" "s3" {
  #checkov:skip=CKV2_AWS_64:Politica por defecto de KMS: la cuenta root delega permisos por IAM; cifrado en reposo cumple RNF 05

  description         = "Clave KMS para cifrar los buckets S3"
  enable_key_rotation = true
}

resource "aws_s3_bucket_versioning" "frontend" {
  bucket = aws_s3_bucket.frontend.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "frontend" {
  bucket = aws_s3_bucket.frontend.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.s3.arn
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "frontend" {
  bucket = aws_s3_bucket.frontend.id

  rule {
    id     = "limpieza"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

resource "aws_s3_bucket_logging" "frontend" {
  bucket        = aws_s3_bucket.frontend.id
  target_bucket = aws_s3_bucket.logs.id
  target_prefix = "frontend/"
}


# Bucket de logs (también se evalúa con todos los checks)
resource "aws_s3_bucket" "logs" {
  #checkov:skip=CKV2_AWS_62:Ningun proceso depende de eventos de S3; no afecta RNF 05 ni RNF 06
  #checkov:skip=CKV_AWS_144:RNF 06: el respaldo se cumple con AWS Backup diario de 7 dias; replicacion entre regiones no es requisito

  bucket = "${var.frontend_bucket_name}-logs"

  tags = {
    Name = "${var.project}-${var.environment}-logs"
  }
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "logs" {
  bucket = aws_s3_bucket.logs.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.s3.arn
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    id     = "limpieza"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }

    expiration {
      days = 365
    }
  }
}