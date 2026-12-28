/*
 * Infrastructure input variables.
 *
 * Purpose:
 *   Declare environment, AWS region and monitoring access inputs.
 *
 * Responsibilities:
 *   - Declare the environment and AWS region inputs.
 *   - Declare the optional Grafana administrator that switches the monitoring workspace on.
 *   - Validate supported environments and preserve deployment defaults.
 */

variable "environment" {
  type        = string
  description = "Deployment environment: dev, prod, or playground."
  validation {
    condition     = contains(["dev", "prod", "playground"], var.environment)
    error_message = "Environment must be dev, prod, or playground."
  }
}

variable "region" {
  type        = string
  description = "AWS region for application resources."
  default     = "eu-west-3"
}

variable "grafana_admin_user_id" {
  type        = string
  default     = ""
  description = "IAM Identity Center user ID of the Grafana administrator; empty keeps the monitoring workspace off."
  validation {
    condition     = var.grafana_admin_user_id == "" || can(regex("^([0-9a-f]{10}-)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.grafana_admin_user_id))
    error_message = "Use the Identity Center user ID, for example aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee."
  }
}

# Select the previously staged secret used by CloudFront.
variable "api_origin_active_slot" {
  description = "The previously staged CloudFront API origin secret slot."
  type        = string
  default     = "a"

  validation {
    condition     = contains(["a", "b"], var.api_origin_active_slot)
    error_message = "The active API origin slot must be a or b."
  }
}

# Control replacement of each inactive API origin secret during rotation.
variable "api_origin_generations" {
  description = "Rotation generation for each CloudFront API origin secret slot."
  type        = map(number)
  default     = { a = 0, b = 0 }

  validation {
    condition = (
      toset(keys(var.api_origin_generations)) == toset(["a", "b"]) &&
      alltrue([for generation in values(var.api_origin_generations) : generation >= 0 && floor(generation) == generation])
    )
    error_message = "Specify nonnegative integer generations for slots a and b."
  }
}
