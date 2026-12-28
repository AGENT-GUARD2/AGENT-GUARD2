/*
 * Infrastructure input variables.
 *
 * Purpose:
 *   Declare environment and AWS region inputs.
 *
 * Responsibilities:
 *   - Declare the environment and AWS region inputs.
 *   - Validate supported environments and preserve deployment defaults.
 */

variable "environment" {
  type = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "Environment must be dev or prod."
  }
}

variable "region" {
  type    = string
  default = "eu-west-3"
}
