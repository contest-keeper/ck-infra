variable "security_email" {
  description = "Where Defender for Cloud sends security alerts."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+$", var.security_email))
    error_message = "security_email must be an email address."
  }
}
