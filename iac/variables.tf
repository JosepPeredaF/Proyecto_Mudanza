variable "aws_region" {
  description = "Región de AWS"
  type        = string
  default     = "us-east-2"
}

variable "project" {
  description = "Nombre del proyecto"
  type        = string
}

variable "environment" {
  description = "Entorno de despliegue"
  type        = string
}

variable "vpc_cidr" {
  description = "Rango CIDR de la VPC"
  type        = string
}

variable "availability_zones" {
  description = "Zonas de disponibilidad donde se crean las subredes"
  type        = list(string)
}

variable "private_app_subnet_cidrs" {
  description = "Rangos de las subredes privadas de aplicación"
  type        = list(string)
}

variable "private_data_subnet_cidrs" {
  description = "Rangos de las subredes privadas de datos"
  type        = list(string)
}

variable "public_subnet_cidrs" {
  description = "Rangos de las subredes públicas"
  type        = list(string)
}

variable "frontend_bucket_name" {
  description = "Nombre del bucket S3 del frontend"
  type        = string
}
variable "enable_deletion_protection" {
  description = "Protección contra borrado del ALB. En dev debe ser false para poder destruir"
  type        = bool
  default     = false
}

variable "allow_destroy" {
  description = "Permite borrar recursos con contenido (ECR con imágenes). Solo para dev"
  type        = bool
  default     = true
}

variable "image_tag" {
  description = "Etiqueta de la imagen en ECR. El pipeline pasa el SHA del commit"
  type        = string
  default     = "latest"
}
variable "alert_email" {
  description = "Correo que recibe las alarmas de CloudWatch"
  type        = string
}

variable "db_instance_class" {
  description = "Clase de la instancia de RDS"
  type        = string
  default     = "db.t4g.micro"
}

variable "db_engine_version" {
  description = "Versión mayor de PostgreSQL"
  type        = string
  default     = "16"
}

variable "cache_node_type" {
  description = "Tipo de nodo de ElastiCache Redis"
  type        = string
  default     = "cache.t4g.micro"
}

variable "rastreo_min_tareas" {
  type    = number
  default = 2
}

variable "rastreo_max_tareas" {
  type    = number
  default = 4
}

variable "worker_min_tareas" {
  type    = number
  default = 2
}

variable "worker_max_tareas" {
  type    = number
  default = 4
}

# prueba de plan dev
