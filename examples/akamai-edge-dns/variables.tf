variable "edgerc_path" {
  description = "Path to the EdgeGrid credentials file."
  type        = string
  default     = "~/.edgerc"
}

variable "edgerc_section" {
  description = "Section of the .edgerc file to use."
  type        = string
  default     = "default"
}

variable "group_name" {
  description = "Akamai Control Center group that owns the zone."
  type        = string
}

variable "zone_name" {
  description = "DNS zone to manage, e.g. example.com (no trailing dot)."
  type        = string

  validation {
    condition     = !endswith(var.zone_name, ".")
    error_message = "zone_name must not end with a dot."
  }
}

variable "records" {
  description = <<-EOT
    Records keyed by a stable, unique ID. `name` is relative to the zone
    ("@" = zone apex). `targets` uses the Akamai provider's format for the type.
  EOT
  type = map(object({
    name    = string
    type    = string
    ttl     = optional(number, 300)
    targets = list(string)
  }))
  default = {}
}
