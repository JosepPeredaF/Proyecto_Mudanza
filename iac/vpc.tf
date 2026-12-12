resource "aws_vpc" "myvpc" {
  #checkov:skip=CKV2_AWS_11:Flow logs de red no son requisito de RNF 01 a 06; se omiten en dev para controlar costos de ingestion

  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project}-${var.environment}-vpc"
  }
}

resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.myvpc.id

  # Sin reglas: el security group por defecto no permite trafico.
}
