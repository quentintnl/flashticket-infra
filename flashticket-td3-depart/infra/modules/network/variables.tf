variable "region" {
  description = "Région AWS"
  type        = string
  default     = "eu-west-3" # Paris
}

variable "vpc_cidr" {
  description = "Plage d'adresses du VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "admin_cidr" {
  description = "Réseau autorisé à se connecter en SSH au segment public (ex. ton IP en /32)"
  type        = string
  default     = "203.0.113.10/32" # À REMPLACER par ton IP publique

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr doit être un CIDR valide et ne pas être 0.0.0.0/0."
  }
}

variable "app_port" {
  description = "Port du service applicatif (ticketpdf)"
  type        = number
  default     = 8443
}

variable "data_port" {
  description = "Port de la base de données (5432 = PostgreSQL)"
  type        = number
  default     = 5432
}