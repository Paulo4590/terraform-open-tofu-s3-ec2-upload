variable "project_name" {
  type    = string
  default = "uag-cloud-l15"
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

# Debe ser único global, todo en minúsculas
variable "bucket_name" {
  type    = string
  default = "uag-l15-paulonunez-uploads-usa1"
}

variable "allowed_cidr" {
  type    = string
  default = "0.0.0.0/0"
}
