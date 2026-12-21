variable "aws_region" {
  description = "AWS region for the lab"
  type        = string
  default     = "eu-west-1"
}

variable "trusted_cidr" {
  description = "Your public IPv4 address in CIDR notation, e.g. x.x.x.x/32"
  type        = string
  validation {
    condition     = can(cidrhost(var.trusted_cidr, 0)) && can(regex("/32$", var.trusted_cidr))
    error_message = "Set trusted_cidr to one trusted IPv4 address with a /32 prefix."
  }
}

variable "name" {
  type    = string
  default = "shopnow-lab"
}
